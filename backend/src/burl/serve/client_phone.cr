require "http/client"
require "json"
require "../json_whole"
require "digest/sha256"
require "random/secure"
require "uri"

module Burl
  module Serve
    # What a phone asks of home (plan 1507, SLICE DROID-PULL): a fork of
    # one note, and the titles its picker offers. Kept beside `client.cr`
    # so that file stays under the 500-line shape limit, as
    # `client_send.cr` is.
    module Client
      # What `.fork` brought back: the fork's copy id, which the next pull
      # retires, and what the host did with the one this pull retired.
      record Forked, copy_id : String, bytes : Int64, retired : String?

      # A pull stopped by its progress listener (plan 1507, PROGRESS:
      # android-sync-running.svg's "Cancel the pull"). Nothing was kept.
      class Cancelled < Error; end

      # Bytes between two progress reports. The last report always comes
      # at the end, so the count a listener last saw is the whole file.
      PROGRESS_STEP = 256 * 1024

      # Ask the host for a fork of the note `stable_id` and its subtree
      # (POST /fork, plan 1507, DROID-PULL), retiring `retire`, the fork
      # this device last held, and write it to `destination`. The body is
      # checked against the host's digest before it is kept: a fork that
      # does not match is deleted and refused. Unreachable is raised in
      # `.send`'s words, so the phone says "home did not answer" one way.
      #
      # `progress`, when given, is called on this thread with the bytes
      # received and the total the host announced (0 when it announced
      # none), every PROGRESS_STEP and once at the end. Answering false
      # stops the pull: the partial file is deleted and Cancelled raised,
      # so `destination` is never touched. The host has already written
      # its fork (and retired `retire`) by then; measured on 2026-11-19, a
      # later sync of the copy the phone kept still drains.
      def self.fork(base_url : String, code : Credential, stable_id : String,
                    destination : String, retire : String? = nil,
                    progress : Proc(Int64, Int64, Bool)? = nil, root : String? = nil,
                    gzip : Bool = false, route : String = Host::FORK_ROUTE, have : String? = nil,
                    proved : Identity? = nil) : Forked
        query = URI::Params.build do |params|
          params.add "note", stable_id
          retire.try { |copy_id| params.add "retire", copy_id }
          root.try { |hash| params.add "root", hash }
          have.try { |hash| params.add "have", hash }
          # /sync's payload is built for the format this build writes
          # (`Migrate.peer_format`); /fork sends a whole file, which has none.
          params.add "format", Migrate::CURRENT_VERSION.to_s if route == Host::SYNC_ROUTE
        end
        # In a directory of its own beside the destination, as a pull keeps
        # its partial (`client_partials.cr`, plan 2542 ATREST M2).
        pull_dir = pull_dir_for(destination)
        owned_pull_dir!(pull_dir)
        temp = File.join(pull_dir, "fork.part")
        File.delete?(temp)
        target = "#{at(base_url, route)}?#{query}"
        request_headers, expected = headers(base_url, code, "POST", target, expected_at(base_url, code, proved))
        ask_keepalive(ask_gzip(request_headers, gzip))
        nonce = ask_proof(request_headers, proved)
        addressed!(request_headers, base_url)
        # Written by hand, as `.send` is, so the wait for the build is not
        # bound until the host shows it keeps alive (`limit_after_first_byte`).
        response = begin
          dialed(base_url, expected) do |socket|
            HTTP::Request.new("POST", target, request_headers).to_io(socket)
            socket.flush
            limit_after_first_byte(socket)
            HTTP::Client::Response.from_io(socket) do |answer|
              # Streamed, so the host's sentence is on body_io, not body.
              status, reason = settled(answer.status_code, answer.status.description, answer.headers)
              unless (200..299).includes?(status)
                raise refused(status, reason, read_capped(answer.body_io).strip, answer.headers)
              end
              check_reply!(base_url, proved, nonce, "POST", target, status, answer.headers)
              announced = raw_length(answer.headers)
              File.open(temp, "wb", perm: PARTIAL_MODE) { |file| receive(bounded(base_url, answer.body_io, announced), file, announced || 0_i64, progress) }
              answer
            end || raise(Error.new("#{base_url} closed the connection without answering"))
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          File.delete?(temp)
          raise Unreachable.new(unreachable_sentence(base_url))
        rescue ex : Cancelled | Corrupt
          File.delete?(temp)
          raise ex
        end
        digest = Digest::SHA256.new.file(temp).final.hexstring
        unless digest == response.headers[Host::DIGEST_HEADER]?
          File.delete?(temp)
          raise Corrupt.new("the fork from #{base_url} did not match its digest; nothing was kept")
        end
        if route == Host::FORK_ROUTE
          begin
            refuse_outside_ids_at!(temp) # rule:forkids
          rescue ex : Corrupt
            File.delete?(temp)
            raise ex
          end
        end
        copy_id = response.headers[Host::COPY_HEADER]? || raise Error.new("#{base_url} sent a fork with no copy id")
        File.rename(temp, destination)
        Dir.delete(pull_dir) rescue nil
        Forked.new(copy_id, File.size(destination), response.headers[Host::RETIRED_HEADER]?)
      end

      # Copies `from` into `to`, telling `progress` how far it has got.
      private def self.receive(from : IO, to : IO, total : Int64, progress : Proc(Int64, Int64, Bool)?) : Nil
        unless progress
          IO.copy(from, to)
          return
        end
        buffer = Bytes.new(64 * 1024)
        got = 0_i64
        reported = 0_i64
        while (read = from.read(buffer)) > 0
          to.write(buffer[0, read])
          got += read
          next if got - reported < PROGRESS_STEP
          reported = got
          raise Cancelled.new("the pull was cancelled; nothing was kept") unless progress.call(got, total) # rule:cancel
        end
        raise Cancelled.new("the pull was cancelled; nothing was kept") unless progress.call(got, total)
      end

      # One row of `/titles`: a note the phone's picker can offer, and how
      # many notes a fork of it carries (plan 1507, DROID-PULL).
      record Title, id : String, parent : String?, title : String, count : Int32

      # Whether the phone's fork of `stable_id`, whose digest is `have`
      # (`Fork::Fresh.of_copy`), is still current at home (F5-B, note
      # 1652). False for "changed" (412), and for a home that cannot say:
      # an older one with no such route (404), or one with forks off
      # (403). Either way the phone pulls, as it always did. Any other
      # refusal (unlinked, stopped) is raised, as a pull would raise it.
      def self.fresh?(base_url : String, code : Credential, stable_id : String, have : String,
                      proved : Identity? = nil) : Bool
        query = URI::Params.build do |params|
          params.add "note", stable_id
          params.add "have", have
        end
        path = "#{Host::FRESH_ROUTE}?#{query}"
        nonce = Random::Secure.hex(16) if proved.try(&.public_key)
        response = get(base_url, path, code, expected_at(base_url, code, proved), nonce)
        check_reply!(base_url, proved, nonce, "GET", at(base_url, path), response.status_code, response.headers)
        true
      rescue ex : Refused
        raise ex unless {403, 404, 412}.includes?(ex.status) # rule:freshunknown
        false
      end

      # Every note's title, parent first, proved to come from `identity`.
      def self.titles(base_url : String, code : Credential, identity : Identity) : Array(Title)
        nonce = Random::Secure.hex(16)
        response = get(base_url, Host::TITLES_ROUTE, code, expected_at(base_url, code, identity), nonce)
        verify_proof!(base_url, response, identity.key, nonce, identity.public_key, at(base_url, Host::TITLES_ROUTE))
        JSON.parse(response.body)["notes"].as_a.map do |row|
          Title.new(id: row["id"].as_s, parent: row["parent"].as_s?,
            title: row["title"].as_s, count: JsonWhole.of(row["count"]) || 0)
        end
      end

      # Tells home the diff sync payload sent with `copy_id` is applied
      # (plan 247 slice B, `Host::SYNC_ACK_ROUTE`), so home records what
      # this phone now holds. A refusal is not an error worth stopping for:
      # an unrecorded payload is only sent again.
      def self.sync_ack(base_url : String, code : Credential, stable_id : String, copy_id : String,
                        proved : Identity? = nil) : Bool
        query = URI::Params.build do |params|
          params.add "note", stable_id
          params.add "copy", copy_id
        end
        target = "#{at(base_url, Host::SYNC_ACK_ROUTE)}?#{query}"
        request_headers, expected = headers(base_url, code, "POST", target, expected_at(base_url, code, proved))
        nonce = ask_proof(request_headers, proved)
        response = silent_is_unreachable(base_url) do
          connected(base_url, expected) do |http|
            http.post(target, headers: request_headers)
          end
        end
        check_reply!(base_url, proved, nonce, "POST", target, response.status_code, response.headers)
        response.success?
      end
    end
  end
end
