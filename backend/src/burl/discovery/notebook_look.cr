require "./advert"
require "./browser"
require "./lister"

module Burl
  module Discovery
    # The look for the computers that serve the notebook a link names (plan
    # 187, LINKHOME part 4; ADR-0034 §8). It asks on the network for eight
    # characters of the notebook's id and lists who answers.
    #
    # **It opens no connection to anything.** The recent hosts are read only
    # to say whether a computer has been met; none is probed. A row's address
    # is the one its answer came from, never one the answer states.
    class NotebookLook
      # How long answers are waited for.
      WITHIN = 2.seconds

      # A computer that answered. `met` is that a pull from here recorded its
      # key at the address this answer came from; neither its name nor a key
      # it states proves anything alone.
      record Computer, name : String, address : String, port : UInt16, path : String, met : Bool do
        def base_url : String
          "http://#{address}:#{port}#{path}"
        end
      end

      # `asked` is false when the question could not be put to the network.
      record Found, asked : Bool, computers : Array(Computer)

      # Two answers are enough to show that there is more than one; a flood
      # of them lists no more than this.
      MAX = 8

      def initialize(@hint : String, @browser : Browser = Browser.new(nil),
                     *, @recent : Array(Lister::Recent) = [] of Lister::Recent,
                     @own_fingerprint : String? = nil, @own_new_fingerprint : String? = nil)
      end

      # Asks once and waits `within`. Blocks its fiber for that long.
      def run(within : Time::Span = WITHIN) : Found
        computers = {} of String => Computer
        @browser.open unless @browser.open?
        return Found.new(false, [] of Computer) unless @browser.ask(@hint)
        deadline = Time.instant + within
        while (left = deadline - Time.instant) > Time::Span.zero
          next unless heard = @browser.receive(left)
          next unless computer = computer(heard)
          next if computers.size >= MAX
          computers[computer.base_url] ||= computer
        end
        # Met ones first, each kind in the order heard.
        met, unmet = computers.values.partition(&.met)
        Found.new(true, met + unmet)
      rescue Socket::Error
        Found.new(false, [] of Computer)
      ensure
        @browser.close
      end

      private def computer(heard : Browser::Heard) : Computer?
        advert = heard.advert
        return nil if advert.withdrawn? || own?(advert.fingerprint, advert.new_fingerprint)
        Computer.new(advert.display_name, heard.from.address, advert.port, advert.path || "",
          met?(advert.fingerprint, advert.new_fingerprint, heard.from.address))
      end

      private def own?(old : String?, new : String?) : Bool
        same?(old, @own_fingerprint) || same?(new, @own_new_fingerprint)
      end

      # A host recorded by a name is not met: the look resolves nothing.
      private def met?(old : String?, new : String?, from : String) : Bool
        @recent.any? do |recent|
          Lister::Recent.key(recent.host) == Lister::Recent.key(from) &&
            (same?(old, recent.fingerprint) || same?(new, recent.new_fingerprint))
        end
      end

      private def same?(stated : String?, held : String?) : Bool
        !stated.nil? && stated == held
      end
    end
  end
end
