require "http/client"
require "json"
require "openssl"
require "../sync_tree"

module Burl
  module Serve
    # A pull of a whole notebook by diff (plan 247, slice B; design note
    # 1930, "Pull and send by diff"). Kept beside `client.cr` so that file
    # stays under the 500-line shape limit.
    module Client
      # What `.sync_tree` brought back, and its size as decoded.
      record TreeAnswer, tree : SyncExchange::Tree, bytes : Int64

      # Asks home for the roots named in `want` and its live tree, minus
      # what the roots `held` reach (`POST /sync/tree`). Nil when home has
      # no such route (404), an older home, so the caller pulls `/burl` as
      # before. A signed credential signs the body's SHA-256, and its
      # length in the head signature home checks before reading it.
      #
      # `progress`, when given, is called on this thread with the bytes
      # decoded so far and the decoded total home announced (nil when it
      # announced none), every PROGRESS_STEP and once at the end.
      def self.sync_tree(base_url : String, code : Credential, want : Array(String),
                         held : Array(String),
                         progress : Proc(Int64, Int64?, Nil)? = nil, proved : Identity? = nil) : TreeAnswer?
        target = at(base_url, Host::SYNC_TREE_ROUTE)
        # `format`: the notebook format this build writes, so a newer home
        # sends what it can hold (plan 2622's trace, `Migrate.peer_format`).
        body = {want: want, held: held, format: Migrate::CURRENT_VERSION}.to_json
        sha = code.is_a?(Signed) ? SignedRequest.body_sha256(body) : SignedRequest::EMPTY_BODY
        signed, expected = headers(base_url, code, "POST", target, expected_at(base_url, code, proved), body_sha256: sha, content_length: body.bytesize.to_i64)
        request_headers = ask_keepalive(ask_gzip(signed, true))
        nonce = ask_proof(request_headers, proved)
        request_headers["Content-Type"] = "application/json"
        answer = silent_is_unreachable(base_url) do
          connected(base_url, expected) do |http|
            http.post(target, headers: request_headers, body: body) do |response|
              status, reason = settled(response.status_code, response.status.description, response.headers)
              next nil if status == 404 # rule:treefallback
              unless (200..299).includes?(status)
                raise refused(status, reason, read_capped(response.body_io).strip, response.headers)
              end
              check_reply!(base_url, proved, nonce, "POST", target, status, response.headers)
              announced = raw_length(response.headers)
              {read_tree(bounded(base_url, response.body_io, announced, in_memory: true), announced, progress), response.headers[Host::DIGEST_HEADER]?}
            end
          end
        end
        return nil unless answer
        raw, digest = answer
        unless OpenSSL::Digest.new("SHA256").update(raw).final.hexstring == digest
          raise Corrupt.new("the pull from #{base_url} did not match its digest; nothing was kept")
        end
        TreeAnswer.new(SyncExchange::Tree.from_json(raw), raw.bytesize.to_i64)
      rescue Socket::ConnectError | Socket::Addrinfo::Error
        raise Unreachable.new(unreachable_sentence(base_url))
      end

      # A pull by diff that came back: `size` is the rebuilt file's length,
      # or nil when home could not send an attachment its tree named, twice,
      # and the caller should download the whole snapshot instead. `missed`
      # names each attachment that did not arrive, in order.
      record DiffPull, size : Int64?, received : Int64, wanted : Int32, objects : Int32,
        missed : Array(String)

      # Rebuilds home at `destination` from what `db` lacks (`.sync_tree`
      # and `SyncExchange.rebuild!`). Nil when home has no such route, when
      # its tree cannot be built here, or
      # does not say it serves the notebook `db` is: the rebuilt file starts
      # as `db`, so it carries `db`'s notebook id. The id home serves is as
      # home states it; a rebuilt copy cannot be checked against anything else.
      #
      # An attachment home's tree names and then fails to send was changed
      # or deleted at home between the plan and the download, so the pull
      # asks for home's roots again and plans once more (PULLATTACH, note
      # 2202). A second miss means home cannot send what its own tree
      # names (a router before v1.81.0 did this after any replace). The
      # answer then says so and the caller fetches the whole snapshot,
      # which carries home's real bytes, so the merge decides each
      # attachment by ADR-0055: changed on both sides queues a conflict.
      #
      # `rebuilding` is called with the bytes received just before each
      # rebuild, which holds the calling thread for seconds.
      def self.pull_by_diff(db : Database, base_url : String, code : Credential,
                            identity : Identity?, roots : Roots, destination : String,
                            progress : Proc(Int64, Int64?, Nil)? = nil,
                            rebuilding : Proc(Int64, Nil)? = nil) : DiffPull?
        theirs = identity.try(&.notebook)
        return nil unless theirs && theirs == Burl::Identity::Link.notebook_of(db.db)
        missed = [] of String
        2.times do |attempt|
          roots = Client.roots(base_url, code, identity) if attempt > 0
          rows = roots.roots.map { |r| SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
          plan = SyncExchange.plan_pull(db, rows, signing_key(base_url))
          got = sync_tree(base_url, code, plan.want, plan.held, progress: progress, proved: identity) || return nil
          rebuilding.try &.call(got.bytes)
          begin
            size = SyncExchange.rebuild!(db, got.tree, plan, destination) do |hash|
              blob?(base_url, code, hash, identity) || raise MissedBlob.new(hash)
            end
            return DiffPull.new(size, got.bytes, plan.want.size, got.tree.objects.size, missed)
          rescue ex : MissedBlob
            missed << ex.content_hash
          rescue ex : Import::OutsideId
            raise NotCleared.new(ex.message.to_s) # rule:pullsaid
          rescue SyncExchange::Unlisted
            # A home before `rule:unfilledwhole` sends a tree with a file
            # it lists by name alone and no way to build that entry. The
            # whole file carries it, and `rebuild!` has left no file.
            return nil # rule:unbuiltwhole
          end
        end
        DiffPull.new(nil, 0_i64, 0, 0, missed)
      end

      # Raised out of `SyncExchange.rebuild!`, which then leaves no file.
      private class MissedBlob < Exception
        getter content_hash : String

        def initialize(@content_hash : String)
          super("home could not send attachment #{@content_hash}")
        end
      end

      private def self.read_tree(from : IO, total : Int64?, progress : Proc(Int64, Int64?, Nil)?) : String
        return from.gets_to_end unless progress
        sink = IO::Memory.new
        buffer = Bytes.new(64 * 1024)
        got = 0_i64
        reported = 0_i64
        while (read = from.read(buffer)) > 0
          sink.write(buffer[0, read])
          got += read
          next if got - reported < PROGRESS_STEP
          reported = got
          progress.call(got, total)
        end
        progress.call(got, total)
        sink.to_s
      end
    end
  end
end
