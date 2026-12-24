require "http/client"
require "json"
require "../json_whole"
require "../sync_up"

module Burl
  module Serve
    # The up direction by diff (plan 247, slice B; design note 1930, "Up by
    # diff"): a phone's upload and the desk's send as the objects home
    # lacks. Beside `client.cr`, which is over the shape limit.
    module Client
      # Sends home what `db` holds that the roots `held` do not reach
      # (`POST /sync/up`), and answers what home's drain did, as `.send`
      # does. When home names attachment bytes it lacks, each is sent to
      # `/sync/up/file` and the upload is asked once more. Nil when home
      # has no such route (404, an older home) or refused the drain from
      # objects (409): the caller uploads its whole file to `/receive`, as
      # before, which answers it as a file is answered. Any other refusal
      # raises, as `.send`'s does.
      def self.send_up(base_url : String, code : Credential, db : Database, held : Array(String),
                       whole_identity : Bool = false, progress : Proc(Int64, Int64, Nil)? = nil,
                       proved : Identity? = nil) : Sent?
        up = SyncExchange.up(db, held, whole_identity)
        body = up.to_json
        2.times do |attempt|
          answer = post_up(base_url, code, body, progress, proved)
          case answer
          in Nil then return nil
          in Sent
            # A phone's copy is a fork home pins, and is replaced after this.
            home = signing_key(base_url)
            Meetings.sent!(db, home, up.root) if home && !whole_identity # rule:sent
            return answer
          in Array(String)
            return nil unless attempt.zero? # rule:uponce
            answer.each do |digest|
              bytes = SyncExchange.bytes_of(db, digest) || raise Error.new("home asked for #{digest[0, 12]}..., which this notebook does not hold")
              begin
                send_up_file(base_url, code, digest, bytes, proved)
              rescue Refused # rule:upfilerefused
                # Home would not take them (its spool full, say): the whole
                # file is the answer, as for any refused drain.
                return nil
              end
            end
          end
        end
        nil
      end

      # The key the computer at `base_url` signs with, from the pairing with it
      # or nil: its records are kept under it (`Meetings`).
      private def self.signing_key(base_url : String) : String?
        KnownHosts.host_of(base_url).try { |host| KnownHostKeys.entry_for(host).try(&.root) }
      end

      # One `POST /sync/up`: the drain's answer, the digests home lacks, or
      # nil for a 404, a refused drain, or a connection that failed after it
      # was made. That last is the whole upload's to answer: a host that
      # refuses on the declared length closes while the body is still being
      # written, and `.send` reads such an answer where this client cannot
      # (serve_send_spec's 413). Sent again whole after a drain that did
      # land, the file drains to nothing to do.
      private def self.post_up(base_url : String, code : Credential, body : String,
                               progress : Proc(Int64, Int64, Nil)?, proved : Identity? = nil) : Sent | Array(String) | Nil
        target = at(base_url, Host::SYNC_UP_ROUTE)
        size = body.bytesize.to_i64
        sha = code.is_a?(Signed) ? SignedRequest.body_sha256(body) : SignedRequest::EMPTY_BODY
        request_headers, expected = headers(base_url, code, "POST", target, expected_at(base_url, code, proved),
          body_sha256: sha, content_length: size)
        ask_keepalive(request_headers)
        nonce = ask_proof(request_headers, proved)
        request_headers["Content-Type"] = "application/json"
        request_headers["Content-Length"] = size.to_s
        silent_is_unreachable(base_url) do
          connected(base_url, expected) do |http|
            sent = progress ? CountingReader.new(IO::Memory.new(body), size, progress) : body
            http.post(target, headers: request_headers, body: sent) do |response|
              status, reason = settled(response.status_code, response.status.description, response.headers)
              text = read_whole(response)
              next nil if status == 404 # rule:upfallback
              # Over home's cap for a diff: the whole file has its own
              # cap, and `.send` reads that answer.
              next nil if status == 413 # rule:upbig
              if status == 409
                lacking = begin
                  JSON.parse(text)["lacking"]?.try(&.as_a.map(&.as_s))
                rescue JSON::ParseException
                  nil
                end
                next lacking # nil, a refused drain: the whole file instead
              end
              raise refused(status, reason, text.strip, response.headers) unless (200..299).includes?(status)
              check_reply!(base_url, proved, nonce, "POST", target, status, response.headers, text)
              parsed = JSON.parse(text)
              Sent.new(
                bytes: size,
                nothing_to_do: parsed["nothing_to_do"].as_bool,
                detail: parsed["detail"]?.try(&.as_s?),
                import_id: parsed["import_id"]?.try(&.as_s?),
                conflict_count: JsonWhole.of(parsed["conflict_count"]?) || 0,
                reorders_declined: JsonWhole.of(parsed["reorders_declined"]?) || 0,
                changes: JsonWhole.of(parsed["changes"]?),
                merged_root: parsed["merged_root"]?.try(&.as_s?))
            end
          end
        end
      rescue Socket::ConnectError | Socket::Addrinfo::Error
        raise Unreachable.new(unreachable_sentence(base_url))
      rescue IO::Error # rule:upioerror
        nil
      end

      # One attachment's bytes, for the upload that named them.
      private def self.send_up_file(base_url : String, code : Credential, digest : String, bytes : Bytes,
                                    proved : Identity? = nil) : Nil
        target = "#{at(base_url, Host::SYNC_UP_FILE_ROUTE)}?digest=#{digest}"
        size = bytes.size.to_i64
        sha = code.is_a?(Signed) ? OpenSSL::Digest.new("SHA256").update(bytes).final.hexstring : SignedRequest::EMPTY_BODY
        request_headers, expected = headers(base_url, code, "POST", target, expected_at(base_url, code, proved),
          body_sha256: sha, content_length: size)
        request_headers["Content-Type"] = "application/octet-stream"
        request_headers["Content-Length"] = size.to_s
        nonce = ask_proof(request_headers, proved)
        silent_is_unreachable(base_url) do
          connected(base_url, expected) do |http|
            response = post_capped(http, target, request_headers, bytes)
            unless (200..299).includes?(response.status_code)
              raise refused(response.status_code, response.status.description, response.body.strip, response.headers)
            end
            check_reply!(base_url, proved, nonce, "POST", target, response.status_code, response.headers)
          end
        end
      rescue Socket::ConnectError | Socket::Addrinfo::Error
        raise Unreachable.new(unreachable_sentence(base_url))
      end
    end
  end
end
