require "http/client"
require "json"
require "digest/sha256"
require "random/secure"
require "uri"

module Burl
  module Serve
    # What a phone asks of home (plan 1507, SLICE DROID-PULL): a fork of
    # one note, and the titles its picker offers. Kept beside `client.cr`
    # so that file stays under the 500-line shape limit, as
    # `client_send.cr` is.
    module Client
      # What `.fork` brought back: the fork's copy id, which the next pull
      # retires, and what the host did with the one this pull retired.
      record Forked, copy_id : String, bytes : Int64, retired : String?

      # Ask the host for a fork of the note `stable_id` and its subtree
      # (POST /fork, plan 1507, DROID-PULL), retiring `retire`, the fork
      # this device last held, and write it to `destination`. The body is
      # checked against the host's digest before it is kept: a fork that
      # does not match is deleted and refused. Unreachable is raised in
      # `.send`'s words, so the phone says "home did not answer" one way.
      def self.fork(base_url : String, code : Credential, stable_id : String,
                    destination : String, retire : String? = nil) : Forked
        query = URI::Params.build do |params|
          params.add "note", stable_id
          retire.try { |copy_id| params.add "retire", copy_id }
        end
        uri = URI.parse(base_url)
        temp = "#{destination}.part"
        File.delete?(temp)
        response = begin
          HTTP::Client.new(uri) do |http|
            http.connect_timeout = CONNECT_TIMEOUT
            http.post("#{Host::FORK_ROUTE}?#{query}", headers: headers(code)) do |answer|
              # Streamed, so the host's sentence is on body_io, not body.
              unless answer.success?
                raise refused(answer.status_code, answer.status.description, answer.body_io.gets_to_end.strip)
              end
              File.open(temp, "wb") { |file| IO.copy(answer.body_io, file) }
              answer
            end
          end
        rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
          File.delete?(temp)
          raise Unreachable.new(unreachable_sentence(base_url))
        end
        digest = Digest::SHA256.new.file(temp).final.hexstring
        unless digest == response.headers[Host::DIGEST_HEADER]?
          File.delete?(temp)
          raise Corrupt.new("the fork from #{base_url} did not match its digest; nothing was kept")
        end
        copy_id = response.headers[Host::COPY_HEADER]? || raise Error.new("#{base_url} sent a fork with no copy id")
        File.rename(temp, destination)
        Forked.new(copy_id, File.size(destination), response.headers[Host::RETIRED_HEADER]?)
      end

      # One row of `/titles`: a note the phone's picker can offer, and how
      # many notes a fork of it carries (plan 1507, DROID-PULL).
      record Title, id : String, parent : String?, title : String, count : Int32

      # Every note's title, parent first, proved to come from `identity`.
      def self.titles(base_url : String, code : Credential, identity : Identity) : Array(Title)
        nonce = Random::Secure.hex(16)
        response = get(base_url, Host::TITLES_ROUTE, code, nonce)
        verify_proof!(base_url, response.headers, identity.key, nonce)
        JSON.parse(response.body)["notes"].as_a.map do |row|
          Title.new(id: row["id"].as_s, parent: row["parent"].as_s?,
            title: row["title"].as_s, count: row["count"].as_i)
        end
      end
    end
  end
end
