module PlantUML::Render
  # A note's creole (formal-spec 11 S12; plan 318, RND-2 CR-4), apart from
  # `note.cr` to keep it under burl-shape's 500 lines.
  class NoteTile
    # The note's lines as creole pieces (formal-spec 11 S7; plan 318,
    # RND-2 CR-4), when a line has markup or is a heading; nil when every
    # line is plain, drawn as written (`drawn`). Each line is read as a
    # label's, with headings, its size the note's: left-aligned at the
    # text's left, each as tall as its pieces (11 S5). With a tab, under
    # `wrapWidth` and under `defaultTextAlignment center` creole is
    # unmeasured, and refused by name.
    def creole_lines(ctx : Context) : Array(Heads::Line)?
      ls = lines
      return nil unless ls.any? { |l| NoteTile.creole_line?(l) }
      ln = @note.line_number
      creole_refusals(ctx)
      size = ctx.font_size(nil, NOTE_SIZE)
      ls.map { |l| Heads::Line.name(Creole.pieces(l == BLANK ? "" : l, size, "note", ln, headings: true, icons: true, underline: true, tilde: true, plain_chars: true), ctx.measure) }
    end

    # Creole, a rule's among it (`ruled`), is unmeasured beside a tab,
    # under `wrapWidth` and under `defaultTextAlignment center`.
    private def creole_refusals(ctx : Context) : Nil
      ln = @note.line_number
      raise Refused.new("creole with a tab in a note", ln) if lines.any?(&.includes?('\t'))
      raise Refused.new("creole in a wrapped note", ln) if ctx.skinparam("wrapwidth")
      raise Refused.new("creole in a centred note", ln) if TextAlignment.default(ctx)
    end

    # A note's text as lines: a block's at its line breaks alone, where its
    # `\n` is text (and refused as an escape), a one-line note's at `\n`
    # too (`Note#block?`).
    def self.split(note : Note) : Array(String)
      note.block? ? note.text.split('\n') : note.text.split(/\\n|\n/)
    end

    def self.creole_line?(l : String) : Bool
      Creole.markup?(l) || heading?(l)
    end

    # `= h` at a line's start is a heading in a note, as in a name. A line
    # of `=`s alone is not: `==`, `===` and `====` draw nothing there and
    # leave a gap (1.2026.8, 2026-10-16), and are refused as a separator.
    def self.heading?(l : String) : Bool
      Creole::HEADING.matches?(l) && !l.matches?(/\A=+\z/)
    end

    # What a note's creole does not draw, by name (`check`).
    def self.check_creole(note : Note) : Nil
      ln = note.line_number
      # Each line is read as creole (`creole_lines`), and what that does not
      # draw is refused by name. A heading is drawn; struck text, a note's
      # separators (`--`, `..`, a line of `=`s, which `heading?` is not),
      # and a heading after a blank, which the oracle reads by its own rule
      # (` = h` is a heading, ` ==` text), are refused. A rule with a title
      # is drawn (`ruled`).
      NoteTile.split(note).each do |l|
        if title = rule_title(note.shape, l)
          rule_pieces(title, NOTE_SIZE, ln)
          next
        end
        heading = heading?(l)
        # `====x y====` and `=== h====` are a rule with a title in a note
        # (a heading in a display; 1.2026.8, 2026-10-16).
        if l.matches?(DiagramChecks::STRIKE) || l.matches?(/\A==+[^=]*==+\z/) || (!heading && DiagramChecks.creole_marks?(l, DiagramChecks::LineMarks::Note))
          raise Refused.new("creole strike-through, a heading or a separator in a note", ln)
        end
        if l.includes?('\t')
          raise Refused.new("creole or an escape in a note", ln) if DiagramChecks.creole?(l)
        else
          Creole.pieces(l, NOTE_SIZE, "note", ln, headings: true, icons: true, underline: true, tilde: true, plain_chars: true)
        end
      end
    end
  end
end
