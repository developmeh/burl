require "cmark"
require "./blocks"
require "./cmark_doc"

module Burl
  # Which markdown heading a body line sits under (#511).
  #
  # ## Why cmark and not a grep for `#`
  #
  # Because only the parser knows which `#` is a heading. The #96 lane
  # met this exactly: *"a `#` inside a crystal fence, a comment and not
  # a heading, and only the parser knows which."* A regex index over a
  # note carrying fenced code lists its comments as sections, and every
  # label downstream is then wrong in a way that reads as plausible.
  # Setext headings (`Title` over `=====`) are the same argument from
  # the other side: a heading with no `#` at all.
  #
  # ## A third named exception to "no general `start_line`"
  #
  # `ui/src/burl_ui/markdown.cr` refuses a general source position on
  # its node snapshot, and states why: it is *"a field every future
  # caller could reach for without any of them having argued for the
  # coupling"*. Two exceptions exist and each was argued on its own —
  # #213's table rows, #309's tasklist checkboxes.
  #
  # **This is the third, and the argument is its own.** A heading's
  # value here *is* its position: "which section is this line in" is a
  # question about where the heading sits relative to the line, and
  # there is no other place that relation exists. Nothing else is
  # exposed — no node tree, no spans, no general position field — and
  # `.scan` answers in body lines rather than in cmark's coordinates, so
  # no caller acquires a dependency on the parser's numbering.
  #
  # Two exceptions with individual arguments and a third added silently
  # is how that rule dies, so this paragraph is the third argument.
  module MarkdownHeadings
    # One heading: the 0-based body line it sits on, its level (1-6 for
    # `#`..`######`, and cmark reports 1 or 2 for a setext heading), and
    # its text with markup stripped.
    #
    # The text is the PARSER's, not the raw line's, and a spec is why:
    # a heading inside a block quote reads `> ## Quoted` in the body, so
    # a label built by stripping `#` from the line kept the `> `.
    # `CmarkDoc.text_of` carries the argument -- stripping markup at the
    # source is a second rule, then a third, in a module whose whole
    # point is that only the parser knows.
    record Heading,
      line : Int32,
      level : Int32,
      text : String

    # Every heading of `body`, in document order.
    #
    # An empty array for a body with none, and for a body that is not
    # markdown at all — nothing here asks about the note's format,
    # because a caller that hands this a todotxt body gets the honest
    # answer rather than a refusal it would have to branch on.
    def self.scan(body : String) : Array(Heading)
      lines = Blocks.split(body)
      found = [] of Heading
      root = CmarkDoc.parse(body)
      begin
        walk(root, lines, found)
      ensure
        Cmark::LibCmark.cmark_node_free(root)
      end
      found
    end

    # The heading `line` sits under: the last one at or above it, or
    # `nil` for a line before the first heading.
    #
    # `headings` is assumed to be `.scan`'s output and therefore in
    # ascending line order; this walks it rather than binary-searching
    # because a note has tens of headings and hundreds of lines, and the
    # loop is read once per hit rather than once per line.
    #
    # **A line that IS a heading is under itself**, which is what a
    # reader means: a hit on `## Merging` is in the Merging section, not
    # in whatever preceded it.
    def self.enclosing(headings : Array(Heading), line : Int32) : Heading?
      found = nil.as(Heading?)
      headings.each do |heading|
        break if heading.line > line
        found = heading
      end
      found
    end

    # Depth-first pre-order, which is document order — `MarkdownTasks`'
    # walk with a different question. A heading has no children worth
    # recursing past for this purpose, but the recursion is unconditional
    # anyway: a heading nested inside a block quote is still a heading,
    # and stopping at the top level would silently miss it.
    private def self.walk(p : Cmark::LibCmark::CmarkNode*, lines : Array(String),
                          found : Array(Heading)) : Nil
      if CmarkDoc.core_type(p).heading?
        # cmark's source positions are 1-based; a body address is
        # 0-based over `Blocks.split`, per `Tasks`' contract.
        line = Cmark::LibCmark.cmark_node_get_start_line(p).to_i - 1
        if lines[line]?
          level = Cmark::LibCmark.cmark_node_get_heading_level(p).to_i
          found << Heading.new(line: line, level: level, text: CmarkDoc.text_of(p))
        end
      end
      child_p = Cmark::LibCmark.cmark_node_first_child(p)
      until child_p.null?
        walk(child_p, lines, found)
        child_p = Cmark::LibCmark.cmark_node_next(child_p)
      end
    end
  end
end
