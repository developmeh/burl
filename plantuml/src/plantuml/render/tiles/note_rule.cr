module PlantUML::Render
  # A rule with a title across a note (`--title--` on a line of its own),
  # as 1.2026.8 draws it in each shape (lane-puml-notecreole, 2026-11-07;
  # the probes are on plantuml.burl note 34). A line from the note's left
  # to its right, the title centred on it and the line broken around it:
  # two segments, 1 thick, in the note's border colour, the title's top
  # half its height above the line, less 0.5
  # (`UHorizontalLine.drawTitleInternal` at 149874a). Where the line runs,
  # and what it does to the text around it, differ by shape (`ruled`).
  record NoteRule, y : Float64, left : Float64, right : Float64, title_left : Float64, title_width : Float64,
    title_from : Int32, title_to : Int32

  class NoteTile
    # The title `l` draws over a rule in a note drawn as `shape`, or nil
    # when `l` is no rule. An hnote or an rnote beside a self-message is
    # drawn as a `note` and reads its rules as one does (`NoteTile#shape`;
    # 1.2026.8, 2026-11-07, `hnote right : --t--` after `A -> A : self`
    # draws a 36-tall folded box). A `note` reads a line that starts and
    # ends with `--` as a separator of its body, its title what is between,
    # trimmed (`BodyEnhancedAbstract.isBlockSeparator`, `getTitle`):
    # `-- a --` titles `a`, `--a--b--` titles `a--b`. An hnote or an rnote
    # reads `--`, no `-`, then `--` as a rule stripe, its title untrimmed
    # (`CreoleStripeSimpleParser.SECTION_HEADER_PATTERN`). A title that is
    # empty, or in an hnote or rnote has a blank at either end, is drawn
    # otherwise (a 10 x 10 line, or a title with its blanks), unmeasured,
    # and stays refused as a separator.
    def self.rule_title(shape : NoteShape, l : String) : String?
      if shape.folded?
        return nil unless l.size > 4 && l.starts_with?("--") && l.ends_with?("--")
        title = l[2...-2].strip
      else
        title = l.match(/\A--([^-]*)--\z/).try(&.[1]) || return nil
        return nil if title != title.strip
      end
      title.empty? ? nil : title
    end

    # A title's pieces, read as a line of the note is, without headings:
    # `--<b>t</b>--` draws `t` bold (1.2026.8, 2026-11-07). A heading or
    # struck text inside a title is unmeasured.
    def self.rule_pieces(title : String, size : Float64, at : Int32) : Array(Creole::Piece)
      if title.starts_with?('=') || title.matches?(DiagramChecks::STRIKE)
        raise Refused.new("creole strike-through, a heading or a separator in a note", at)
      end
      Creole.pieces(title, size, "note", at, icons: true, underline: true, tilde: true)
    end

    def ruled?(ctx : Context) : Bool
      lines.any? { |l| NoteTile.rule_title(shape, l) }
    end

    # One line of the note as drawn: its pieces, and whether it is a
    # rule's title.
    private record Row, line : Heads::Line, rule : Bool

    private def rows(ctx : Context) : Array(Row)
      size = ctx.font_size(nil, NOTE_SIZE)
      ln = @note.line_number
      creole_refusals(ctx)
      lines.map do |l|
        if title = NoteTile.rule_title(shape, l)
          Row.new(Heads::Line.name(NoteTile.rule_pieces(title, size, ln), ctx.measure), true)
        else
          Row.new(Heads::Line.name(Creole.pieces(l == BLANK ? "" : l, size, "note", ln, headings: true, icons: true, underline: true, tilde: true, plain_chars: true), ctx.measure), false)
        end
      end
    end

    # A ruled note's text block, as `{width, height}`, and as drawn from
    # `tx` (its text's left) and `top` (its text's top), where `ink` is
    # its outline and `pad` its text padding, left and right.
    #
    # A `note` is its body cut into sections at each rule
    # (`BodyEnhanced2.getArea`), stacked: the lines before the first rule
    # as they are, each later section's lines below its rule. A section
    # with a title of height th and width tw is th / 2 above its rule and
    # at least th below it, its lines th / 2 below the rule and 4 above the
    # next section, and at least tw + 8 wide, its lines 6 wider
    # (`BodyEnhancedAbstract.decorate`, `TextBlockLineBefore`). The rule
    # runs from the outline's left + 1 to its text width less 1, where the
    # text width is the block's with the padding (`ComponentRoseNote` is
    # the stencil, `UHorizontalLine` skips 1 at each end). `note over A :
    # --strike--` draws a box 62 x 36 where `strike` alone is 71 x 27.
    #
    # An hnote or an rnote is its lines as stripes: a rule is a stripe as
    # tall and wide as its title, the rule th / 2 down it, from the text's
    # left less the left padding to the block's right plus the right
    # padding (`CreoleHorizontalLine`; the stencil is the sheet with the
    # padding). `hnote over A : --strike--` is as tall as `hnote over A :
    # x`.
    def ruled(ctx : Context) : {Float64, Float64}
      w, h = 0.0, 0.0
      sections(ctx).each do |title, ls|
        lw = ls.max_of?(&.width) || 0.0
        lh = ls.sum(&.height(ctx.measure))
        if title.nil?
          w, h = {w, lw}.max, h + lh
        elsif shape.folded?
          th = title.height(ctx.measure)
          w = {w, lw + 6, title.width + 8}.max
          h += th / 2 + {th / 2 + lh + 4, th}.max
        else
          w, h = {w, title.width}.max, h + title.height(ctx.measure)
        end
      end
      {w, h}
    end

    def ruled_draw(ctx : Context, tx : Float64, top : Float64, ink : Rect, pad : {Float64, Float64}) : NoteDraw
      m = ctx.measure
      width = ruled(ctx)[0]
      runs = [] of TextRun
      rules = [] of NoteRule
      y = top
      folded = shape.folded?
      left, right = folded ? {ink.x + 1, ink.x + width + pad[0] + pad[1] - 1} : {tx - pad[0], tx + width + pad[1]}
      sections(ctx).each do |title, ls|
        unless title
          runs.concat(Creole.stacked(ls, tx, y, m))
          y += ls.sum(&.height(m))
          next
        end
        th = title.height(m)
        runs.concat(Creole.stacked(ls, tx, y + th, m)) if folded
        at = y + th / 2
        tl = left + (right - left - title.width) / 2
        from = runs.size
        runs.concat(Creole.stacked([title], tl, at - th / 2 - 0.5, m))
        rules << NoteRule.new(at, left, right, tl, title.width, from, runs.size)
        y += folded ? th / 2 + {th / 2 + ls.sum(&.height(m)) + 4, th}.max : th
      end
      NoteDraw.new(@note, index, ink, runs, rules)
    end

    # The rows grouped as they are sized: in a `note`, each rule's title
    # with the lines after it up to the next rule, the lines before the
    # first under no title; in an hnote or an rnote, each row alone, a
    # rule's title with no lines.
    private def sections(ctx : Context) : Array({Heads::Line?, Array(Heads::Line)})
      out = [] of {Heads::Line?, Array(Heads::Line)}
      rows(ctx).each do |r|
        if r.rule
          out << {r.line, [] of Heads::Line}
        elsif shape.folded? && !out.empty?
          out.last[1] << r.line
        else
          out << {nil, [r.line]}
        end
      end
      out
    end
  end

  module Draw
    # A note's text, one run per line, and each rule's first segment
    # before its title, its second after, as
    # `UHorizontalLine.drawLineInternal` draws them.
    def self.note_texts(l : Prims, n : NoteDraw, shape : NoteShape, p : Paints) : Nil
      n.texts.each_with_index do |t, at|
        n.rules.each { |rule| l << DL::Line.new(rule.left, rule.y, rule.title_left, rule.y, p.note_rule(shape)) if rule.title_from == at }
        text(l, t, fill: p.note_font(shape))
        n.rules.each { |rule| l << DL::Line.new(rule.title_left + rule.title_width, rule.y, rule.right, rule.y, p.note_rule(shape)) if rule.title_to == at + 1 }
      end
    end
  end
end
