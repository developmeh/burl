require "./app"
require "./app_structured_view"

module Burl
  module UI
    # A code block's chrome in the reading view (Open line 348): the
    # header row naming its language, and the band under the block. The
    # arm that lays the block's code out is `app_markdown.cr`'s, which
    # calls into here; this file is what that arm puts around the code.
    #
    # Its own file for `burl-shape`'s "a source file is under 500
    # non-comment lines", which `app_markdown.cr` would otherwise cross,
    # and because the chrome is one decision (frames L10 and L10b on note
    # 254) that the layout of markdown is not.
    @[Part("window")]
    class App
      # The code block's header row (Open line 348): one `ROW_HEIGHT` row
      # above the code, empty but for a chip at its right end, naming the
      # language. The chip's right edge is the band's inner edge,
      # `EMBED_PAD` in from the column's, where the card's header puts it
      # too (frames L10 and L6, approved).
      #
      # The label is the tag **as written** (```` ```cr ```` shows `cr`),
      # the first word `Markdown.code_language` already takes -- not the
      # highlighter's name for it, so a tag nothing recognises still
      # shows. A block with no tag, a bare fence or an indented block,
      # keeps the row and shows `CODE_NO_LANGUAGE` (Paul, 2026-09-26: one
      # shape for every block, frame L8a's layout).
      #
      # Every number is frame L7's: a 16 px chip 3 px into the row, 6 px
      # of air either side of a 12 px label, and a 120 px cap past which
      # the label is cut with an ellipsis (L4's own choice, ruled by the
      # coordinator). The fill is `Palette.code_chip` and the ink
      # `Palette.muted`. L7's rounded corner is stepped out of 1 px
      # boxes, the way `#embed_band` rounds the card's: this pane draws
      # no rounded rectangle, because a filled box is the one shape
      # llvmpipe and hardware GL rasterise alike.
      #
      # The row has no rule and no fill of its own; the block's band,
      # `#band_code_block`, is laid under it and the code alike.
      CODE_HEADER_SIZE =  12
      CODE_CHIP_DY     =   3
      CODE_CHIP_H      =  16
      CODE_CHIP_PAD_X  =   6
      CODE_CHIP_MAX_W  = 120
      CODE_NO_LANGUAGE = "¯\\_(ツ)_/¯"
      # L7's label baseline is 15 px into the row; drawn from the row's
      # top, a 12 px run's sits at 9 (measured on `markdown-view`).
      CODE_LABEL_DY = 6

      private def code_header_line(language : String?, indent : Int32) : StyledLine
        StyledLine.new(code_chip_spans(language, body_text_width - indent - EMBED_PAD,
          CODE_CHIP_DY, CODE_LABEL_DY), indent)
      end

      # The chip alone, its right edge at `right` (pinned, relative to the
      # line it goes in), its box `box_dy` and its label `label_dy` below
      # the row's top. Two callers with two rows: the code header above,
      # and a fence card's header (`#append_embed_card`), whose 12 px
      # title already sits at the row's top, so the chip goes where frame
      # L6 puts it there -- 2 px above the row, the label on the title's
      # baseline.
      private def code_chip_spans(language : String?, right : Int32, box_dy : Int32,
                                  label_dy : Int32) : Array(StyledSpan)
        label = elide_right(language || CODE_NO_LANGUAGE, CODE_CHIP_MAX_W - 2 * CODE_CHIP_PAD_X)
        width = measure_text(label, CODE_HEADER_SIZE) + 2 * CODE_CHIP_PAD_X
        x = {right - width, 0}.max
        fill = Palette.code_chip
        box = ->(inset : Int32, dy : Int32, h : Int32) do
          StyledSpan.new("", fill, 0, x: x + inset,
            box: SpanBox.new(dy: box_dy + dy, w: width - 2 * inset, h: h))
        end
        [
          box.call(2, 0, 1), box.call(1, 1, 1),
          box.call(0, 2, CODE_CHIP_H - 4),
          box.call(1, CODE_CHIP_H - 2, 1), box.call(2, CODE_CHIP_H - 1, 1),
          StyledSpan.new(label, Palette.muted, CODE_HEADER_SIZE, x: x + CODE_CHIP_PAD_X,
            dy: label_dy),
        ]
      end

      # Every line of a code block of `source`, in its inks, with its links:
      # what the reading view and a fence's card both draw. A recipe fence's
      # lines are drawn as a recipe note's are (note 2905, Paul's choice C):
      # the text ink, and the links.
      private def code_block_spans(node : Markdown::Node, source : SourceAlign::Source) : Array(Array(StyledSpan))
        size = @settings.font_size
        recipe = BodyTokens.recipe_opener?(source.line_at(node.source_start))
        language = RaylibWidgets::SyntaxHighlighter.language(Markdown.code_language(node))
        open = nil.as(RaylibWidgets::SyntaxHighlighter::Delimiter?)
        raw = node.literal.chomp('\n').split('\n')
        BodyDisplay.strip(node.literal).chomp('\n').split('\n').map_with_index do |code, i|
          spans = if recipe
                    [StyledSpan.new(code, Palette.token_colors[:step], size)]
                  else
                    result = RaylibWidgets::SyntaxHighlighter.tokenize_code(code, language, open)
                    open = result.open
                    code_spans(code, size, result.tokens)
                  end
          spans = link_code_runs(spans, raw[i]? || code)
          recipe ? mark_fence_line(spans, raw[i]? || code, i, node.source_start, source) : spans
        end
      end

      # The code block's band (Paul, 2026-09-26 night, on note 254: "the
      # blue offset on both regular note code blocks and on their
      # transclusions"): every row from `header` to the last, laid on
      # `#embed_band`'s shape in `Palette.embed_band` -- the card's band,
      # without the card's rule, since the rule means "from elsewhere"
      # and a block in its own note is not. It spans the column from the
      # block's indent and runs `EMBED_PAD` past the first and last rows,
      # into the blank rows around the block, exactly as a card's does.
      #
      # Marked `under`, so the body pane paints it before the reading
      # selection and the other layers under the text, which it would
      # otherwise cover (`StyledSpan#under`). Prepended rather than
      # appended, so it is painted before the text; and after `#attach_code_block_source`, so the alignment
      # never sees spans that are not code. A code row sits
      # `STRUCT_INDENT_PX` right of the block, so its band is pinned that
      # far left of the row -- and its first span is pinned back to the
      # row's own origin, because a pinned box moves the pen and the text
      # would otherwise start where the band ends (`#append_embed_card`
      # pins its rows' first spans for the same reason).
      private def band_code_block(lines : Array(StyledLine), header : Int32, indent : Int32) : Nil
        width = {body_text_width - indent, EMBED_TEXT_X + EMBED_PAD + 1}.max
        last = lines.size - 1
        (header..last).each do |k|
          line = lines[k]
          band = embed_band(Palette.embed_band, width, top: k == header, bottom: k == last)
          band.map! { |span| span.copy_with(x: indent - line.indent, under: true) }
          spans = line.spans
          if (first = spans.first?) && first.x.nil?
            spans = [first.copy_with(x: 0)] + spans[1..]
          end
          lines[k] = StyledLine.new(band + spans, line.indent)
        end
      end

      # `text` cut from the right until it measures at most `width` at
      # `CODE_HEADER_SIZE`, with an ellipsis marking the cut. From the
      # right because a language tag's head is the part that says what
      # it is (`typescript-reac…`); `SearchDrawer.elide_left` cuts the
      # other end for the opposite reason.
      private def elide_right(text : String, width : Int32) : String
        return text if measure_text(text, CODE_HEADER_SIZE) <= width
        chars = text.chars
        (chars.size - 1).downto(0) do |keep|
          candidate = chars[0, keep].join + "…"
          return candidate if measure_text(candidate, CODE_HEADER_SIZE) <= width
        end
        "…"
      end

      # A code run's links, made links (#583; Paul, 2026-09-26: "a [[link]]
      # inside code IS a link"). `spans` is one line of code as drawn --
      # ids already hidden, colours already the highlighter's -- and
      # `line` is the same line as stored, ids and all.
      #
      # The refs are found in `line` by the scanner the prose uses
      # (`ExternalLinks.reading_view_refs`, which is `#append_text_with_links`'
      # own), and each is placed in the drawn text through
      # `BodyDisplay.visible_col`: the columns it covers once its id is
      # gone. The spans are then cut at those columns, and every piece
      # inside a link takes the link's colour and target -- so the text
      # drawn is exactly what it was before, character for character, and
      # the highlighter's colours stand everywhere outside a link.
      #
      # **Laid over, not re-tokenised.** A link is not a token the
      # highlighter knows, and teaching it one would change what every
      # language's rules see; this leaves them alone.
      private def link_code_runs(spans : Array(StyledSpan), line : String) : Array(StyledSpan)
        refs = ExternalLinks.reading_view_refs(line)
        return spans if refs.empty?
        runs = BodyDisplay.runs(line)
        ranges = refs.map do |ref|
          {BodyDisplay.visible_col(runs, ref.start), BodyDisplay.visible_col(runs, ref.end_index), ref}
        end
        cut_spans(spans, ranges) do |piece, ref|
          dangling = ref.is_a?(Burl::WikiLinks::Ref) && dangling_link?(ref)
          piece.copy_with(color: dangling ? Palette.link_dangling : Palette.link, link: ref)
        end
      end

      # `spans` cut where each of `ranges` starts and stops, in drawn
      # columns, with every piece inside a range changed by the block.
      private def cut_spans(spans : Array(StyledSpan), ranges : Array({Int32, Int32, T}),
                            & : StyledSpan, T -> StyledSpan) : Array(StyledSpan) forall T
        return spans if ranges.empty?
        out = [] of StyledSpan
        at = 0
        spans.each do |span|
          if span.text.empty?
            out << span
            next
          end
          from, to = at, at + span.text.size
          at = to
          cuts = [from, to]
          ranges.each { |(a, b, _)| cuts << a << b }
          cuts = cuts.select { |c| c >= from && c <= to }.uniq!.sort!
          cuts.each_cons_pair do |a, b|
            next if b <= a
            piece = span.copy_with(text: span.text[(a - from)...(b - from)])
            if hit = ranges.find { |(ra, rb, _)| a >= ra && b <= rb }
              piece = yield piece, hit[2]
            end
            out << piece
          end
        end
        out
      end
    end
  end
end
