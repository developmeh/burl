require "http/client"
require "json"
require "digest/sha256"
require "random/secure"
require "./host"
require "crypto/subtle"
require "uri"
require "./host_key"
require "./known_hosts"

module Burl
  module Serve
    # The other end of ADR-0034 §5 and §9: ask a host what roots it names,
    # or fetch its snapshot and keep it only if the bytes check out.
    #
    # Pull-only, and there is deliberately nothing here that sends a
    # `.burl` anywhere. Phase 2 -- reintegrating from somebody else's
    # server -- is this same client run by the machine that wants to
    # drain, followed by the local engine on the file it fetched. That
    # keeps a "remote drain" a drain the fetching machine chose, at its
    # own screen, with its own resolver (#149), and means burl never needs
    # a route that causes a write on another machine.
    module Client
      class Error < Exception; end

      # The host answered, and the answer was no.
      class Refused < Error; end

      # The bytes arrived and are not what the host said they were.
      class Corrupt < Error; end

      # The transfer stopped early. **Deliberately not a `Corrupt`**, and
      # the split is the whole of resumption's safety rule: an incomplete
      # transfer is bytes that are *right as far as they go*, so they are
      # kept and the next attempt continues from them; a corrupt one is
      # bytes that are wrong, so they are deleted, because a partial that
      # can never hash correctly would poison every retry that resumed
      # from it. One symptom, two disposals, and choosing the wrong one
      # is either a wasted download or an unfetchable host.
      class Incomplete < Error; end

      # Something answered, and it did not prove it was the machine whose
      # screen the code was read off.
      class Unverified < Error; end

      # A host as this client knows it: the key it handed over and the
      # fingerprint derived from that key. **Derived here, never taken
      # from the host** -- a fingerprint the host stated would be a claim
      # compared against itself.
      record Identity, key : Bytes, fingerprint : String do
        def proof(nonce : String) : String
          HostKey.proof_with(key, nonce)
        end
      end

      # What a completed fetch did. `resumed_from` is zero for a transfer
      # that started at the beginning, which is what a caller prints a
      # different sentence for.
      record Fetched,
        path : String,
        bytes : Int64,
        resumed_from : Int64,
        digest : String do
        def resumed? : Bool
          !resumed_from.zero?
        end
      end

      # One root as `/roots` reports it.
      record Root, name : String, hash : String, kind : String, created_at : String

      record Roots, live : String, roots : Array(Root) do
        # ADR-0034 §2, evaluated locally: the trees this side also names.
        # The **caller** intersects rather than the host, which is the
        # whole point of the rule being derived -- neither end has to be
        # trusted to answer a question about the other.
        def shared_with(mine : Enumerable(String)) : Array(Root)
          named = mine.to_set
          roots.select { |root| named.includes?(root.hash) }
        end
      end

      # Ask a host who it is, and derive its fingerprint from the answer.
      #
      # Behind the gate, so the code goes first -- `HostKey`'s comment
      # argues why that ordering is the right one and what it costs.
      def self.identify(base_url : String, code : String) : Identity
        nonce = Random::Secure.hex(16)
        response = get(base_url, "/host", code, nonce)
        parsed = JSON.parse(response.body)
        hex = parsed["key"]?.try(&.as_s?)
        raise Unverified.new("#{base_url} answered /host with no key") unless hex
        key = begin
          HostKey.from_hex(hex).key
        rescue ArgumentError
          raise Unverified.new("#{base_url} answered /host with something that is not a host key")
        end
        verify_proof!(base_url, response.headers, key, nonce)
        Identity.new(key, HostKey.fingerprint_of(key))
      end

      # The whole SSH model in one call: learn who answered, refuse if it
      # is not who the caller named, refuse if it is not who this machine
      # pinned last time, and pin it if this is the first time.
      #
      # `expect` is a fingerprint somebody read off the host's screen. It
      # is checked **before** the pin store, so a first use with a
      # fingerprint in hand is protected even though `known_hosts` is
      # empty -- which is precisely the case SSH's own trust-on-first-use
      # cannot cover and burl's can, because burl's out-of-band channel
      # (the screen showing the code) is already part of the ritual.
      def self.authenticate(base_url : String, code : String,
                            expect : String? = nil,
                            known_hosts : String = KnownHosts.path) : {Identity, KnownHosts::Verdict}
        identity = identify(base_url, code)
        if expect && expect != identity.fingerprint
          raise Unverified.new(
            "#{base_url} offered #{identity.fingerprint} and you named #{expect}. " \
            "Nothing was fetched")
        end
        {identity, KnownHosts.check!(base_url, identity.fingerprint, known_hosts)}
      end

      # What a host names. Cheap: no snapshot is taken to answer it.
      def self.roots(base_url : String, code : String,
                     identity : Identity? = nil) : Roots
        nonce = identity ? Random::Secure.hex(16) : nil
        response = get(base_url, "/roots", code, nonce)
        if identity && nonce
          verify_proof!(base_url, response.headers, identity.key, nonce)
        end
        parsed = JSON.parse(response.body)
        Roots.new(
          live: parsed["live"].as_s,
          roots: parsed["roots"].as_a.map { |row|
            Root.new(
              name: row["name"].as_s,
              hash: row["hash"].as_s,
              kind: row["kind"].as_s,
              created_at: row["created_at"].as_s)
          })
      end

      # One attachment's bytes by content hash, or nil if the host holds
      # nothing under that hash (ticket #337, ADR-0038).
      #
      # **Nothing here checks the digest, and that is deliberate.** The
      # hash these bytes are named by is the handle in the caller's own
      # `files` row, so the check belongs where the write is --
      # `Attachments#fill!` raises `DigestMismatch` before it opens a
      # write window, which is the one door bytes can enter a database
      # through. A second check here would be a check somebody could
      # later be tempted to call sufficient.
      #
      # A 404 is an answer rather than a failure: a light copy carried
      # between machines will meet hosts that hold some of its bytes and
      # not others, and "not this one" is a fact to report per handle. It
      # is separated from a refusal *after* the status test below so that
      # a 401 or a 429 -- neither of which carries a host proof, since
      # both are decided before the gate lets a request that far -- still
      # arrives as the host's own sentence.
      def self.blob?(base_url : String, code : String, hash : String,
                     identity : Identity? = nil) : Bytes?
        nonce = identity ? Random::Secure.hex(16) : nil
        uri = URI.parse(base_url)
        bytes = nil.as(Bytes?)

        HTTP::Client.new(uri) do |http|
          http.get("#{Host::FILE_PREFIX}#{hash}", headers: headers(code, nonce)) do |response|
            unless response.success? || response.status_code == 404
              detail = begin
                response.body_io.gets_to_end.strip
              rescue
                ""
              end
              raise refused(response.status_code, response.status.description, detail)
            end

            # Before the body is read, for `#fetch`'s reason one step
            # earlier: a machine that cannot prove which one it is does
            # not get to hand this process any bytes at all.
            if identity && nonce
              verify_proof!(base_url, response.headers, identity.key, nonce)
            end

            next if response.status_code == 404

            buffer = IO::Memory.new
            IO.copy(response.body_io, buffer)
            bytes = buffer.to_slice
          end
        end

        bytes
      end

      # Fetch the host's snapshot to `destination`, verifying before
      # keeping.
      #
      # Written to a dot-prefixed sibling and `rename(2)`d into place, so
      # a caller watching the destination directory sees a whole `.burl`
      # or nothing -- the same discipline `Database#publish_snapshot_to`
      # holds at the other end, and for the same reason.
      #
      # **Refuses to overwrite**, like `Database#save_copy_to`: a fetched
      # database landing on top of one somebody has been editing is the
      # single worst thing this could do, and there is no undo for it.
      #
      # ## Resumption, and why the partial has a name you can predict
      #
      # ADR-0016 §7 listed "discovery, pairing, authentication, framing,
      # resumption" as the transport's cost and ADR-0034 closed every one
      # of them but the last, saying only that Range requests were "the
      # obvious place resumption goes later". This is later.
      #
      # The partial is `.<name>.part` beside the destination, which is a
      # deliberate change from the pid-and-random temporary phase 1 used:
      # a name only the process that made it can find is a name no second
      # attempt can resume from. The cost of a predictable name is that
      # two fetches to one destination would interleave, so it is held
      # under a non-blocking `flock` -- the same tool `Database` uses one
      # directory over, for the same reason and with the same failure
      # (whoever is second is refused, rather than both of them being
      # half right).
      #
      # Beside it, `.<name>.part.meta` holds the `ETag` the bytes came
      # from and the length they are part of. **Both are needed and
      # neither is redundant.** Without the ETag a resume cannot say
      # "only if this is still the same file", and a host whose database
      # moved between attempts would splice two `.burl`s into one that
      # opens, has a plausible header, and is silently wrong. Without the
      # length there is no "N of M" to print and no way to notice a
      # partial that has already overrun.
      #
      # A partial with no meta is not resumed -- it is started over. That
      # is the conservative direction of the same rule.
      def self.fetch(base_url : String, code : String, destination : String,
                     resume : Bool = true, identity : Identity? = nil) : Fetched
        refuse_existing!(destination)

        partial = partial_path(destination)
        meta_path = meta_path_for(destination)
        start = 0_i64
        validator = nil.as(String?)

        if resume && File.exists?(partial) && (meta = read_meta(meta_path))
          have = File.size(partial)
          # A partial at or past the length it claims to be part of is
          # not a resume point: either the meta is stale or the last
          # attempt overran, and both are answered by starting again
          # rather than by asking for bytes past the end.
          if have > 0 && have < meta[:length]
            start = have
            validator = meta[:etag]
          end
        end

        digest = Digest::SHA256.new
        streamed = 0_i64
        total = nil.as(Int64?)
        claimed_digest = nil.as(String?)
        resumed_from = 0_i64
        interrupted = nil.as(IO::Error?)

        nonce = identity ? Random::Secure.hex(16) : nil
        request_headers = headers(code, nonce)
        if start > 0 && (tag = validator)
          request_headers["Range"] = "#{Host::RANGE_UNIT}=#{start}-"
          request_headers["If-Range"] = tag
        end

        uri = URI.parse(base_url)
        HTTP::Client.new(uri) do |http|
          http.get("/burl", headers: request_headers) do |response|
            unless response.success?
              # A streamed response has no `body`, so the host's own
              # sentence has to be read off the socket here rather than
              # by `.refusal`. Nothing on disk is touched: a refusal
              # leaves a partial from an earlier attempt exactly where it
              # was, because "the host said no" is no evidence at all
              # about bytes it handed over yesterday.
              detail = begin
                response.body_io.gets_to_end.strip
              rescue
                ""
              end
              raise refused(response.status_code, response.status.description, detail)
            end

            # Before a byte is written, so a host that cannot prove
            # itself never gets to put anything on this disk at all.
            if identity && nonce
              verify_proof!(base_url, response.headers, identity.key, nonce)
            end

            claimed_digest = response.headers[Host::DIGEST_HEADER]?
            if response.status_code == 206
              range = parse_content_range(response.headers["Content-Range"]?)
              unless range
                raise Corrupt.new(
                  "the host answered 206 with no usable Content-Range, so the bytes cannot be placed")
              end
              unless range[:first] == start
                raise Corrupt.new(
                  "asked to resume at #{start} and the host sent from #{range[:first]}")
              end
              total = range[:total]
              resumed_from = start
            else
              # 200: either nothing was asked for, or `If-Range` did not
              # match and the host is quite correctly handing over the
              # whole representation instead. Both mean start over.
              start = 0_i64
              total = response.headers["Content-Length"]?.try(&.to_i64?)
            end

            file = File.open(partial, "a+")
            begin
              begin
                file.flock_exclusive(blocking: false)
              rescue IO::Error
                raise Refused.new("another fetch is already writing #{partial}")
              end

              if start.zero?
                file.truncate(0)
              else
                # Re-hash what is already on disk, so the digest at the
                # end covers the *assembled* file rather than the part
                # that happened to arrive this time. Without this a
                # resumed fetch would verify a suffix and keep a whole
                # file nobody checked.
                file.rewind
                buffer = Bytes.new(64 * 1024)
                while (read = file.read(buffer)) > 0
                  digest.update(buffer[0, read])
                end
              end

              # Written before the stream rather than after it, because
              # the case it exists for is the one where the stream does
              # not finish.
              if (length = total) && (tag = response.headers["ETag"]?)
                write_meta(meta_path, tag, length)
              end

              buffer = Bytes.new(64 * 1024)
              begin
                while (read = response.body_io.read(buffer)) > 0
                  slice = buffer[0, read]
                  file.write(slice)
                  digest.update(slice)
                  streamed += read
                end
              rescue ex : IO::Error
                # A dropped connection, or a body that stopped before its
                # `Content-Length` said it would. **Measured rather than
                # assumed**: Crystal's fixed-length body reader raises
                # `IO::EOFError` on the second case rather than returning
                # a short read, so a truncated transfer arrives here as
                # an exception and never as a loop that simply ends.
                #
                # Not re-raised, because the bytes already written are
                # good -- that is the entire premise of resuming. The
                # length check below is what turns this into the
                # resumable refusal, and it is the same check a clean
                # short body would fail.
                interrupted = ex
              end
            ensure
              file.close
            end
          end
        end

        written = start + streamed
        expected_length = total

        if (length = expected_length) && written < length
          # Kept, and named as resumable in the sentence itself. This is
          # the branch phase 1 called `Corrupt` and cut short.
          raise Incomplete.new(
            "#{written} of #{length} bytes; the transfer stopped early -- " \
            "run the same fetch again to resume from #{partial}")
        end
        if expected_length.nil? && interrupted
          # No `Content-Length` to measure against, so the interruption
          # itself is the only evidence there is. Kept for the same
          # reason, and the sentence has to carry the underlying error
          # because nothing else here knows what went wrong.
          raise Incomplete.new(
            "#{written} bytes and then #{interrupted.message}; the host sent no length, " \
            "so run the same fetch again to resume from #{partial}")
        end
        if (length = expected_length) && written > length
          discard(partial, meta_path)
          raise Corrupt.new(
            "received #{written} bytes for a #{length} byte file; the partial was discarded")
        end

        expected = claimed_digest
        unless expected
          discard(partial, meta_path)
          raise Corrupt.new("the host sent no #{Host::DIGEST_HEADER}, so the bytes cannot be checked")
        end
        actual = digest.final.hexstring
        unless actual == expected
          # **Discarded, not kept.** A partial whose assembled bytes hash
          # wrong can never be resumed into a right answer, so keeping it
          # would make every subsequent attempt fail in exactly the same
          # way while looking like a network problem.
          discard(partial, meta_path)
          raise Corrupt.new(
            "sha256 #{actual[0, 12]}... does not match the #{expected[0, 12]}... " \
            "the host claimed; the partial was discarded")
        end

        # Asked again, because the whole transfer happened in between and
        # the first check is only as fresh as the moment it was made.
        refuse_existing!(destination)
        File.rename(partial, destination)
        File.delete(meta_path) if File.exists?(meta_path)
        Fetched.new(destination, written, resumed_from, actual)
      end

      # Throw away a partial and its meta. Only ever called for bytes
      # that are *wrong*; an interrupted transfer keeps both.
      def self.discard(partial : String, meta : String) : Nil
        File.delete(partial) if File.exists?(partial)
        File.delete(meta) if File.exists?(meta)
      end

      # Throw away whatever is parked for `destination`, so a caller can
      # start over on purpose. The verb behind `fetch --restart`.
      def self.discard_partial(destination : String) : Bool
        partial = partial_path(destination)
        existed = File.exists?(partial)
        discard(partial, meta_path_for(destination))
        existed
      end

      # How much of `destination` is already on disk, and out of how
      # much. `nil` when there is nothing parked.
      def self.parked(destination : String) : NamedTuple(have: Int64, length: Int64)?
        partial = partial_path(destination)
        return nil unless File.exists?(partial)
        meta = read_meta(meta_path_for(destination))
        return nil unless meta
        {have: File.size(partial), length: meta[:length]}
      end

      def self.partial_path(destination : String) : String
        File.join(File.dirname(destination), ".#{File.basename(destination)}.part")
      end

      def self.meta_path_for(destination : String) : String
        "#{partial_path(destination)}.meta"
      end

      private def self.refuse_existing!(destination : String) : Nil
        return unless File.exists?(destination)
        raise Refused.new("#{destination} already exists; fetch somewhere else")
      end

      private def self.write_meta(path : String, etag : String, length : Int64) : Nil
        File.write(path, {"etag" => etag, "length" => length}.to_json)
      rescue File::Error | IO::Error
        # An unwritable directory is not a reason to refuse a transfer
        # that is otherwise about to succeed -- the same call `DeviceId`
        # makes about its config file. The cost is that this fetch is not
        # resumable, which is exactly the state everything was in before
        # this method existed.
      end

      private def self.read_meta(path : String) : NamedTuple(etag: String, length: Int64)?
        return nil unless File.exists?(path)
        parsed = JSON.parse(File.read(path))
        etag = parsed["etag"]?.try(&.as_s?)
        length = parsed["length"]?.try(&.as_i64?)
        return nil unless etag && length
        {etag: etag, length: length}
      rescue JSON::ParseException | File::Error | IO::Error
        nil
      end

      # `bytes FIRST-LAST/TOTAL`, and nothing else -- a `*` total is
      # legal on a 416 and meaningless on a 206.
      private def self.parse_content_range(header : String?)
        return nil unless header
        return nil unless header.starts_with?("#{Host::RANGE_UNIT} ")
        span, _, total_text = header[(Host::RANGE_UNIT.size + 1)..].strip.partition('/')
        first_text, _, last_text = span.partition('-')
        first = first_text.to_i64?
        last = last_text.to_i64?
        total = total_text.to_i64?
        return nil unless first && last && total
        {first: first, last: last, total: total}
      end

      private def self.get(base_url : String, path : String, code : String,
                           nonce : String? = nil) : HTTP::Client::Response
        uri = URI.parse(base_url)
        response = HTTP::Client.new(uri) { |http| http.get(path, headers: headers(code, nonce)) }
        raise refusal(response) unless response.success?
        response
      end

      private def self.headers(code : String, nonce : String? = nil) : HTTP::Headers
        built = HTTP::Headers{Host::CODE_HEADER => code}
        built[Host::NONCE_HEADER] = nonce if nonce
        built
      end

      # A missing proof and a wrong proof get **different sentences**, and
      # the difference is worth the extra line: a host that sent nothing
      # is probably an older burl or something that is not burl at all,
      # and a host that sent the wrong thing is a machine holding a
      # different key. The first is a version problem and the second is
      # the attack this exists for.
      private def self.verify_proof!(base_url : String, headers : HTTP::Headers,
                                     key : Bytes, nonce : String) : Nil
        offered = headers[Host::PROOF_HEADER]?
        unless offered
          raise Unverified.new(
            "#{base_url} sent no #{Host::PROOF_HEADER}, so it did not prove which machine it is")
        end
        expected = HostKey.proof_with(key, nonce)
        # Constant time for the same reason `Totp.valid?` is: the value
        # being compared is derived from a secret, and there is no reason
        # to leak how much of it was right.
        return if Crypto::Subtle.constant_time_compare(expected, offered)
        raise Unverified.new(
          "#{base_url} answered with a host proof that does not match its key; " \
          "something between you and it is answering")
      end

      private def self.refusal(response : HTTP::Client::Response) : Refused
        refused(response.status_code, response.status.description, response.body?.try(&.strip) || "")
      end

      # The host's own sentence, not a status code translated back into
      # one. `Host#refuse` writes plain text for exactly this reason: the
      # message a person needs ("wait for it to change") is a thing only
      # the host knows.
      private def self.refused(status_code : Int32, description : String?, detail : String) : Refused
        said = detail.empty? ? (description || "") : detail
        Refused.new("the host answered #{status_code}: #{said}")
      end
    end
  end
end
