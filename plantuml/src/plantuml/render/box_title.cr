module PlantUML::Render
  # A box's title as 1.2026.8 draws it (formal-spec 11 S7, S11; plan 318,
  # RND-2 CR-4): its lines (`\n`, or a line break), each read as a label's
  # line is, bold throughout, with headings. The title is one block as
  # wide as its widest line and as tall as its lines (11 S5), centred in
  # the box with its lines left-aligned in it (`box "a\n lead"` over a
  # wider box draws `a` and `lead` from one left, `lead` 3.38 further in,
  # 2026-10-16).
  #
  # Whitespace is a label's (11 S4, `Creole.trimmed`): a run's ASCII
  # blanks count in the title's width, and the drawn text drops them at
  # either end, its x moved past the leading ones (`" lead"` draws `lead`
  # at 31.38 in a 54.979 box, where `"lead"` is 51.599); a run of blanks
  # alone is drawn as that many U+00A0, an NBSP or an em space in the
  # source is kept, and `" * a"` and `" = h"` are text, being no bullet
  # and no heading with the blank before them (burl-p8's probes, plantuml.burl
  # note 36, and burl-44's, on 1.2026.8, 2026-10-16).
  module BoxTitle
    # The title's lines as pieces, at the title's `size`. Raises `Refused`
    # for what is not drawn, named for a box title at source line `at`.
    def self.lines(label : String, size : Float64, at : Int32) : Array(Array(Creole::Piece))
      # `a\\n b` is one line in 1.2026.8, drawn `a\\n b`; split at its `\n`
      # it would be two.
      raise Refused.new("creole or an escape in a box title", at) if label.includes?("\\\\")
      # A `~` escape (`~**not**` draws `**not**` as written, in bold): read
      # by no run here, so a title with one is refused rather than split
      # around it (burl-ff's CR-4 pass, 2026-10-16). The pattern is
      # `box_title_creole?`'s own.
      raise Refused.new("creole or an escape in a box title", at) if label.matches?(/~[^A-Za-z0-9~\s|]/)
      label.split(/\\n|\n/).map do |l|
        Creole.pieces(l, size, "box title", at, headings: true, bold: true, escape: ->DiagramChecks.box_title_creole?(String))
      end
    end
  end

  # A box's inline colour, here beside its title to keep `frame.cr` under
  # burl-shape's 500 lines (RND-3a).
  class BoxFrame
    # A box's inline `#colour` as the fill it draws, nil when none is
    # written: over its stereotype's `BackgroundColor` and `sequenceBox…`
    # (`box "Box" <<st>> #lightblue` draws `#ADD8E6` under
    # `sequencebox<<st>>BackgroundColor #FF0000`; plan 318 note 549, `s08`,
    # `w3`, `w6`), the stroke and title untouched. Refused by name, as a
    # note's are (`NoteTile.colour`): a gradient (`w5` draws a `url(#…)`
    # fill) and an alpha (`w4`, unmeasured).
    def self.colour(box : Box) : String?
      v = box.color || return nil
      ln = box.line_number
      raise Refused.new("a box's gradient #{v}", ln) if v.lchop('#').matches?(/[-|\/\\]/)
      raise Refused.new("a box's colour with alpha #{v}", ln) if v.lchop('#').matches?(/\A[0-9A-Fa-f]{8}\z/)
      Colour.parse(v, "a box's colour", ln)
    end
  end
end
