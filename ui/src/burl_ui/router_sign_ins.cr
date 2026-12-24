require "json"
require "burl-backend/burl/router/control"
require "burl-backend/burl/router/wire"

module Burl
  module UI
    module RouterWindow
      # A browser's sign-ins on a router notebook's page (plan 2583, PF5; Paul, REVIEW 2558 item 3, "as drawn"; frames
      # f2-router-sign-in-request and f2-router-signed-in-list). A browser has no key, so it cannot pair: its code makes
      # a sign-in that waits for Allow here, with two words shown on both screens, and once allowed it is listed under
      # "Browsers signed in", where Sign out ends it at once. Plain Crystal over the control socket, as `PairsPage` is.

      # A browser named by where it came from: "192.168.1.61" for "192.168.1.61:51234", "fe80::1" for "[fe80::1]:51234".
      module BrowserAddress
        def self.of(address : String) : String
          if address.starts_with?('[') && (close = address.index(']'))
            address[1...close]
          elsif address.count(':') == 1
            address.partition(':')[0]
          else
            address
          end
        end
      end

      # A browser waiting for Allow: its words and the seconds before it is dropped.
      struct BrowserRequest
        getter id : String
        getter address : String
        getter words : String
        getter seconds_left : Int32

        def initialize(@id : String, address : String, @words : String, @seconds_left : Int32)
          @address = BrowserAddress.of(address)
        end
      end

      # A browser signed in: when it was allowed and when it last read (Unix seconds; nil before its first read).
      struct SignedInBrowser
        getter id : String
        getter address : String
        getter allowed_at : Int64
        getter seen_at : Int64?

        def initialize(@id : String, address : String, @allowed_at : Int64, @seen_at : Int64? = nil)
          @address = BrowserAddress.of(address)
        end

        # "allowed 12 min ago . seen 1 min ago", or only "allowed ..." before its first read.
        def detail(now : Time = Time.utc) : String
          parts = ["allowed #{SignedInBrowser.ago(now.to_unix - @allowed_at)}"]
          @seen_at.try { |seen| parts << "seen #{SignedInBrowser.ago(now.to_unix - seen)}" }
          parts.join(" . ")
        end

        def self.ago(seconds : Int64) : String
          return "just now" if seconds < 60
          return "#{seconds // 60} min ago" if seconds < 3600
          return "#{seconds // 3600} h ago" if seconds < 86400
          "#{seconds // 86400} d ago"
        end
      end

      # One notebook's browsers: the ones waiting for Allow and the ones signed in. Each press raises what the service
      # raises; `PairsPage` keeps the sentence.
      class BrowserSignIns
        getter requests = [] of BrowserRequest
        getter signed = [] of SignedInBrowser

        def initialize(@notebook : String)
        end

        def reload!(client : Burl::Router::Control::Client) : Nil
          waiting = Array(Burl::Router::SignInRequest).from_json(client.call("sign-in-requests").to_json)
          @requests = waiting.select { |request| request.notebook == @notebook }
            .map { |request| BrowserRequest.new(request.id, request.address, request.words, request.seconds_left) }
          rows = Array(Burl::Router::SignInRow).from_json(client.call("sign-ins", {"name" => @notebook}).to_json)
          @signed = rows.map { |row| SignedInBrowser.new(row.id, row.address, row.allowed_at, row.seen_at) }
        end

        def allow!(id : String, client : Burl::Router::Control::Client) : Nil
          client.call("allow-sign-in", {"id" => id})
          @requests = @requests.reject { |request| request.id == id }
        end

        def reject!(id : String, client : Burl::Router::Control::Client) : Nil
          client.call("reject-sign-in", {"id" => id})
          @requests = @requests.reject { |request| request.id == id }
        end

        def sign_out!(id : String, client : Burl::Router::Control::Client) : Nil
          client.call("sign-out", {"name" => @notebook, "id" => id})
          @signed = @signed.reject { |browser| browser.id == id }
        end

        # What a scenario states: {"browser_requests": [{id, address, words, seconds_left}], "browsers": [{id, address,
        # allowed_ago, seen_ago}]}, the two times in seconds before now, so a golden does not depend on the clock.
        def from_fixture!(spec : JSON::Any, now : Time = Time.utc) : Nil
          @requests = (spec["browser_requests"]?.try(&.as_a) || [] of JSON::Any).map do |each|
            BrowserRequest.new(each["id"].as_s, each["address"]?.try(&.as_s?) || "", each["words"].as_s,
              Burl::JsonWhole.of(each["seconds_left"]?) || 0)
          end
          @signed = (spec["browsers"]?.try(&.as_a) || [] of JSON::Any).map do |each|
            seen = each["seen_ago"]?.try(&.as_i64?)
            SignedInBrowser.new(each["id"].as_s, each["address"]?.try(&.as_s?) || "",
              now.to_unix - (each["allowed_ago"]?.try(&.as_i64?) || 0_i64), seen.try { |ago| now.to_unix - ago })
          end
        end
      end
    end
  end
end
