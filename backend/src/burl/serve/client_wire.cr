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
    end
  end
end
