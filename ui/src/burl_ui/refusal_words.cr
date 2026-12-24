require "burl-backend/burl"

module Burl
  module UI
    # What Pair and Pull in the Serve panel say when a host answers no
    # (plan 2542, WORDS): the host's own sentence alone, with no "the host
    # answered N:" before it. A 401 that names no kind is a wrong code, said
    # in plain words; an answer with no sentence says only that the host gave
    # no reason. The status number is for the log line (`App#refusal_line`).
    #
    # The sentence is written by a host this machine may not have paired
    # with, so it is drawn with no line break, control character or
    # direction mark, and cut at `MAX_CHARS`.
    module RefusalWords
      PAIRING   = "Pairing stopped."
      PULL      = "Pull stopped."
      MAX_CHARS = 200

      def self.host_port(url : String) : String
        url.strip.sub(%r{^https?://}, "").sub(%r{/.*}, "")
      end

      # The line for `ex`, from the host at `url`. `stopped` is `PAIRING` or
      # `PULL`.
      def self.text(ex : Burl::Serve::Client::Refused, url : String, stopped : String) : String
        if ex.status == 401 && !ex.not_showing? && ex.refusal.nil?
          return "That code is not the one #{host_port(url)} shows. Type the code it shows now."
        end
        said = ex.said_nothing? ? "" : sentence(ex.detail || ex.message || "", capital: !ex.not_showing?)
        said.empty? ? "#{stopped} #{host_port(url)} gave no reason." : said
      end

      # `said` as one line: control and format characters gone, runs of
      # space made one, cut at a word past `MAX_CHARS`, and a period at its
      # end; its first letter a capital unless `capital` is false, as for a
      # sentence that starts with a notebook's name. Empty when nothing
      # drawable is left.
      def self.sentence(said : String, capital : Bool = true) : String
        line = said.gsub(/[\p{Cc}\p{Cf}]+/) { |run| run.matches?(/[\t\n\r]/) ? " " : "" }
        line = line.gsub(/\s+/, " ").strip
        return "" if line.empty?
        if line.size > MAX_CHARS
          cut = line[0, MAX_CHARS]
          cut = cut[0, cut.rindex(' ') || MAX_CHARS]
          line = "#{cut.rstrip(" .,;:")}..."
        end
        line = line[0].upcase + line[1..] if capital
        line.ends_with?('.') || line.ends_with?('!') || line.ends_with?('?') ? line : "#{line}."
      end
    end

    class App
      # Where `#refusal_line` writes the status a host answered with.
      @refusal_log : IO = STDERR

      # `RefusalWords.text` for the panel, and the host's whole answer, with
      # its status, in one log line.
      private def refusal_line(url : String, ex : Burl::Serve::Client::Refused, stopped : String) : String
        gesture = stopped == RefusalWords::PULL ? "pull" : "pair"
        said = ex.said_nothing? ? "no sentence" : RefusalWords.sentence(ex.detail || "")
        @refusal_log.puts "burl: #{gesture}: #{RefusalWords.host_port(url)} answered #{ex.status}: #{said}"
        RefusalWords.text(ex, url, stopped)
      end

      # Pair's line for what stopped it at `url`: a refusal through
      # `#refusal_line`, the client's own sentence, or the class.
      private def pair_failure_text(url : String, ex : Exception) : String
        case ex
        when Burl::Serve::Client::Refused                                  then refusal_line(url, ex, RefusalWords::PAIRING)
        when Burl::Serve::Client::Error, Burl::Serve::KnownHosts::Mismatch then ex.message || ex.class.name
        else                                                                    "#{ex.class}: #{ex.message}"
        end
      end

      # `pair-pin-refused:not-showing` and `pair-pin-refused:none`: home's
      # refusal at a fixed address, through the words a real one gets. The
      # not-showing sentence is `Host#not_showing_sentence`'s for a router
      # notebook named nixos, copied because a script step cannot carry one.
      private def pair_pinned_refusal(said_nothing : Bool) : String
        url = "http://192.168.1.50:8765"
        @pull_url_field.set(url)
        refused = if said_nothing
                    Burl::Serve::Client::Refused.new("the host answered 502: Bad Gateway", 502, "Bad Gateway",
                      said_nothing: true)
                  else
                    said = "nixos is not showing a code. Press Show a code on the router, then type the code it shows."
                    Burl::Serve::Client::Refused.new("the host answered 401: #{said}", 401, said, not_showing: true)
                  end
        RefusalWords.text(refused, url, RefusalWords::PAIRING)
      end
    end
  end
end
