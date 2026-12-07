require "burl-backend/burl/attribution"
require "burl-backend/burl/identity_link"
require "./tree_tooltip"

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
      #
      # `import` is an import card's `{home host, copy short id}`, the parts
      # of its last line, so a card cut short can keep the id (`.rows`).
      record Card, tone : Tone, lines : Array(String), detail_tone : Tone? = nil,
        import : {String, String}? = nil

      # The rows a card draws, each `{text, bold}`: every line wrapped to
      # `max_w` as the tree tooltip wraps a title, at most `budget` rows,
      # the first line bold. `measure` is the drawn width of a text in the
      # bold face or not.
      #
      # An import card that cannot draw every row keeps its last line, and
      # in it the copy's short id (plan 411 backlog, burl-support on
      # 3f9660ee: at 700x190 the take-theirs card cut its last row to
      # "copy..."). burl-coordinator's ruling, 2026-11-29, applying the AC's
      # first option: the copy id is kept whole and the host gives way
      # first. So the last rows are reserved for that line, and the lines
      # above it share what is left. When the budget cannot hold the
      # import line and one row above it, the card is cut as before.
      def self.rows(card : Card, max_w : Int32, budget : Int32, &measure : String, Bool -> Int32) : Array({String, Bool})
        rows = wrap(card.lines, max_w, budget, measure)
        return rows unless import = card.import                                    # rule:cardkeepsid
        return rows if wrap(card.lines, max_w, Int32::MAX, measure).size <= budget # rule:cardkeepsidfits
        tail = import_rows(import[0], import[1], max_w, measure)
        return rows if tail.size >= budget
        head = wrap(card.lines[0...-1], max_w, budget - tail.size, measure)
        head + tail.map { |text| {text, false} }
      end

      private def self.wrap(lines : Array(String), max_w : Int32, budget : Int32,
                            measure : String, Bool -> Int32) : Array({String, Bool})
        rows = [] of {String, Bool}
        lines.each_with_index do |line, k|
          left = budget - rows.size
          break if left <= 0
          bold = k == 0
          TreeTooltip.wrap(line, max_w, left) { |s| measure.call(s, bold) }.each { |part| rows << {part, bold} }
        end
        rows
      end

      # "on <host> . copy <id>" in rows of `max_w`: one row, whole, when it
      # fits; else one row with the host cut short; else the host dropped
      # and "copy <id>" wrapped, the id a word of its own, so a card as
      # narrow as a 700-wide window's (about 70 px of text) still shows it
      # whole. Only an id wider than a row on its own is broken.
      private def self.import_rows(host : String, copy : String, max_w : Int32,
                                   measure : String, Bool -> Int32) : Array(String)
        tail = " . copy #{copy}"
        whole = "on #{host}#{tail}"
        return [whole] if measure.call(whole, false) <= max_w
        (host.size - 1).downto(1) do |n|
          cut = "on #{host[0, n]}#{TreeTooltip::ELLIPSIS}#{tail}"
          return [cut] if measure.call(cut, false) <= max_w
        end
        TreeTooltip.wrap("copy #{copy}", max_w, Int32::MAX) { |s| measure.call(s, false) }
      end

      NO_AUTHOR = "No author recorded"

      # A line with no author gets `NO_AUTHOR` alone. j4-no-author-card drew
      # a second line, "written before this notebook recorded authors", which
      # is false for a line a rename's link rebinding rewrote: that has no row
      # either, and nobody typed it (Paul, 2026-11-06: *"Drop the second
      # line"*).
      #
      # Every name is drawn through `display_name`, as machine names are
      # everywhere else (N1, REVIEW 2026 item 3): a drained copy's write
      # rows carry their `host` and `author` unverified, and a raw one could
      # draw a second line that reads as burl's own words. An import's copy
      # id is drained data as well (burl-coordinator, 2026-12-01).
      def self.card(author : Attribution::LineAuthor?) : Card
        return Card.new(Tone::Grey, [NO_AUTHOR]) unless author
        author = author.copy_with(name: Identity::Link.display_name(author.name),
          host: Identity::Link.display_name(author.host),
          root_name: author.root_name.try { |name| Identity::Link.display_name(name) },
          copy: author.copy.try { |copy| Identity::Link.display_name(copy) })
        case author.kind
        in .you?
          Card.new(author.signed ? Tone::Green : Tone::Ink, ["you . #{author.name}"])
        in .agent?
          alias_card(author)
        in .other_host?
          person_card(author)
        in .merged?
          Card.new(Tone::Grey, ["merged from #{author.name}",
                                "this import joined both sides' edits to this line",
                                import_line(author)], import: import_parts(author))
        in .theirs?
          Card.new(Tone::Grey, ["theirs, from #{author.name}",
                                "both sides changed this line; theirs was chosen",
                                import_line(author)], import: import_parts(author))
        end
      end

      # An agent's card (ID1-ALIAS, note 1106). GREEN, as j4 draws it, only for
      # an alias whose certificate verifies under a root that is yours, or one
      # you trust (REVIEW 2187: trust in a key reaches the aliases it
      # certified): the name and that root, what it is, and the root's
      # fingerprint, the detail in grey. Everything else keeps today's amber
      # "name ?": an unsigned name, a proven alias of a root nobody here
      # trusts, and a signature whose certificate does not verify, which also
      # says so in one sentence (the three ruled by burl-coordinator,
      # 2026-11-24).
      private def self.alias_card(author : Attribution::LineAuthor) : Card
        if author.signed && (author.mine || author.trust)
          root = author.root_name || author.host
          how = author.trust == "verified" ? "you verified #{root}" : "you trust #{root}"
          lines = ["#{author.name} . #{root}", "agent alias, certified by #{root}; #{how}"]
          author.root_fingerprint.try { |fingerprint| lines << short_fingerprint(fingerprint) }
          return Card.new(Tone::Green, lines, Tone::Grey)
        end
        lines = ["#{author.name} ?"]
        lines << "this alias's certificate does not verify" if author.broken_chain
        Card.new(Tone::Amber, lines)
      end

      # Another person's write. Green once this machine trusts the key that
      # signed it (REVIEW 2187, trust-t1 marks 4 and 5: "their writes show as
      # theirs"): the name you gave the key, how far you trust it, and its
      # fingerprint, the detail in grey as the alias card draws it. Amber with
      # a ? otherwise, signed or not: a key nobody here trusts proves nothing.
      private def self.person_card(author : Attribution::LineAuthor) : Card
        if author.signed && (level = author.trust)
          name = author.root_name.presence || author.name
          lines = [name, level == "trusted" ? "a person you trust" : "a person you verified"]
          author.root_fingerprint.try { |fingerprint| lines << short_fingerprint(fingerprint) }
          return Card.new(Tone::Green, lines, Tone::Grey)
        end
        Card.new(Tone::Amber, ["#{author.name} ?"])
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

      # The import line's parts when it names a copy, for `.rows`.
      private def self.import_parts(author : Attribution::LineAuthor) : {String, String}?
        author.copy.try { |copy| {author.host, copy} }
      end
    end
  end
end
