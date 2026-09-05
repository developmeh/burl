require "http/client"
require "json"
require "digest/sha256"
require "random/secure"
require "./host"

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

      # What a host names. Cheap: no snapshot is taken to answer it.
      def self.roots(base_url : String, code : String) : Roots
        response = get(base_url, "/roots", code)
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
      def self.fetch(base_url : String, code : String, destination : String) : String
        if File.exists?(destination)
          raise Refused.new("#{destination} already exists; fetch somewhere else")
        end

        temp = File.join(File.dirname(destination),
          ".#{File.basename(destination)}.fetch-#{Process.pid}-#{Random::Secure.hex(6)}")
        digest = Digest::SHA256.new
        written = 0_i64
        claimed_digest = nil.as(String?)
        claimed_length = nil.as(Int64?)

        begin
          uri = URI.parse(base_url)
          HTTP::Client.new(uri) do |http|
            http.get("/burl", headers: headers(code)) do |response|
              unless response.success?
                # A streamed response has no `body`, so the host's own
                # sentence has to be read off the socket here rather than
                # by `.refusal`.
                detail = begin
                  response.body_io.gets_to_end.strip
                rescue
                  ""
                end
                raise refused(response.status_code, response.status.description, detail)
              end
              claimed_digest = response.headers[Host::DIGEST_HEADER]?
              claimed_length = response.headers["Content-Length"]?.try(&.to_i64?)

              File.open(temp, "wb") do |file|
                buffer = Bytes.new(64 * 1024)
                while (read = response.body_io.read(buffer)) > 0
                  slice = buffer[0, read]
                  file.write(slice)
                  digest.update(slice)
                  written += read
                end
              end
            end
          end

          # Both checks, and both refusals name what disagreed. A length
          # that matches with a digest that does not is a different
          # problem from a transfer that stopped early, and a person
          # reading one of these sentences is deciding whether to retry or
          # to distrust the host.
          if (expected = claimed_length) && expected != written
            raise Corrupt.new(
              "expected #{expected} bytes and received #{written}; the transfer was cut short")
          end
          expected = claimed_digest
          unless expected
            raise Corrupt.new("the host sent no #{Host::DIGEST_HEADER}, so the bytes cannot be checked")
          end
          actual = digest.final.hexstring
          unless actual == expected
            raise Corrupt.new(
              "sha256 #{actual[0, 12]}... does not match the #{expected[0, 12]}... the host claimed")
          end

          File.rename(temp, destination)
          destination
        rescue ex
          File.delete(temp) if File.exists?(temp)
          raise ex
        end
      end

      private def self.get(base_url : String, path : String, code : String) : HTTP::Client::Response
        uri = URI.parse(base_url)
        response = HTTP::Client.new(uri) { |http| http.get(path, headers: headers(code)) }
        raise refusal(response) unless response.success?
        response
      end

      private def self.headers(code : String) : HTTP::Headers
        HTTP::Headers{Host::CODE_HEADER => code}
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
