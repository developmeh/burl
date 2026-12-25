require "./fork_delivery"

module Burl
  module Serve
    # The routes a phone uses to pull from home (plan 1507, SLICE
    # DROID-PULL), kept beside `host.cr` so that file stays under the
    # 500-line shape limit. `ROUTES`, `NON_GET_ROUTES` and the dispatch in
    # `host.cr` name them; `@forks_enabled` is set by `Host.new`.
    class Host
      # Where a phone asks for a fork of one note and its subtree (plan
      # 1507, SLICE DROID-PULL). POST, because it writes at home: the fork
      # is recorded and its tree pinned, as `Fork.write!` does for a fork a
      # person makes. Opted in by its own flag (`@forks_enabled`), off by
      # default, and behind the same gate as everything else. With
      # `retire=<copy_id>` it first forgets the phone's previous fork, but
      # only a fork this route made and only once it has drained
      # (`Fork.retire!`), so home keeps one fork per phone, not one per
      # sync. This route widens what a served notebook exposes, and
      # REVIEW 1577's question to Paul says so.
      FORK_ROUTE = "/fork"

      # What the phone's picker lists (plan 1507, DROID-PULL; Paul's
      # answer to REVIEW 1578 Q4): every note's stable id, parent, title
      # and how many notes a fork of it would carry, and nothing else --
      # no body, no attachment. GET, behind the same gate, and only with
      # `@forks_enabled`, because it exists only to choose a fork.
      TITLES_ROUTE = "/titles"

      # The fork's copy id, so the phone can retire it on its next pull.
      COPY_HEADER = "X-Burl-Copy-Id"

      # What `retire=` did: the copy id and `Fork::Retired#message`.
      RETIRED_HEADER = "X-Burl-Retired"

      # Whether a phone's fork is still what a fresh fork would be (plan
      # 1507, F5-B, option D on note 1652; Paul: "why can't the home and
      # phone just exchange their hash tables"). GET, read-only, behind the
      # same gate and `@forks_enabled` as the fork it saves. `have=` is the
      # phone's `Fork::Fresh.of_copy`; home computes `Fork::Fresh.of_home`
      # from its live tables (about a millisecond, 1652) and answers 204
      # when they match, or 412 with `FRESH_HEADER`. Nothing is stored and
      # no holder is needed: every mismatch only costs a pull, as before.
      FRESH_ROUTE = "/fresh"

      # Why a fork is not current: "changed", or "unknown" when home could
      # not say.
      FRESH_HEADER = "X-Burl-Fork"

      # The phone's two GET routes, dispatched from `host.cr` on one line and
      # chosen here, so `host.cr` stays under the 500-line shape limit.
      PHONE_READS = {TITLES_ROUTE, FRESH_ROUTE}

      private def serve_phone_read(context : HTTP::Server::Context, path : String) : Nil
        path == FRESH_ROUTE ? serve_fresh(context) : serve_titles(context)
      end

      # POST /fork?note=<stable id>[&retire=<copy id>]: a fork of that note
      # and its subtree, written for the caller, recorded and pinned at home
      # with `Fork::SERVED_REASON`, and streamed back with its copy id and
      # digest. The file is unlinked once open, as `/burl`'s snapshot is.
      private def serve_fork(context : HTTP::Server::Context) : Nil
        # Who this fork is for (ADR-0059 section 6): the signer whose signature
        # admitted the request, and `code` for any other credential -- never
        # the X-Burl-Signer header itself (the break pass on 34d819f14, F2).
        holder = admitted_holder(context) || return
        ReplySignature.when_asked(context, @host_key)
        return refuse(context, 403, "forking is disabled on this host") unless @forks_enabled

        params = context.request.query_params
        stable_id = params["note"]?
        return refuse(context, 400, "POST #{FORK_ROUTE}?note=<stable id> names the note to fork") unless stable_id
        note_id = Notes.new(@database.db).resolve_stable_id(stable_id)
        return refuse(context, 404, "no note #{stable_id} on this host") unless note_id
        # A deleted note, or the Deleted section itself, is not carried
        # (plan 285 F1c): `/titles` leaves them out, and a stale list or a
        # hand-made request is answered as for a note that is not here.
        deleted = Notes.deleted?(@database.db, note_id)
        return refuse(context, 404, "note #{stable_id} is in Deleted on this host") if deleted # rule:forkdeleted

        # `root=` (F5-A): the root of the copy being retired, from a phone
        # that sent nothing because nothing waited; `Fork.retire!` checks it
        # against home's own record of that fork's base.
        root = params["root"]?
        return refuse(context, 400, "root= names a tree by its 64 hex digits") if root && !root.matches?(/\A[0-9a-f]{64}\z/)

        # The build and the hash are the long part. With the client's
        # opt-in they run under the filler (`keeping_alive`), and the
        # answer below begins the moment they finish.
        result, file, digest = keeping_alive(context) do
          private_dir = Burl::PrivateTemp.dir(@spool) # REVIEW 1990 D6, widened
          begin
            path = File.join(private_dir, "burl-fork-#{Process.pid}-#{Random::Secure.hex(6)}.burl")
            made = begin
              fork_file(note_id, stable_id, path, holder)
            rescue ex : Fork::Error
              return refuse(context, 409, ex.message || "the fork could not be written")
            end

            opened, sum = spooled(path)
            {made, opened, sum}
          ensure
            Burl::PrivateTemp.remove_dir(private_dir)
          end
        end
        deliver_spooled(context, FORK_ROUTE, stable_id, result, file, digest, params["retire"]?, root, holder)
      end

      # Opens the file at `path`, unlinks it (the open handle keeps it), and
      # hashes it, yielding the fiber as it goes: a file read does not
      # yield, and hashing 80 MB is a few tenths of a second on burl-ui's
      # frame thread. The handle comes back rewound.
      private def spooled(path : String) : {File, Digest::SHA256}
        opened = File.open(path, "rb")
        begin
          File.delete(path)
          sum = Digest::SHA256.new
          buffer = Bytes.new(64 * 1024)
          hashed = 0_i64
          while (read = opened.read(buffer)) > 0
            sum.update(buffer[0, read])
            hashed += read
            Fiber.yield if (hashed // buffer.size) % 64 == 0
          end
          opened.rewind
        rescue ex
          opened.close
          raise ex
        end
        {opened, sum}
      end

      # Streams a spooled file to the client with the fork's copy id, the
      # file's digest and what `retire=` did, and forgets the fork when the
      # download breaks short (`/fork`, and `/sync`'s payload).
      #
      # `retire` is the copy this pull replaces, and it is forgotten here, not
      # when the request arrives: the new fork is made by now, so a refused
      # one forgets nothing.
      private def deliver_spooled(context : HTTP::Server::Context, route : String, stable_id : String,
                                  result : Fork::Result, file : File, digest : Digest::SHA256,
                                  retire : String?, root : String?, holder : String) : Nil
        retired = retire.try { |copy_id| {copy_id, Fork.retire!(@database, copy_id, root, holder)} } # rule:retireaftermade
        response = context.response
        response.headers[COPY_HEADER] = result.copy_id
        response.headers[DIGEST_HEADER] = digest.final.hexstring
        if pair = retired
          response.headers[RETIRED_HEADER] = "#{pair[0]} #{pair[1].message}"
        end
        response.content_type = "application/octet-stream"
        begin
          code_did!(context, route)
          # Gzipped for a client that accepts it (plan 247, WIRECOMPRESS).
          # The digest above names the raw file either way.
          encoded_body(context, file.size, gzip_accepted?(context.request)) do |sink|
            ForkDelivery.copy(file, sink)
          end
        rescue ex : ForkDelivery::Short
          forget_undelivered(result.copy_id, ex.written, file.size)
          raise ex.cause || ex
        rescue ex : IO::Error | HTTP::Server::ClientError
          # Every raw byte was read but the gzip trailer did not leave,
          # so the body is not whole and no device has the fork.
          forget_undelivered(result.copy_id, file.size - 1, file.size)
          raise ex
        end
        log("200 #{route} #{stable_id} -> #{result.copy_id}, guidance #{result.guidance}" +
            (retired ? ", retire #{retired[0]}: #{retired[1].message}" : ""))
      ensure
        file.close
      end

      # A fork whose body the phone hung up on, part-way (plan 1507,
      # orphaned forks): fewer bytes left home than the body holds, so no
      # device has it, and its pin and row go now rather than stay an
      # orphan. Only on `written < size`: every byte having left is "maybe
      # delivered", and that fork is kept for the phone to retire.
      private def forget_undelivered(copy_id : String, written : Int64, size : Int64) : Nil
        return unless written < size # rule:forgetonlyshort
        @database.forget_copy!(copy_id)
        log("fork #{copy_id} not delivered: the download broke at #{written} of #{size} bytes; forgotten")
      end

      # The fork of `note_id` at `path`, recorded at home. Built by a child
      # process when `@fork_exe` is set and the notebook is a file the child
      # can open, then recorded here by `Fork.adopt!`, which yields between
      # small transactions. Otherwise built and recorded in this process,
      # as it was before. A child that cannot be started falls back to the
      # second, so a missing `burl-backend` costs the freeze, not the sync.
      private def fork_file(note_id : Int64, stable_id : String, path : String, holder : String) : Fork::Result
        exe = @fork_exe
        return Fork.write!(@database, note_id, path, Fork::SERVED_CHOICES, reason: Fork::SERVED_REASON, holder: holder) if exe.nil? || @database.in_memory?
        built = begin
          Fork::Child.build(exe, @database.path, stable_id, path)
        rescue ex : Fork::Child::Unavailable
          log("fork child unavailable, building here: #{ex.message}")
          return Fork.write!(@database, note_id, path, Fork::SERVED_CHOICES, reason: Fork::SERVED_REASON, holder: holder)
        end
        begin
          Fork.adopt!(@database, built.copy_id, path, reason: Fork::SERVED_REASON, holder: holder)
        rescue ex
          File.delete?(path)
          raise ex
        end
        built
      end

      # GET /fresh?note=<stable id>&have=<digest>: 204 when the phone's
      # fork of that note is what a fresh fork would be now, 412 otherwise.
      private def serve_fresh(context : HTTP::Server::Context) : Nil
        return refuse(context, 403, "forking is disabled on this host") unless @forks_enabled
        params = context.request.query_params
        stable_id = params["note"]?
        have = params["have"]?
        return refuse(context, 400, "GET #{FRESH_ROUTE}?note=<stable id>&have=<digest>") unless stable_id && have
        note_id = Notes.new(@database.db).resolve_stable_id(stable_id)
        return refuse(context, 404, "no note #{stable_id} on this host") unless note_id
        now = Fork::Fresh.of_home(@database, note_id, Fork::SERVED_CHOICES)
        if now && now == have # rule:freshequal
          context.response.status_code = 204
          log("204 #{FRESH_ROUTE} #{stable_id}: current")
        else
          context.response.headers[FRESH_HEADER] = now ? "changed" : "unknown"
          context.response.status_code = 412
          log("412 #{FRESH_ROUTE} #{stable_id}: #{now ? "changed" : "unknown"}")
        end
      end

      # GET /titles: `{"notes": [{"id", "parent", "title", "count"}]}`,
      # parents before children and siblings in their order. `count` is
      # the note and every note under it: what `/fork` would carry.
      private def serve_titles(context : HTTP::Server::Context) : Nil
        return refuse(context, 403, "forking is disabled on this host") unless @forks_enabled # rule:titlesforks
        code_did!(context, TITLES_ROUTE)
        children = Hash(Int64?, Array(Int64)).new { |h, k| h[k] = [] of Int64 }
        by_id = {} of Int64 => {Int64?, String, String}
        # Not the Deleted section or anything in it (plan 285 F1c): under
        # B1 all of it carries `deleted = 1`, so no subtree loses a note
        # it counts, and nothing in Deleted is offered to carry.
        Notes.outline(@database.db).each do |(id, parent, stable, title)|
          children[parent] << id
          by_id[id] = {parent, stable, title}
        end
        order = [] of Int64
        stack = children[nil].reverse
        until stack.empty?
          top = stack.pop
          order << top
          children[top].reverse_each { |c| stack << c }
        end
        count = {} of Int64 => Int32
        order.reverse_each { |n| count[n] = 1 + children[n].sum { |c| count[c] } } # rule:titlescount
        context.response.content_type = "application/json"
        JSON.build(context.response) do |json|
          json.object do
            json.field "notes" do
              json.array do
                order.each do |note|
                  parent, stable, title = by_id[note]
                  json.object do
                    json.field "id", stable
                    json.field "parent", parent.try { |p| by_id[p][1] }
                    json.field "title", title
                    json.field "count", count[note]
                  end
                end
              end
            end
          end
        end
        log("200 #{TITLES_ROUTE} (#{order.size} notes)")
      end

      # `GET /host`: who this host is, so a client can pin it (the key and its name), and which notebook it
      # serves (LINK-2c, below). Moved here from `host.cr` to keep that file under the 500-line shape limit.
      #
      # The key itself, and **deliberately not the fingerprint**.
      #
      # A host that stated its own fingerprint would be asking to be
      # believed about the one thing the client must check for itself: the
      # whole mechanism is that the client derives the fingerprint from
      # bytes it was handed and compares it with what a person read off
      # this machine's screen. Sending the answer alongside the working
      # would let a client compare a claim against itself and pass.
      private def serve_host_key(context : HTTP::Server::Context) : Nil
        context.response.content_type = "application/json"
        JSON.build(context.response) do |json|
          json.object do
            json.field "v", 1
            # The key pair's public half and its version (plan 2622, HK1). The asker derives the fingerprint
            # itself. The old key is a secret both sides would share, and is not sent (CH8).
            json.field "host_public_key", Base64.strict_encode(@host_key.pair.public_key)
            json.field "host_key_version", HostKeyPair::VERSION
            json.field "name", host_name
            # Which notebook this host serves (LINK-2c, ADR-0059): the id a link is signed for, so a phone that
            # kept a pairing can tell, with one signed read and no code, whether it is linked here. It is for
            # links only, and `/host` already sits behind `#admit`, so it goes only to a caller admitted by the
            # code, a linked signature or an import bearer -- the people who can read it at `GET /pair`
            # anyway. Absent from a file that has none, which is how an older home reads.
            if notebook = Identity::Link.notebook_of(@database.db)
              json.field "notebook", notebook
            end
            # The statement this host holds for the root it serves (plan 2622, HK4), so an asker that trusts
            # that root can move to a new key it signed for. None for another root, or before one is held.
            if (root = @home_root.call) && (statement = statement_for(root))
              json.field "statement" { HostStatement.write(json, statement) }
            end
          end
        end
        log("200 /host")
      end

      # The name `/host` gives for this machine, so the phone's chip can
      # read "nixos · 14:22" (Paul, 2026-11-19, on note 1564: "Home sends
      # its name"). It is the name this machine records on its own writes.
      # For display only: the host proof does not cover it, and `/host`
      # sits behind the gate, so only an admitted client learns it (one
      # holding the code, a linked machine signing, or an import bearer).
      private def host_name : String
        Attribution.host
      end
    end
  end
end
