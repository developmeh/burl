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
      enum Tone
        Ink
        Amber
        Grey
      end

      # The card's lines, the first one bold, all in one tone.
      record Card, tone : Tone, lines : Array(String)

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
          Card.new(Tone::Ink, ["you . #{author.name}"])
        in .other_host?, .agent?
          # Every write is unsigned until ID1-ROOT signs them, and the
          # green a signed one gets waits for that slice and its frame.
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

      # "on <home host> . copy <short id>", the import cards' last line.
      private def self.import_line(author : Attribution::LineAuthor) : String
        author.copy ? "on #{author.host} . copy #{author.copy}" : "on #{author.host}"
      end
    end
  end
end
