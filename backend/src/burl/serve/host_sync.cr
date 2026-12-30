require "../json_whole"
require "../sync_tree"
require "../fork_accept"
require "../fork_child"

module Burl
  module Serve
    # The diff sync's routes (plan 247, slice B; design note 1930), beside
    # `/fork`, whose gate, holder and retirement they share. A phone that
    # gets a 404 here is talking to an older home and pulls `/fork` instead.
    class Host
      # POST `/sync?note=<stable id>[&retire=<copy id>&root=<hash>]`: what
      # `/fork` would answer, as a `SyncExchange::Payload` (JSON) instead of
      # a whole file. Home builds and pins the fork exactly as `/fork` does.
      # The payload carries home's history of the note that the phone lacks,
      # the fork's objects the phone lacks, and the fork's rows outside the
      # tree. `root=` is the retired fork's root, as on `/fork`; `have=` is
      # the root of the fork the phone holds now.
      SYNC_ROUTE = "/sync"

      # POST `/sync/ack?note=<stable id>&copy=<copy id>`: the phone applied the
      # payload sent with that copy id, so its roots join home's record of
      # what this phone holds. 204, or 404 when no such payload is waiting.
      SYNC_ACK_ROUTE = "/sync/ack"

      # POST /sync/tree with a JSON body `{"want": [root names], "held":
      # [root hashes]}`: a pull of the whole notebook by diff, the desk's and
      # the Mac's (design note 1930, "Pull and send by diff"). Answers a
      # `SyncExchange::Tree`, gzipped when asked. Home keeps no record for
      # it: the desk says what it holds, and a held hash home lacks is
      # ignored. A paired machine signs the body's SHA-256, as a push signs
      # its file's (`#tree_body`).
      SYNC_TREE_ROUTE = "/sync/tree"

      # The largest `/sync/tree` body taken: room for about 60,000 hashes.
      SYNC_TREE_MAX_BODY = 8 * 1024 * 1024

      # Off makes every sync route answer as an older home does (404), so a
      # phone falls back to `/fork` and a pull to `/burl`. On by default; a
      # spec turns it off.
      property sync_enabled : Bool = true

      # The sync routes from one line of `Host#handle`, which is at its
      # complexity limit.
      private def serve_sync_post(context : HTTP::Server::Context, path : String) : Nil
        case path
        when SYNC_ROUTE         then serve_sync(context)
        when SYNC_TREE_ROUTE    then serve_sync_tree(context)
        when SYNC_UP_ROUTE      then serve_sync_up(context)
        when SYNC_UP_FILE_ROUTE then serve_sync_up_file(context)
        else                         serve_sync_ack(context)
        end
      end

      private def serve_sync_tree(context : HTTP::Server::Context) : Nil
        body, signer = tree_body(context) || return
        ReplySignature.when_asked(context, @host_key)
        asked = begin
          parsed = JSON.parse(body)
          # `format`, the notebook format the desk writes, said since 1.84;
          # none, or not a number, is a desk before it (`Migrate.peer_format`).
          {parsed["want"].as_a.map(&.as_s), parsed["held"].as_a.map(&.as_s), JsonWhole.of(parsed["format"]?)}
        rescue JSON::ParseException | KeyError | TypeCastError
          return refuse(context, 400, "POST #{SYNC_TREE_ROUTE} takes {\"want\": [root names], \"held\": [root hashes]}")
        end
        want, held, said = asked
        return refuse(context, 400, "held names trees by their 64 hex digits") unless held.all?(&.matches?(/\A[0-9a-f]{64}\z/))
        # The list of files beside a tree has nothing to make an entry
        # without contents from, so the puller could not build the tree.
        # A 404 reads as a home without the route, and every release since
        # it takes the whole file then.
        if whole_for_unfilled? && Attachments.lacks_contents?(@database.db)
          return refuse(context, 404, "this notebook lists a file by name alone, so it is pulled whole") # rule:unfilledwhole
        end
        file, digest = keeping_alive(context) do
          # In a directory of its own that only this user can enter
          # (REVIEW 1990 D6, widened by the coordinator, 2026-12-01).
          private_dir = Burl::PrivateTemp.dir(@spool)
          begin
            stem = File.join(private_dir, "burl-sync-tree-#{Process.pid}-#{Random::Secure.hex(6)}.json")
            tree = SyncExchange.tree_down(@database, want, held, Migrate.peer_format(said))
            Meetings.offered!(@database, signer, tree.live, held) # rule:offered
            File.write(stem, tree.to_json)
            spooled(stem)
          ensure
            Burl::PrivateTemp.remove_dir(private_dir)
          end
        end
        begin
          response = context.response
          response.headers[DIGEST_HEADER] = digest.final.hexstring
          response.content_type = "application/json"
          code_did!(context, SYNC_TREE_ROUTE)
          encoded_body(context, file.size, gzip_accepted?(context.request)) { |sink| IO.copy(file, sink) }
          log("200 #{SYNC_TREE_ROUTE} #{want.size} wanted, #{held.size} held, #{file.size} bytes")
        ensure
          file.close
        end
      end

      private def serve_sync(context : HTTP::Server::Context) : Nil
        holder = admitted_holder(context) || return
        ReplySignature.when_asked(context, @host_key)
        return refuse(context, 404, "no route #{SYNC_ROUTE} on this host") unless @sync_enabled
        return refuse(context, 403, "forking is disabled on this host") unless @forks_enabled
        params = context.request.query_params
        stable_id = params["note"]?
        return refuse(context, 400, "POST #{SYNC_ROUTE}?note=<stable id> names the note to sync") unless stable_id
        note_id = Notes.new(@database.db).resolve_stable_id(stable_id)
        return refuse(context, 404, "no note #{stable_id} on this host") unless note_id
        root = params["root"]?
        return refuse(context, 400, "root= names a tree by its 64 hex digits") if root && !root.matches?(/\A[0-9a-f]{64}\z/)

        result, file, digest = keeping_alive(context) do
          private_dir = Burl::PrivateTemp.dir(@spool) # REVIEW 1990 D6, widened
          begin
            stem = File.join(private_dir, "burl-sync-#{Process.pid}-#{Random::Secure.hex(6)}")
            # `have=`: the fork root the phone holds now. Trusted only as
            # far as home holds it too; anything else sends more, never less.
            have = params["have"]?
            held = have && have.matches?(/\A[0-9a-f]{64}\z/) && @database.merkle.object_kind(have) ? [have] : [] of String
            # `format=`, as /sync/tree's body says it (`Migrate.peer_format`).
            peer_format = Migrate.peer_format(params["format"]?.try(&.to_i?))
            made, payload = computed_sync(note_id, stable_id, holder, held, peer_format) || begin
              built_sync(note_id, stable_id, holder, held, peer_format, "#{stem}.burl")
            rescue ex : Fork::Error
              return refuse(context, 409, ex.message || "the fork could not be written")
            end
            SyncExchange.pending!(@database, holder, stable_id, made.copy_id, payload.versions.map(&.name))
            File.write("#{stem}.json", payload.to_json)
            opened, sum = spooled("#{stem}.json")
            {made, opened, sum}
          ensure
            Burl::PrivateTemp.remove_dir(private_dir)
          end
        end
        deliver_spooled(context, SYNC_ROUTE, stable_id, result, file, digest, params["retire"]?, root, holder)
      end

      # The answer with no fork file written: computed (`Fork.answer`), by
      # the child when there is one, then checked and pinned here
      # (`Fork.accept!`). Nil when any of that fails, with the reason in the
      # log; `#built_sync` then answers, or refuses, as it always did.
      private def computed_sync(note_id : Int64, stable_id : String, holder : String, held : Array(String),
                                peer_format : Int32) : {Fork::Result, SyncExchange::Payload}?
        return nil if @database.in_memory?
        answer = begin
          computed = if exe = @fork_exe
                       Fork::Child.answer(exe, @database.path, stable_id, peer_format)
                     else
                       Fork.answer(@database, note_id, Fork::SERVED_CHOICES, peer_format)
                     end
          Fork.accept!(@database, computed, note_id, reason: Fork::SERVED_REASON, holder: holder)
          computed
        rescue ex
          log("sync answer not computed, building a fork file: #{ex.message}")
          return nil
        end
        payload = SyncExchange.down(@database, holder, stable_id, held, answer: answer, peer_format: peer_format)
        {Fork::Result.new("", answer.copy_id, answer.root, answer.note_count, 0_i64, answer.guidance), payload}
      end

      # The answer read from a fork file built for it at `path`.
      private def built_sync(note_id : Int64, stable_id : String, holder : String, held : Array(String),
                             peer_format : Int32, path : String) : {Fork::Result, SyncExchange::Payload}
        made = fork_file(note_id, stable_id, path, holder)
        fork = Database.open(path)
        begin
          {made, SyncExchange.down(@database, holder, stable_id, held, fork: fork, copy_id: made.copy_id,
            peer_format: peer_format)}
        ensure
          fork.close
          {"", "-wal", "-shm"}.each { |suffix| File.delete?("#{path}#{suffix}") }
        end
      end

      # A `/sync/tree` request's body, once the request is admitted, or nil
      # once the refusal is written. No byte of the body is read before the
      # caller is admitted (the break pass on 34d819f14, F1). A signed
      # request states its length and is refused over SYNC_TREE_MAX_BODY on
      # that alone. Then it passes a push's head check: the nonce spent, and
      # the head signature over that length, the link and the Stop list
      # asked. Only then is the body read, into a buffer of the declared
      # length, and checked against the request signature over its
      # SHA-256. Any other credential is admitted as on every route, then
      # held to the same cap.
      private def tree_body(context : HTTP::Server::Context) : {String, String?}?
        signed = context.request.headers.has_key?(SignedRequest::SIGNER_HEADER) &&
                 !bearer_token(context) && !session_valid?(context)
        declared = context.request.headers["Content-Length"]?.try(&.to_i64?)
        if signed
          unless declared # rule:treelength
            refuse(context, 411, "a signed POST #{SYNC_TREE_ROUTE} states its Content-Length")
            return nil
          end
          return tree_too_big(context) if declared > SYNC_TREE_MAX_BODY      # rule:treecap
          signer, nonce = admit_signed_push(context, declared) || return nil # rule:treehead
          return tree_off(context) unless @sync_enabled                      # rule:treeoff
          body = tree_read(context, declared) || return nil
          unless signed_body_admit?(context, signer, nonce, SignedRequest.body_sha256(body)) # rule:treesigned
            refuse_unlinked(context)
            return nil
          end
          return {body, signer}
        end
        return nil unless admitted?(context)
        return tree_off(context) unless @sync_enabled # rule:treeoff
        return tree_too_big(context) if declared && declared > SYNC_TREE_MAX_BODY
        tree_read(context, declared).try { |read| {read, nil} }
      end

      # The body of an admitted `/sync/tree` request: exactly `declared`
      # bytes when it states a length, else read until it ends and refused
      # past SYNC_TREE_MAX_BODY. Nil once the refusal is written. The
      # buffer grows as bytes arrive, so a caller that declares a length
      # and sends nothing holds no memory for it (the break pass on
      # 8ba928a4e, low 1).
      private def tree_read(context : HTTP::Server::Context, declared : Int64?) : String?
        io = context.request.body || return ""
        buffer = IO::Memory.new
        if declared
          IO.copy(io, buffer, declared) # rule:treegrow
          unless buffer.size == declared
            refuse(context, 400, "the #{SYNC_TREE_ROUTE} body ended before its Content-Length")
            return nil
          end
          return buffer.to_s
        end
        IO.copy(io, buffer, SYNC_TREE_MAX_BODY + 1)
        return tree_too_big(context) if buffer.size > SYNC_TREE_MAX_BODY
        buffer.to_s
      end

      # The route-off answer, given once the caller is admitted (L2) and
      # before any of the body is read (the break pass on 8ba928a4e, low 2).
      private def tree_off(context : HTTP::Server::Context) : Nil
        refuse(context, 404, "no route #{SYNC_TREE_ROUTE} on this host")
      end

      private def tree_too_big(context : HTTP::Server::Context) : Nil
        refuse(context, 413, "a #{SYNC_TREE_ROUTE} body over #{SYNC_TREE_MAX_BODY} bytes is not allowed")
      end

      private def serve_sync_ack(context : HTTP::Server::Context) : Nil
        holder = admitted_holder(context) || return
        ReplySignature.when_asked(context, @host_key)
        return refuse(context, 404, "no route #{SYNC_ACK_ROUTE} on this host") unless @sync_enabled
        return refuse(context, 403, "forking is disabled on this host") unless @forks_enabled
        params = context.request.query_params
        stable_id = params["note"]?
        copy_id = params["copy"]?
        return refuse(context, 400, "POST #{SYNC_ACK_ROUTE}?note=<stable id>&copy=<copy id>") unless stable_id && copy_id
        unless SyncExchange.confirm!(@database, holder, stable_id, copy_id)
          return refuse(context, 404, "no sync #{copy_id} is waiting for this phone")
        end
        context.response.status_code = 204
        log("204 #{SYNC_ACK_ROUTE} #{stable_id} #{copy_id}")
      end
    end
  end
end
