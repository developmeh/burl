module Burl
  module UI
    # The words of the notice that a code was used (Paul, REVIEW 3026 item 4,
    # drawings 7 to 9), for the Serve panel, the footer and the router's page.
    # A use is named by what it did, as `Serve::CodeUses::Kind` is written over
    # the router's socket.
    module CodeUseWords
      HERE    = "A code was used here"
      ADDRESS = "An address does not prove which computer it was."
      STAYS   = "What it fetched stays with it."
      # The two buttons.
      END_ACCESS = "End access"
      WAS_ME     = "It was me"
      # In place of both, when nothing is left to end.
      OK = "OK"
      # And in place of what End access would end.
      OVER    = "Not you? The code has stopped and no browser is signed in."
      SENDING = "Not you? This stops what is still being sent."
      # After End access.
      ENDED = "Access ended. What was fetched stays with whoever fetched it."

      DID = {
        "fetched"          => "fetched this whole notebook",
        "sent"             => "sent changes into this notebook",
        "signed_in"        => "signed in with a browser",
        "fetched_part"     => "fetched part of this notebook",
        "asked_to_link"    => "asked to link",
        "asked_to_sign_in" => "asked to sign in with a browser",
        "connected"        => "connected with the code",
      }

      # One line's use, as both windows hold it.
      record Use, id : Int64, kind : String, address : String, count : Int32, at : Time

      # What End access would end, as `Serve::CodeUses::Access` says it. The
      # links and what is being sent are nil from a router's service that does
      # not say.
      record Access, showing : Bool = false, browsers : Int32 = 0, links : Int32? = 0, sending : Int32? = 0,
        requests : Int32 = 0 do
        # Nothing, for certain: then there is no End access.
        def none? : Bool
          !showing && browsers == 0 && links == 0 && sending == 0 && requests == 0
        end
      end

      # A use of a kind this burl does not know, from another burl's router,
      # let somebody in at the least.
      def self.did(kind : String) : String
        DID[kind]? || DID["connected"]
      end

      # "14:32", and with its day when that is not today.
      def self.clock(at : Time, now : Time) : String
        local = at.in(now.location)
        local.to_s(local.date == now.date ? "%H:%M" : "%b %-d %H:%M")
      end

      # "14:32  192.168.1.77 fetched this whole notebook (3 times)"
      def self.line(use : Use, now : Time) : String
        "#{clock(use.at, now)}  #{use.address} #{did(use.kind)}#{times(use.count)}"
      end

      # The same on the router's page, which is about a notebook it names.
      def self.router_line(use : Use, now : Time) : String
        "#{clock(use.at, now)}  #{use.address} #{did(use.kind).sub("this", "the")}#{times(use.count)}"
      end

      # "192.168.1.77 fetched this whole notebook at 14:32", for the footer.
      def self.footer(use : Use, now : Time) : String
        "#{use.address} #{did(use.kind)} at #{clock(use.at, now)}"
      end

      def self.times(count : Int32) : String
        count > 1 ? " (#{count} times)" : ""
      end

      # "9 more, 4 of them fetched or sent something"; nil for none.
      def self.more(more : Int32, moved : Int32) : String?
        return nil unless more > 0
        moved > 0 ? "#{more} more, #{moved} of them fetched or sent something" : "#{more} more"
      end

      def self.router_heading(notebook : String) : String
        "A code was used for #{notebook}"
      end

      # What End access would end now, or that nothing is left to end; nil when
      # that is not known. `that` is for the one sign-in there is, when one line
      # above names it.
      def self.ends(access : Access, notebook : String? = nil, that : Bool = false) : String?
        return OVER if access.none?
        browsers = access.browsers
        sign_ins = "every browser sign-in #{notebook ? "for #{notebook}" : "to this notebook"}" if browsers > 0
        sign_ins = "that sign-in" if that && browsers == 1
        requests = access.requests > 1 ? "every request to pair" : "the request to pair" if access.requests > 0
        parts = [access.showing ? "the code" : nil, sign_ins, requests].compact
        return "Not you? This ends #{listed(parts)}." unless parts.empty?
        (access.sending || 0) > 0 ? SENDING : nil
      end

      # "a", "a and b", "a, b and c".
      private def self.listed(parts : Array(String)) : String
        return parts.first if parts.size == 1
        "#{parts[...-1].join(", ")} and #{parts.last}"
      end

      # The best `room` of `uses` to draw, oldest first, and how many more that
      # leaves out: what fetched or sent something first, then sign-ins, then
      # the rest, the latest of each.
      def self.fold(uses : Array(Use), room : Int32) : {Array(Use), Int32, Int32}
        ranked = uses.sort_by { |use| {rank(use.kind), -use.at.to_unix, -use.id} }
        out = ranked.skip(room)
        {ranked.first(room).sort_by { |use| {use.at, use.id} }, out.size, out.count { |use| rank(use.kind) == 0 }}
      end

      # Whether the lines drawn name one sign-in, and no other was left out.
      def self.one_sign_in?(uses : Array(Use), more : Int32) : Bool
        more == 0 && uses.select { |use| use.kind == "signed_in" }.sum(&.count) == 1
      end

      private def self.rank(kind : String) : Int32
        case kind
        when "fetched", "sent", "fetched_part" then 0
        when "signed_in"                       then 1
        when "connected"                       then 3
        else                                        2
        end
      end
    end
  end
end
