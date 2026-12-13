require "json"
require "./control"
require "./service"

module Burl
  module Router
    # A browser's sign-ins on a router from a terminal (plan 2583, PF5; Paul, REVIEW 2558 item 3, "as drawn"; frame
    # f2-terminal-links-and-sign-out): `router pairs` lists a browser waiting for Allow beside the phones, `accept` and
    # `refuse` answer either kind (`PairingCLI` finds which through `.pick`), `router links NAME` lists a notebook's
    # keys and the browsers signed in to it, and `router sign-out NAME ID` ends one browser's sign-in at once. All of
    # it through the running service, which holds the sign-ins: a restart ends every one.
    module SignInCLI
      # Either kind of waiting request, as `accept` and `refuse` find one.
      alias Waiting = Pending | SignInRequest

      # The one waiting request whose id starts with `text`: a phone's or a browser's.
      def self.pick(text : String, pairs : Array(Pending), browsers : Array(SignInRequest)) : Waiting
        phones = pairs.select(&.id.starts_with?(text))
        signs = browsers.select(&.id.starts_with?(text))
        if phones.empty? && signs.empty?
          raise Refused.new("no pair request or browser's sign-in starting #{text.inspect} is waiting: it expired, or was answered")
        end
        if !phones.empty? && !signs.empty?
          raise Refused.new("#{text.inspect} starts a pair request from #{phones.first.asker_name} and a browser's " \
                            "sign-in from #{address_of(signs.first.address)}; type more of it")
        end
        raise Refused.new("#{text.inspect} starts more than one waiting request; type more of it") if phones.size + signs.size > 1
        phones.first? || signs.first
      end

      # The browsers waiting for Allow, in every notebook.
      def self.waiting : Array(SignInRequest)
        Array(SignInRequest).from_json(Control::Client.new.call("sign-in-requests").to_json)
      end

      # `pairs`' line for a browser: the notebook, the id, its two words, "browser" for a name, where from, time left.
      def self.line(request : SignInRequest) : String
        "#{request.notebook}  #{request.id}  #{request.words}  browser  #{address_of(request.address)}  #{request.seconds_left}s left"
      end

      def self.allow(request : SignInRequest, stdout : IO) : Int32
        answer = Control::Client.new.call("allow-sign-in", {"id" => request.id})
        stdout.puts "allowed the browser at #{address_of(request.address)} into #{answer["notebook"].as_s}"
        0
      end

      def self.reject(request : SignInRequest, stdout : IO) : Int32
        answer = Control::Client.new.call("reject-sign-in", {"id" => request.id})
        stdout.puts "Sign-in rejected: the browser at #{address_of(request.address)} for #{answer["notebook"].as_s}"
        0
      end

      # `links NAME`: the keys linked in the notebook, then the browsers signed in to it.
      def self.links(args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 1
        name = args[0]
        keys, browsers = running("the keys and sign-ins are read from it") do
          {Array(LinkRow).from_json(Control::Client.new.call("links", {"name" => name}).to_json), signed_in(name)}
        end
        now = Time.utc.to_unix
        stdout.puts "keys"
        stdout.puts "  none" if keys.empty?
        width = keys.max_of?(&.name.size) || 0
        keys.each do |key|
          seen = key.last_synced.try { |at| "   seen #{Time.unix(at).to_local.to_s("%H:%M")}" } || ""
          stdout.puts "  #{key.name.ljust(width)}  #{key.fingerprint[0, 11]}...  #{key.stopped ? "stopped" : "linked"}#{seen}"
        end
        stdout.puts "browsers signed in"
        stdout.puts "  none" if browsers.empty?
        browsers.each do |browser|
          seen = browser.seen_at.try { |at| "  seen #{ago(now - at)}" } || ""
          stdout.puts "  #{browser.id}  #{address_of(browser.address)}  allowed #{ago(now - browser.allowed_at)}#{seen}"
        end
        0
      end

      # `sign-out NAME ID`: ends the sign-in of the browser whose id starts with ID, at once.
      def self.sign_out(args : Array(String), stdout : IO, stderr : IO, usage : Proc(Int32)) : Int32
        return usage.call unless args.size == 2
        name, text = args
        browsers = running("the sign-ins are held in it") { signed_in(name) }.select(&.id.starts_with?(text))
        raise Refused.new("no browser signed in to #{name} has a sign-in starting #{text.inspect}") if browsers.empty?
        raise Refused.new("#{text.inspect} starts more than one browser's sign-in to #{name}; type more of it") if browsers.size > 1
        browser = browsers.first
        Control::Client.new.call("sign-out", {"name" => name, "id" => browser.id})
        stdout.puts "signed out the browser at #{address_of(browser.address)} from #{name}"
        0
      end

      # "192.168.1.61" for "192.168.1.61:51234", "fe80::1" for "[fe80::1]:51234".
      def self.address_of(address : String) : String
        if address.starts_with?('[') && (close = address.index(']'))
          address[1...close]
        elsif address.count(':') == 1
          address.partition(':')[0]
        else
          address
        end
      end

      # "just now", "12 min ago", "3 h ago", "2 d ago", as the router window says it.
      def self.ago(seconds : Int) : String
        return "just now" if seconds < 60
        return "#{seconds // 60} min ago" if seconds < 3600
        return "#{seconds // 3600} h ago" if seconds < 86400
        "#{seconds // 86400} d ago"
      end

      private def self.signed_in(name : String) : Array(SignInRow)
        Array(SignInRow).from_json(Control::Client.new.call("sign-ins", {"name" => name}).to_json)
      end

      private def self.running(why : String, &)
        yield
      rescue Control::Down
        raise Refused.new("the router service is not running, and #{why}: start it first")
      end
    end
  end
end
