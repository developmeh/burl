require "compress/gzip"
require "./wire_setting"

module Burl
  module Serve
    module Client
      # How long the file is once decoded. A plain answer says so in
      # `Content-Length`; a gzip one is decoded by `HTTP::Client` (which
      # asks for gzip by itself, so no `Accept-Encoding` is set here: an explicit
      # `Accept-Encoding` would turn the decoding off), which drops that
      # header, and the host's `X-Burl-Raw-Length` says it instead
      # (plan 247, WIRECOMPRESS). Kept beside `client.cr` so that file
      # stays under the 500-line shape limit.
      private def self.raw_length(headers : HTTP::Headers) : Int64?
        (headers["Content-Length"]? || headers[Host::RAW_LENGTH_HEADER]?).try(&.to_i64?)
      end

      # Adds the opt-in marker to a request's headers when `gzip`. The marker
      # is in no signature (`SignedRequest.statement` covers method, path,
      # body hash, host key and nonce), so it is added after signing.
      private def self.ask_gzip(request_headers : HTTP::Headers, gzip : Bool) : HTTP::Headers
        request_headers[Host::ENCODING_HEADER] = "gzip" if gzip
        request_headers
      end

      # The most bytes an answer may hold once decoded when it is read
      # into memory, or when its host announced no length: 1 GiB, the cap
      # home puts on what it receives (`Host::MAX_RECEIVE_BYTES`).
      MAX_ANSWER_BYTES = 1_i64 << 30

      # Said when an answer runs past the length its host announced; `%s`
      # is the address asked.
      OVER_LENGTH = "%s sent more than it said it would. Nothing was kept."
      # Said when what stopped the read is `MAX_ANSWER_BYTES`: the host
      # announced no length, or more than an answer read into memory holds.
      OVER_CAP = "%s sent more than 1 GiB. Nothing was kept."

      # An answer's body, read no further than `limit` bytes. The count is
      # of the bytes this side reads, so of a gzip body's decoded bytes:
      # a small answer cannot decode into more than its host said it
      # held. The read that would pass the limit raises `Corrupt` before
      # it hands a byte over, so nothing past the limit is kept or shown.
      # `spoil`, when given, runs just before that raise: it deletes what
      # the caller had already put on disk.
      private class Bounded < IO
        def initialize(@source : IO, @limit : Int64, @said : String, @spoil : Proc(Nil)? = nil)
          @taken = 0_i64
        end

        def read(slice : Bytes) : Int32
          return 0 if slice.empty?
          room = @limit - @taken
          if room <= 0
            extra = uninitialized UInt8[1]
            return 0 if @source.read(extra.to_slice) == 0
            @spoil.try &.call
            raise Corrupt.new(@said)
          end
          got = @source.read(slice[0, Math.min(slice.size.to_i64, room).to_i32])
          @taken += got
          got
        end

        def write(slice : Bytes) : Nil
          raise IO::Error.new("an answer's body is read, never written")
        end
      end

      # `body` held to the length its host announced, or to
      # `MAX_ANSWER_BYTES` when it announced none. `from` is where a
      # resumed answer starts, so the body may hold what is left after it.
      # `in_memory` is for a body gathered whole before it is used: no
      # announcement lifts that one past `MAX_ANSWER_BYTES`.
      private def self.bounded(host : String, body : IO, announced : Int64?, from : Int64 = 0_i64, in_memory : Bool = false,
                               spoil : Proc(Nil)? = nil) : IO
        limit = announced ? announced - from : MAX_ANSWER_BYTES
        limit = Math.min(limit, MAX_ANSWER_BYTES) if in_memory
        said = announced && announced - from == limit ? OVER_LENGTH : OVER_CAP
        Bounded.new(body, Math.max(limit, 0_i64), said % host, spoil)
      end
    end
  end
end
