require "./app"
require "./app_structured_view"
require "./markdown"
require "./source_align"

module Burl
  module UI
    # A bound link whose text half carries markup, drawn as the link it is
    # (lane-583-link-ids, 2026-09-26; plan note 188).
    #
    # `[[Getting **started**::<id>]]` is ONE link to `WikiLinks` -- target
    # `Getting **started**`, bound by id -- and the rest of burl treats it
    # as one: LINKS OUT, the links table, the HTML export. cmark does not:
    # it splits the paragraph at the `**`, so the inline pass saw a text
    # node `[[Getting `, a strong `started` and a text node `::<id>]]`.
    # `#append_text_with_links` reads one text node at a time and finds no
    # whole link in any of them, so the pieces drew as raw text, the id
    # showing, and nothing could be clicked.
    #
    # **Read from the source, not the nodes.** The link is found in the
    # source the nodes came from, and each end is placed in its text node
    # through `SourceAlign` -- the pairing app_citations.cr uses for a
    # citation cmark split the same way. The nodes it covers are drawn as
    # one span, the way every link in this view is drawn: as typed minus
    # the id (`Ref#literal`, #42), asterisks and all. The text before it in
    # its first node, and after it in its last, go back through the inline
    # pass as text nodes of their own, so their own links and citations
    # still draw.
    #
    # An embed (`![[...]]`) is left alone: a split one is a citation, and
    # app_citations.cr already pairs it.
    @[Part("window")]
    class App
      # One link cmark split: from `cut` in node `first`'s literal to
      # `resume` in node `last`'s, `from`...`to` in the source.
      private record SplitLink, first : Int32, last : Int32, cut : Int32, resume : Int32,
        from : Int32, to : Int32, ref : Burl::WikiLinks::Ref, literal : String

      # Draws `nodes` itself and answers true when a link runs across
      # them; answers false, drawing nothing, when none does -- which is
      # every paragraph without such a link, and the inline pass carries
      # on as it always did.
      private def append_split_links(spans : Array(StyledSpan), nodes : Array(Markdown::Node),
                                     color : Raylib::Color, size : Int32,
                                     face : Fonts::Face, strike : Bool) : Bool
        return false unless split = first_split_link(nodes)
        head = nodes[split.first]
        before = nodes[0...split.first]
        before << head.with_literal(head.literal[0, split.cut], head.source_start, split.from) if split.cut > 0
        append_inline_nodes(spans, before, color, size, face, strike) unless before.empty?

        link_color = dangling_link?(split.ref) ? Palette.link_dangling : Palette.link
        spans << StyledSpan.new(split.literal, link_color, size, split.ref, face: face, strike: strike)
        attach_source(spans, [spans.size - 1], split.from, split.to)

        # What follows goes back through the inline pass, the rest of the
        # last node first, as a node of its own: when that node is where
        # the NEXT split link starts, this finds it there.
        tail = nodes[split.last]
        after = nodes[(split.last + 1)..]
        rest = tail.literal[split.resume..]
        after.unshift(tail.with_literal(rest, split.to, tail.source_end)) unless rest.empty?
        append_inline_nodes(spans, after, color, size, face, strike) unless after.empty?
        true
      end

      # The first non-embed link in the source under `nodes` that begins
      # in one text node and ends in a later one, or nil.
      private def first_split_link(nodes : Array(Markdown::Node)) : SplitLink?
        return nil if nodes.size < 2
        a = nodes.first.source_start
        b = nodes.last.source_end
        return nil unless a >= 0 && b > a && b <= @md_source.size
        text = @md_source[a...b]
        return nil unless text.includes?(Burl::WikiLinks::OPEN)
        Burl::WikiLinks.extract(text).each do |ref|
          next if ref.transclude
          from = a + ref.start
          to = a + ref.end_index
          first = nodes.index { |n| n.source_start >= 0 && n.source_start <= from && from < n.source_end }
          last = nodes.index { |n| n.source_start >= 0 && n.source_start < to && to <= n.source_end }
          next unless first && last && last > first
          head, tail = nodes[first], nodes[last]
          next unless head.type.text? && tail.type.text?
          cut = literal_index(head, from)
          resume = literal_index(tail, to)
          next unless cut && resume
          return SplitLink.new(first, last, cut, resume, from, to, ref, ref.literal(text))
        end
        nil
      end

      # The index in `node`'s literal of the first character drawn from
      # source offset `offset` or later -- where a link starting or ending
      # there cuts it -- or the literal's length when none is; nil when
      # the node has no range to align against.
      private def literal_index(node : Markdown::Node, offset : Int32) : Int32?
        return nil if node.source_start < 0
        offsets = SourceAlign.align(node.literal, @md_align_source, node.source_start, node.source_end)
        offsets.index { |o| o >= offset } || node.literal.size
      end
    end
  end
end
