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
                         progress : Proc(Int64, Int64?, Nil)? = nil) : TreeAnswer?
        uri = URI.parse(base_url)
        target = at(base_url, Host::SYNC_TREE_ROUTE)
        body = {want: want, held: held}.to_json
        sha = code.is_a?(Signed) ? SignedRequest.body_sha256(body) : SignedRequest::EMPTY_BODY
        signed = headers(base_url, code, "POST", target, body_sha256: sha, content_length: body.bytesize.to_i64)
        request_headers = ask_keepalive(ask_gzip(signed, true))
        request_headers["Content-Type"] = "application/json"
        answer = silent_is_unreachable(base_url) do
          HTTP::Client.new(uri) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            bound(http)
            http.post(target, headers: request_headers, body: body) do |response|
              status, reason = settled(response.status_code, response.status.description, response.headers)
              next nil if status == 404 # rule:treefallback
              unless (200..299).includes?(status)
                raise refused(status, reason, read_capped(response.body_io).strip, response.headers)
              end
              {read_tree(response.body_io, raw_length(response.headers), progress), response.headers[Host::DIGEST_HEADER]?}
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
