require "http/server"
require "compress/gzip"

module Burl
  module Serve
    # Byte ranges on `/burl` and `/file/<sha256>`: the unit, a checked
    # span, reading a request's `Range` against the representation in
    # hand, and answering with 206 or 416. Kept beside `host.cr` so that
    # file stays under the 500-line shape limit, as `host_phone.cr` and
    # `host_pair.cr` are.
    class Host
      # The only range unit this server understands, and what
      # `Accept-Ranges` says.
      RANGE_UNIT = "bytes"

      # One byte range, already checked against the snapshot in hand:
      # `first` and `last` are inclusive and both are inside the file.
      record Span, first : Int64, last : Int64 do
        def length : Int64
          last - first + 1
        end
      end

      # The 206 / 416 / 200 triad, written once, for a body that can be
      # written by offset.
      #
      # `/burl` and `/file/<hash>` answer a `Range` by the same rule out
      # of storage that could hardly be less alike -- a spooled file and
      # a `seek(2)` on one side, rows in SQLite on the other. What they
      # share is this shape and `#requested_range`; what differs is the
      # block. Two implementations of one rule that drift apart is the
      # defect this repo pays for most often, and here the currency it
      # would be paid in is a `.burl` spliced out of two representations.
      #
      # `subject` names the thing in the 416 sentence, `label` names it
      # in the log, and neither is a behaviour switch: every status code,
      # header and boundary below is decided identically for both.
      private def serve_ranged(context : HTTP::Server::Context,
                               etag : String, size : Int64,
                               subject : String, label : String,
                               gzip : Bool = false,
                               & : Int64, Int64, IO -> Nil) : Nil
        response = context.response
        response.headers["Accept-Ranges"] = RANGE_UNIT

        case span = requested_range(context.request, etag, size)
        when :unsatisfiable
          # RFC 9110 §15.5.17. `Content-Range: bytes */size` is the half
          # that makes it actionable: it tells a client whose offset ran
          # past the end how long the resource actually is, so its next
          # attempt can be a whole fetch rather than another guess.
          response.status_code = 416
          response.headers["Content-Range"] = "#{RANGE_UNIT} */#{size}"
          response.headers.delete("Content-Disposition")
          response.content_type = "text/plain"
          response.print("that range is outside this #{subject}'s #{size} bytes\n")
          log("416 #{label} (#{size} bytes)")
        when Span
          response.status_code = 206
          response.headers["Content-Range"] =
            "#{RANGE_UNIT} #{span.first}-#{span.last}/#{size}"
          response.content_length = span.length
          yield span.first, span.last, response
          log("206 #{label} (#{span.first}-#{span.last}/#{size})")
        else
          zipped = gzip && gzip_accepted?(context.request)
          encoded_body(context, size, zipped) { |sink| yield 0_i64, size - 1, sink }
          log("200 #{label} (#{size} bytes#{zipped ? ", gzip" : ""})")
        end
      end

      # The raw size of a gzipped answer. A client that decodes drops the
      # `Content-Length` of the compressed body, and a progress bar and a
      # truncation check both read it, so the size travels in its own
      # header.
      RAW_LENGTH_HEADER = "X-Burl-Raw-Length"

      # Level 1: the transfer should cost the host little CPU, since the
      # host is often a person's laptop running the UI. The level is
      # measured in plan 247's WIRECOMPRESS note.
      GZIP_LEVEL = Compress::Deflate::BEST_SPEED

      # The request header a client sends to be gzipped. It is burl's own
      # and not `Accept-Encoding`: Crystal's `HTTP::Client` sends
      # `Accept-Encoding: gzip, deflate` by default, so every older burl
      # already "accepts" gzip, and the body it would then get has no
      # `Content-Length` -- a first fetch of it writes no `.meta` and cannot
      # resume. Only a client written for this answer asks for it.
      ENCODING_HEADER = "X-Burl-Encoding"

      # Whether the request carries the marker, as `gzip`. Anything else
      # (no header, `identity`, an empty value, `Accept-Encoding` alone)
      # is "no": that client gets the bytes this host always sent. Never
      # for HTTP/1.0, which has no chunked body to carry an unknown length.
      private def gzip_accepted?(request : HTTP::Request) : Bool
        return false if request.version == "HTTP/1.0"
        request.headers[ENCODING_HEADER]?.try(&.strip.compare("gzip", case_insensitive: true)) == 0
      end

      # Writes a whole body to `response`: plain, with its `Content-Length`
      # as ever, or gzipped when `zipped`. A gzipped body is chunked with
      # no length, carries `Vary` and the raw size, and its digest and
      # ETag still name the raw bytes. The gzip writer is closed before
      # this returns, so a failure to write its trailer raises here.
      private def encoded_body(context : HTTP::Server::Context, size : Int64, zipped : Bool, & : IO -> Nil) : Nil
        response = context.response
        unless zipped
          response.content_length = size
          yield response
          return
        end
        response.headers["Content-Encoding"] = "gzip"
        response.headers["Vary"] = ENCODING_HEADER
        response.headers[RAW_LENGTH_HEADER] = size.to_s
        Compress::Gzip::Writer.open(response, level: GZIP_LEVEL) { |sink| yield sink }
      end

      # What a `Range` header asked for, or `nil` for "the whole thing"
      # and `:unsatisfiable` for an offset past the end.
      #
      # **A `size` and an `etag`, and nothing else.** That was true when
      # only `/burl` called it and it is why #345 was a call rather than
      # a second parser: `/file/<sha256>` passes a row's length and a
      # content hash where the snapshot passes a file's length and a
      # digest of it, and every branch below is the same branch.
      #
      # ## Resumption saves the client's network, and not always the
      # host's work
      #
      # Worth saying out loud, because the shape of this method hides it,
      # and the two routes differ.
      #
      # For `/burl` a range request still publishes a whole snapshot and
      # still hashes every byte of it -- it has to, because the `ETag` is
      # that hash and the hash is what makes the resume sound. So a
      # resumed snapshot fetch costs the host exactly what a fresh one
      # costs and saves the client everything it already has.
      #
      # For `/file` it is cheaper on both sides once the tier-1 index is
      # warm: the length comes off the row, and a `bytes=N-` on a *stored*
      # blob reads and writes only the tail. A deflated blob still
      # inflates from the start, because nothing records where a chunk
      # begins in the original (see `Attachments#read_chunks`) -- but
      # that is CPU rather than network, which is the trade a resume
      # wants.
      #
      # Neither is the right trade for a host being asked for one byte at
      # a time. Nothing here rate-limits that beyond the code gate, which
      # is a bound rather than a defence.
      #
      # ## Why `If-Range` can be trusted here
      #
      # `If-Range` is only sound with a **strong** validator -- one that
      # changes whenever the bytes do. Ours is the snapshot's SHA-256,
      # and a snapshot is republished per request, so the question is
      # whether two publications of one database state produce the same
      # bytes. ADR-0017 made the polyglot tail a pure function of the
      # notes for exactly this kind of reason, and ADR-0034's
      # consequences state the result: "two clients fetching between
      # edits get byte-identical files". `serve_spec.cr` asserts it
      # rather than trusting this paragraph.
      #
      # And if that ever stopped being true, the failure is benign in one
      # direction only, which is the direction it falls: a validator that
      # changed when it should not have makes the host answer 200 with
      # the whole file, so a resume becomes a restart. A validator that
      # stayed the same when the bytes changed would splice two files
      # together, which is why it is asserted and not assumed.
      #
      # None of that argument is owed by `/file/<sha256>`, and
      # `#serve_blob` says why: there the validator is the resource's own
      # name, so the dangerous direction is not merely unlikely, it
      # cannot be built.
      private def requested_range(request : HTTP::Request,
                                  etag : String, size : Int64) : Span | Symbol | Nil
        header = request.headers["Range"]?
        return nil unless header

        # A mismatch is not an error: RFC 9110 §13.1.5 says to ignore the
        # `Range` and send the whole representation, which is precisely
        # the behaviour a resuming client wants -- it finds out the file
        # moved by being handed the new one.
        if_range = request.headers["If-Range"]?
        return nil if if_range && if_range != etag

        return nil unless header.starts_with?("#{RANGE_UNIT}=")
        spec = header[(RANGE_UNIT.size + 1)..].strip

        # One range only. A `multipart/byteranges` answer is real work
        # for a request resumption never makes, and ignoring a `Range`
        # is always allowed -- so the expensive case degrades into the
        # correct one rather than into a bug.
        return nil if spec.includes?(',')

        first_text, _, last_text = spec.partition('-')
        return nil if first_text.empty? && last_text.empty?

        # Digits only. `to_i64?` also takes a sign and padding, and a
        # suffix of `--64` became a span whose last byte precedes its
        # first: a negative length, and a 500 after the 206 headers were
        # set (security pass 1, S3). A `Range` we cannot read is ignored,
        # which RFC 9110 allows, and the whole body is sent.
        return nil unless {first_text, last_text}.all? { |text| text.each_char.all?(&.ascii_number?) }

        if first_text.empty?
          # `bytes=-N`: the last N bytes. Not what this client sends, and
          # supported because `curl -r -N` does and a half-implemented
          # `Accept-Ranges: bytes` is worse than none.
          suffix = last_text.to_i64?
          return nil unless suffix
          return :unsatisfiable if suffix.zero? || size.zero?
          first = suffix >= size ? 0_i64 : size - suffix
          return Span.new(first, size - 1)
        end

        first = first_text.to_i64?
        return nil unless first
        return :unsatisfiable if first >= size || first < 0
        last = last_text.empty? ? size - 1 : (last_text.to_i64? || size - 1)
        last = size - 1 if last >= size
        return :unsatisfiable if last < first
        Span.new(first, last)
      end
    end
  end
end
