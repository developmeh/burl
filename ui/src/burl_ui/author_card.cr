require "burl-backend/burl/attribution"

module Burl
  module UI
    # The card a changed line shows in the changes view, naming who wrote
    # it (plan 411, ID1-NAMES; 1104's "The hover card's reader and its
    # states"). Frames: j4-changes-view-authors (REVIEW 1097),
    # j4-no-author-card (1109), j4-merged-card (1116) and
    # j4-take-theirs-card (1161).
    #
    # No raylib here: `App` hands in what `Attribution.line_author`
    # answered, and this says what the card reads, so
    # `author_card_spec.cr` covers every state under plain `crystal spec`.
    module AuthorCard
      # A line's ink. `Amber` is a name nothing proves (1097's legend:
      # "amber with a ? for an unsigned name"); `Grey` is a card that names
      # no person, which the import's cards and the no-author card are.
      # `Green` is your own write on this machine whose signature verifies
      # (1105's AC: "you . lenovo" in green; 1097 item 4 approved green in
      # the card).
      enum Tone
        Ink
        Green
        Amber
        Grey
      end

      # The card's lines, the first one bold. The first line is in `tone`, and
      # so are the rest unless `detail_tone` says otherwise: j4's alias card
      # is a bold green name over grey detail lines.
      record Card, tone : Tone, lines : Array(String), detail_tone : Tone? = nil

      NO_AUTHOR = "No author recorded"

      # A line with no author gets `NO_AUTHOR` alone. j4-no-author-card drew
      # a second line, "written before this notebook recorded authors", which
      # is false for a line a rename's link rebinding rewrote: that has no row
      # either, and nobody typed it (Paul, 2026-11-06: *"Drop the second
      # line"*).
      def self.card(author : Attribution::LineAuthor?) : Card
        return Card.new(Tone::Grey, [NO_AUTHOR]) unless author
        case author.kind
        in .you?
          Card.new(author.signed ? Tone::Green : Tone::Ink, ["you . #{author.name}"])
        in .agent?
          alias_card(author)
        in .other_host?
          # Amber even when signed: another machine's key proves nothing
          # here until this machine trusts it, which is a later slice.
          Card.new(Tone::Amber, ["#{author.name} ?"])
        in .merged?
          Card.new(Tone::Grey, ["merged from #{author.name}",
                                "this import joined both sides' edits to this line",
                                import_line(author)])
        in .theirs?
          Card.new(Tone::Grey, ["theirs, from #{author.name}",
                                "both sides changed this line; theirs was chosen",
                                import_line(author)])
        end
      end

      # An agent's card (ID1-ALIAS, note 1106). GREEN, as j4 draws it, only for
      # an alias whose certificate verifies under a root that is yours: the
      # name and that root, what it is, and the root's fingerprint, the
      # detail in grey. Everything else keeps today's amber "name ?": an
      # unsigned name, a proven alias of a root that is not yours (trust
      # never reaches another person's root by default), and a signature
      # whose certificate does not verify, which also says so in one
      # sentence (the three ruled by burl-coordinator, 2026-11-24).
      private def self.alias_card(author : Attribution::LineAuthor) : Card
        if author.signed && author.mine
          root = author.root_name || author.host
          lines = ["#{author.name} . #{root}", "agent alias, certified by #{root}; you trust #{root}"]
          author.root_fingerprint.try { |fingerprint| lines << short_fingerprint(fingerprint) }
          return Card.new(Tone::Green, lines, Tone::Grey)
        end
        lines = ["#{author.name} ?"]
        lines << "this alias's certificate does not verify" if author.broken_chain
        Card.new(Tone::Amber, lines)
      end

      # `SHA256:Qm9u...7Hk`, as the frames draw it: enough to recognise, short
      # enough for a row. The Identity dialog's rows use this too.
      def self.short_fingerprint(fingerprint : String) : String
        return fingerprint if fingerprint.size <= 18
        "#{fingerprint[0, 11]}...#{fingerprint[-3..]}"
      end

      # "on <home host> . copy <short id>", the import cards' last line.
      private def self.import_line(author : Attribution::LineAuthor) : String
        author.copy ? "on #{author.host} . copy #{author.copy}" : "on #{author.host}"
      end
    end
  end
end
