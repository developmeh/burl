require "http/client"
require "json"
require "../json_whole"
require "uri"

module Burl
  module Serve
    # What a phone asks of home's code (PHONECODE). The digits are taken
    # only from a reply home's own key signed for this request.
    module Client
      # Home's answer: the digits and the seconds until they change and until
      # the code stops showing, all nil when none shows; what the code does;
      # and why none shows ("hidden", "expired", "limit").
      record CodeShown, code : String?, changes_in : Int32?, shows_for : Int32?,
        browser_waits : Bool, pairing : Bool, ended : String?

      # Asks home to show its code, or to give the one that shows.
      def self.show_code(base_url : String, code : Signed, proved : Identity) : CodeShown
        asked_code("POST", base_url, code, proved)
      end

      # Reads the code that shows, and starts none.
      def self.read_code(base_url : String, code : Signed, proved : Identity) : CodeShown
        asked_code("GET", base_url, code, proved)
      end

      private def self.asked_code(method : String, base_url : String, code : Signed, proved : Identity) : CodeShown
        unless proved.public_key && proved.statement
          raise Unverified.new("#{home_name(base_url, proved)} has not signed its key yet, so it is asked for no code")
        end
        target = at(base_url, Host::CODE_ROUTE)
        request_headers, expected = headers(base_url, code, method, target, expected_at(base_url, code, proved))
        nonce = ask_proof(request_headers, proved)
        response = silent_is_unreachable(base_url) do
          connected(base_url, expected) do |http|
            method == "POST" ? http.post(target, headers: request_headers) : get_capped(http, target, request_headers)
          end
        end
        raise refusal(response) unless response.success?
        check_reply!(base_url, proved, nonce, method, target, response.status_code, response.headers, response.body)
        parsed_code(response.body)
      end

      private def self.parsed_code(body : String) : CodeShown
        answer = JSON.parse(body)
        CodeShown.new(answer["code"].as_s?, JsonWhole.of(answer["changes_in"]), JsonWhole.of(answer["shows_for"]),
          answer["browser_waits"].as_bool, answer["pairing"].as_bool, answer["ended"].as_s?)
      end
    end
  end
end
