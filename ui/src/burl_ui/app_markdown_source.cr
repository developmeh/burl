require "./app"
require "./app_structured_view"
require "./source_align"

module Burl
  module UI
    # Where each drawn character of the markdown reading view came from
    # (#476): `#attach_source` and its code-block case, and
    # `#markup_ranges`, which a reading-view copy widens over.
    #
    # Moved out of `app_markdown.cr` unchanged, as a unit, by plan note
    # 188's slice 1, when the embed card's hooks took that file past
    # `checks.burl-shape`'s "a source file is under 500 non-comment
    # lines". It is the part of the producer that is about *source
    # offsets* rather than about markdown, and it writes no state.
    @[Part("window")]
    class App
      # Gives the spans `spans[first..]` -- everything one text or code
      # node just produced -- the source offset of each character (#476).
      #
      # After the fact rather than threaded through
      # `#append_text_with_links`, because that method and
      # `BodyDisplay.strip` are what make the drawn text differ from the
      # source, and `SourceAlign` exists so that neither has to report
      # what it removed.
      private def attach_source(spans : Array(StyledSpan), first : Int32, node : Markdown::Node) : Nil
        return if node.source_start < 0 || first >= spans.size
        attach_source(spans, (first...spans.size).to_a, node.source_start, node.source_end)
      end

      # The general case: `indices` of `spans`, in drawn order, share one
      # source range.
      private def attach_source(spans : Array(StyledSpan), indices : Enumerable(Int32),
                                from : Int32, to : Int32,
                                source : SourceAlign::Source = @md_align_source) : Nil
        # An embed card's line is not in this source (plan note 188).
        return if @md_embedding
        drawn = String.build { |io| indices.each { |i| io << spans[i].text } }
        offsets = SourceAlign.align(drawn, source, from, to)
        at = 0
        indices.each do |i|
          n = spans[i].text.size
          spans[i] = spans[i].copy_with(src: offsets[at, n])
          at += n
        end
      end

      # A code block's lines are built straight into `lines` rather than
      # as one run of spans, and its source range starts at the opening
      # fence -- whose info string (`crystal`) is exactly the text a
      # greedy alignment would wrongly match first. So the fence line is
      # stepped over here, and each drawn line is aligned against its own
      # source line.
      private def attach_code_block_source(lines : Array(StyledLine), first_line : Int32,
                                           node : Markdown::Node) : Nil
        from, to = node.source_start, node.source_end
        return if from < 0
        # Every read here goes through `@md_align_source` (#574): slicing
        # or searching the `String` by character walks from its first
        # byte, per code block and per line of one.
        if @md_align_source.fence?(from, to)
          newline = @md_align_source.index('\n', from)
          return unless newline && newline < to
          from = newline + 1
        end
        # One drawn line per source line, so each is aligned against its
        # own line only: a blank line or an indent can then never borrow
        # a neighbour's whitespace.
        (first_line...lines.size).each do |k|
          break if from >= to
          stop = @md_align_source.index('\n', from) || to
          stop = to if stop > to
          spans = lines[k].spans
          attach_source(spans, (0...spans.size).to_a, from, stop) unless spans.empty?
          from = stop + 1
        end
      end

      # `@md_markup`'s ranges, depth first. A code span's range from cmark
      # stops inside its backticks, so it is grown over them here; every
      # other kind already runs from marker to marker. Read through the
      # pass's `SourceAlign::Source`, not the `String`, for #574's reason:
      # a code span deep in a long non-ASCII note otherwise pays a walk
      # from the first byte per backtick it looks at.
      private def markup_ranges(node : Markdown::Node, source : SourceAlign::Source,
                                into = [] of {Int32, Int32}) : Array({Int32, Int32})
        node.children.each do |child|
          a, b = child.source_start, child.source_end
          if a >= 0 && !child.type.text? && !child.type.code_block?
            if child.type.code?
              while a > 0 && source[a - 1] == '`'
                a -= 1
              end
              while b < source.size && source[b] == '`'
                b += 1
              end
            end
            into << {a, b}
          end
          markup_ranges(child, source, into)
        end
        into
      end
    end
  end
end
