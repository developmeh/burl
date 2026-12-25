require "../sync_up"
require "../private_temp"

module Burl
  module Serve
    # The up direction by diff (plan 247, slice B; design note 1930, "Up by
    # diff"): a phone's upload and the desk's send as the objects home
    # lacks, drained from objects. Beside `host_sync.cr`, whose gate and
    # switch they share. A 404 here is an older home, and the sender
    # uploads its whole file to `/receive` as before.
    class Host
      # POST /sync/up with a JSON body, a `SyncExchange::Up`. Answers what
      # `/receive` answers for a drain, as JSON. 409 with `{"lacking":
      # [digests]}` when it names attachment bytes home does not hold:
      # the sender posts each to `/sync/up/file` and asks again. Any other
      # 409 is a drain refused (a missing child, a refused base), and the
      # sender uploads its whole file to `/receive`, which answers it as a
      # file would be answered.
      SYNC_UP_ROUTE = "/sync/up"

      # POST `/sync/up/file?digest=<sha-256 hex>` with an attachment's bytes
      # as the body: kept here by digest, with no note, for the drain that
      # names them. 204, or 400 when the bytes are not that digest's.
      SYNC_UP_FILE_ROUTE = "/sync/up/file"

      # On `/roots` when this host takes `/sync/up`: "on". Absent from an
      # older host, whose sender then sends the whole file.
      SYNC_UP_HEADER = "X-Burl-Sync-Up"

      # The largest `/sync/up` body taken (the break pass on 7c88b1e95, M2).
      # Parsed whole, so it is held in memory, unlike `/receive`'s file,
      # which is spooled. 64 MiB is over the 45.6 MB of objects a first pull
      # of burl.burl by diff measured (design note 1930), so a first send
      # of that size still goes by diff. A larger one is a 413, and the
      # sender sends its whole file to `/receive` instead.
      SYNC_UP_MAX_JSON = 64_i64 * 1024 * 1024

      # How long bytes sent ahead of an upload wait in the spool for it.
      UP_BYTES_MAX_AGE = 1.hour

      # What the specs shorten.
      property sync_up_json_cap : Int64 = SYNC_UP_MAX_JSON

      # The most bytes that may wait in the spool for uploads at once, nil
      # for `@max_receive_bytes` (M1: without it, bytes no upload names
      # could pile up for an hour each). A spec shortens it.
      property up_bytes_cap : Int64? = nil

      # The most files that may wait in the spool for uploads at once (the
      # second re-run, MEDIUM 4: a cap on bytes alone let tiny files pile
      # up as directory entries). 10,000 keeps listing the spool, done once
      # per request, a matter of milliseconds; a send naming more bytes than
      # that is turned away by `/sync/up/file`, and the client sends its
      # whole file instead. Not measured against a real notebook's count of
      # attachments.
      UP_BYTES_MAX_FILES = 10_000

      # What a spec shortens.
      property up_files_cap : Int32 = UP_BYTES_MAX_FILES

      # Where bytes sent ahead of an upload wait, outside the notebook
      # (M1): a folder this host makes under `@spool` when it first admits
      # an upload, with a random name and mode 0700, and removes when it
      # stops (`#close`). It holds one subfolder per sender, so one sender's
      # upload never spends or counts against bytes another sent (the
      # second re-run, LOW 7), and each upload's body while it is read. Nil
      # until then. Bytes do not outlive the host: after a restart a sender
      # is told they are lacking and sends them again.
      @up_bytes_root : String? = nil

      private def up_bytes_root! : String
        @up_bytes_root ||= Burl::PrivateTemp.dir(@spool, "burl-sync-up")
      end

      # The folder `holder`'s bytes wait in, or nil before any are stored.
      private def up_bytes_dir(holder : String) : String?
        @up_bytes_root.try { |root| File.join(root, Digest::SHA256.hexdigest(holder)[0, 16]) } # rule:upholder
      end

      # Removes the folder bytes sent ahead wait in, with whatever is left.
      private def remove_up_bytes_root : Nil
        if root = @up_bytes_root
          @up_bytes_root = nil
          Burl::PrivateTemp.remove_dir(root)
        end
      end

      # Whether `path` is a directory itself, not a link to one.
      private def up_real_dir?(path : String) : Bool
        File.info?(path, follow_symlinks: false).try(&.directory?) || false
      end

      # Drops spooled bytes older than `UP_BYTES_MAX_AGE`, which no upload
      # came for, and answers how many files and bytes still wait, in one
      # pass over this host's folder. Asked at every `/sync/up` and
      # `/sync/up/file`. Nothing is followed through a link: a sender's
      # entry that is not a directory is skipped, and inside one only
      # regular files are counted or deleted.
      private def sweep_up_bytes : {Int32, Int64}
        cutoff = Time.utc - UP_BYTES_MAX_AGE
        files = 0
        bytes = 0_i64
        root = @up_bytes_root || return {files, bytes}
        Dir.each_child(root) do |holder|
          dir = File.join(root, holder)
          next unless up_real_dir?(dir)
          Dir.each_child(dir) do |name|
            path = File.join(dir, name)
            info = File.info?(path, follow_symlinks: false) || next
            next unless info.file?
            if info.modification_time < cutoff # rule:upsweep
              File.delete?(path)
            else
              files += 1
              bytes += info.size
            end
          end
          remove_if_empty(dir)
        end
        {files, bytes}
      end

      # Deletes spent bytes at `path` when it is a regular file.
      private def spend_up_bytes(path : String) : Nil
        File.delete?(path) if File.info?(path, follow_symlinks: false).try(&.file?)
      end

      private def remove_if_empty(dir : String) : Nil
        Dir.delete(dir) if up_real_dir?(dir) && Dir.empty?(dir)
      rescue File::Error
      end

      private def serve_sync_up(context : HTTP::Server::Context) : Nil
        # Never past what this host takes by `/receive` either.
        with_up_spool(context, "json", Math.min(@sync_up_json_cap, @max_receive_bytes)) do |path, _sha, holder| # rule:upreceivecap
        # Before the body is read into memory.
          next refuse(context, 503, HOST_STOPPED) unless wait_for_writes
          sweep_up_bytes
          up = begin
            File.open(path) { |file| SyncExchange::Up.from_json(file) }
          rescue JSON::ParseException | JSON::SerializableError
            return refuse(context, 400, "POST #{SYNC_UP_ROUTE} takes a SyncExchange::Up as JSON")
          end
          # Before anything reads a file by a name the upload gave (the
          # second re-run, HIGH): `lacking` looks digests up in the spool.
          begin
            SyncExchange.validate_up!(@database, up) # rule:upvalidatefirst
          rescue ex : SyncExchange::Error
            next refuse(context, 409, "the upload was refused: #{ex.message}")
          end
          up_bytes_dir = up_bytes_dir(holder)
          lacking = SyncExchange.lacking(@database, up, up_bytes_dir)
          unless lacking.empty?
            context.response.status_code = 409
            context.response.content_type = "application/json"
            {lacking: lacking}.to_json(context.response)
            log("409 #{SYNC_UP_ROUTE} #{lacking.size} attachment(s) lacking")
            next
          end
          result = begin
            keeping_alive(context) { drain_up(context, up, up_bytes_dir, holder == Fork::CODE_HOLDER ? nil : holder) }
          ensure
            # The bytes this upload named are spent, whether it committed
            # or was refused (M1). Only a regular file is deleted.
            if dir = up_bytes_dir
              up.notes.each { |n| n.attachments.each { |a| a.digest.try { |d| spend_up_bytes(File.join(dir, d)) if d.matches?(/\A[0-9a-f]{64}\z/) } } } # rule:upspent
              remove_if_empty(dir)
            end
          end
          next unless result
          log("200 #{SYNC_UP_ROUTE} #{up.objects.size} objects (#{result.nothing_to_do ? "nothing to do" : "#{result.conflict_count} conflict(s)"})")
          # Built whole and declared by its SHA-256, so a signed reply covers
          # the counts the sender reports (plan 2622, HK3).
          answer = JSON.build do |json|
            json.object do
              json.field "nothing_to_do", result.nothing_to_do
              json.field "theirs_root", up.root
              if result.nothing_to_do
                json.field "detail", result.detail
              else
                json.field "import_id", result.import_id
                json.field "merged_root", result.merged_root
                json.field "changes", Drains.applied(@database.db, result.import_id)
                json.field "conflict_count", result.conflict_count
                json.field "reorders_declined", result.reorders_declined
              end
            end
          end
          context.response.content_type = "application/json"
          context.response.headers[DIGEST_HEADER] = Digest::SHA256.hexdigest(answer)
          context.response.print(answer)
        end
      end

      private def serve_sync_up_file(context : HTTP::Server::Context) : Nil
        digest = context.request.query_params["digest"]?
        unless digest && digest.matches?(/\A[0-9a-f]{64}\z/)
          return refuse(context, 400, "POST #{SYNC_UP_FILE_ROUTE}?digest=<64 hex digits> names the bytes it sends")
        end
        with_up_spool(context, "bytes", @max_receive_bytes) do |path, sha, holder|
          waiting_files, waiting = sweep_up_bytes
          # Hashed as it streamed to disk, never read into memory (M2).
          next refuse(context, 400, "the bytes sent are not #{digest}") unless sha == digest # rule:updigest
          size = File.size(path)
          cap = @up_bytes_cap || @max_receive_bytes
          if waiting + size > cap # rule:upspoolcap
            next refuse(context, 413, "bytes waiting for uploads here would pass #{cap} bytes")
          end
          if waiting_files + 1 > @up_files_cap # rule:upfilescap
            next refuse(context, 413, "files waiting for uploads here would pass #{@up_files_cap}")
          end
          # Inside this host's own 0700 folder; a sender's folder is made 0700
          # by a plain mkdir.
          up_bytes_root!
          dir = up_bytes_dir(holder).not_nil!
          Dir.mkdir(dir, Burl::PrivateTemp::MODE | 0o100) unless up_real_dir?(dir)
          File.rename(path, File.join(dir, digest))
          context.response.status_code = 204
          log("204 #{SYNC_UP_FILE_ROUTE} #{digest[0, 12]} #{size} bytes")
        end
      end

      # Ingests `up` and drains it, then saves: nil once a refusal is
      # written. The pin `ingest_up!` set goes on every path.
      private def drain_up(context : HTTP::Server::Context, up : SyncExchange::Up, spool : String?,
                           signer : String?) : Import::Result?
        # Asked after `#wait_for_writes`, which the caller did, and after the
        # reply was begun: access can end, or the host stop, in either.
        code_still_open!(context)                            # rule:endupmerge
        return refuse(context, 503, HOST_STOPPED) if @closed # rule:stopupmerge
        pin = begin
          SyncExchange.ingest_up!(@database, up)
        rescue ex : SyncExchange::Error | Merkle::Error
          return refuse(context, 409, "the sent objects were refused: #{ex.message}")
        end
        merged = begin
          Import.apply_objects!(@database, up, "burl-sync-up-#{Process.pid}-#{Random::Secure.hex(6)}",
            spool: spool, peer: signer)
        rescue ex : Import::Refused | Merkle::Error | UnknownSchemaRefused | NewerFileRefused | HeldElsewhereRefused | SyncExchange::Error | SQLite3::Exception | SortKey::Error
          # A row home's own constraints refuse (an identity row, say) is a
          # drain refused, as a file's would be, not a 500.
          return refuse_drain(context, ex)
        ensure
          SyncExchange.release_up!(@database, pin)
        end
        code_did!(context, SYNC_UP_ROUTE) unless merged.nothing_to_do
        @database.save unless merged.nothing_to_do
        merged
      end

      # The body of an admitted `/sync/up` or `/sync/up/file` request,
      # spooled to a file in this host's own folder that the block reads,
      # which is deleted after. Admitted
      # as `/sync/tree` is (`#tree_body`): a signed request states its
      # length and is refused over the cap on that alone, then passes a
      # push's head check before a byte is read, and its body is checked
      # against the request signature once spooled. Any other credential is
      # admitted as on every route, then held to the same cap. The block
      # gets the file, its SHA-256, taken as it streamed, and the holder:
      # the signer whose signature verified, or the code's.
      private def with_up_spool(context : HTTP::Server::Context, kind : String, cap : Int64, & : String, String, String ->) : Nil
        signed = context.request.headers.has_key?(SignedRequest::SIGNER_HEADER) &&
                 !bearer_token(context) && !session_valid?(context)
        declared = context.request.headers["Content-Length"]?.try(&.to_i64?)
        head = nil.as({String, String}?)
        holder = Fork::CODE_HOLDER
        route = context.request.path
        if signed
          return refuse(context, 411, "a signed POST #{route} states its Content-Length") unless declared
          return up_too_big(context, route, cap) if declared > cap # rule:upcap
          head = admit_signed_push(context, declared) || return    # rule:uphead
        else
          holder = admitted_holder(context) || return
          return up_too_big(context, route, cap) if declared && declared > cap
        end
        # After admission, so a caller with no credential learns nothing of
        # the route and spends none of its work (L2). Before the body, so a
        # route that is off reads none of it.
        ReplySignature.when_asked(context, @host_key)
        return refuse(context, 404, "no route #{route} on this host") unless @sync_enabled # rule:upoff
        return refuse(context, 403, "receiving is disabled on this host") unless @receive_enabled
        # In this host's own folder, created there and nowhere else
        # (`File.tempfile` opens with O_CREAT and O_EXCL, at 0600), so bytes
        # renamed from it into a sender's folder never leave that folder.
        file = File.tempfile("body-", ".#{kind}", dir: up_bytes_root!)
        path = file.path
        begin
          digest = OpenSSL::Digest.new("SHA256")
          written = up_spool(context.request.body, file, digest, cap) || return up_too_big(context, route, cap)
          if declared && written != declared
            return refuse(context, 400, "the #{route} body ended before its Content-Length")
          end
          sha = digest.final.hexstring
          if (signer = head) && !signed_body_admit?(context, signer[0], signer[1], sha) # rule:upsigned
            return refuse(context, 401, SIGNED_BODY_REFUSED)
          end
          yield path, sha, head.try(&.[0]) || holder
        ensure
          File.delete?(path)
        end
      end

      # Copies `source` into `file`, hashing it, and closes `file`: the
      # bytes written, or nil past the cap.
      private def up_spool(source : IO?, file : File, digest : OpenSSL::Digest, cap : Int64) : Int64?
        written = 0_i64
        begin
          return written unless source
          buffer = Bytes.new(64 * 1024)
          while (read = source.read(buffer)) > 0
            written += read
            return nil if written > cap
            file.write(buffer[0, read])
            digest.update(buffer[0, read])
          end
        ensure
          file.close
        end
        written
      end

      private def up_too_big(context : HTTP::Server::Context, route : String, cap : Int64) : Nil
        refuse(context, 413, "a #{route} body over #{cap} bytes is not allowed")
      end
    end
  end
end
