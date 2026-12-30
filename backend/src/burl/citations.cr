require "./wiki_links"
require "./markdown_code"

module Burl
  # Citations as the exports see them (plan note 188, slice 6): an embed
  # `![[Title::<line id>|alt]]` INSIDE a sentence, as opposed to one alone on
  # its line, which is a card. The reading view draws a citation as a
  # raised number and its line as a card at the foot; both exports write
  # it as a GFM footnote.
  #
  # One definition of "which references are citations" and "what number
  # each gets" for the HTML export and the Markdown export (and the
  # `.burl` ZIP tail, which is the Markdown export's text), so the two
  # files a person exports from one note cannot disagree about which
  # footnote is which. Moved here from `HtmlExport` when the Markdown
  # export learned footnotes (Paul, 2026-09-26 night); the reading view
  # asks the same questions of cmark's parse in `ui/.../app_citations.cr`.
  module Citations
    # A line holding nothing but the embed, after any list, quote or task
    # marker: the reading view's card rather than a citation (decision F,
    # "alone on its source line"). A heading's embed is inline in the
    # reading view, whose heading arm makes no card, and so it is here.
    CARD_PREFIX = /\A[ \t]*(?:>[ \t]*)*(?:(?:[-*+]|\d+[.)])[ \t]+(?:\[[ xX]\][ \t]+)?)?\z/

    # Is `ref` a citation -- a bound embed somewhere other than alone on
    # its line? Read off the line's text, which is what "alone" means:
    # the reading view asks cmark the same question of the parse
    # (`App#embed_alone`), and the two agree on a paragraph line, a list
    # item, a quote and a task. They can disagree inside a fence, where
    # the reading view draws code and this still substitutes, as slice 2
    # already did for a card. An escaped `\![[...]]` is not a transclude
    # to `WikiLinks.extract`, so it is never one.
    def self.citation?(body : String, ref : WikiLinks::Ref) : Bool
      return false unless ref.transclude && ref.bound?
      line_start = ref.start.zero? ? 0 : (body.rindex('\n', ref.start - 1).try(&.+(1)) || 0)
      line_end = body.index('\n', ref.end_index) || body.size
      after = body[ref.end_index...line_end]
      !(after.strip.empty? && CARD_PREFIX.matches?(body[line_start...ref.start]))
    end

    # A body's citations, by line id, in order of first appearance -- the
    # reading view's numbering (one number per line; the first reference's
    # label is the one a missing line shows). A citation's number is its
    # position here, plus one.
    #
    # A reference quoted in code is not one (plan note 188's backlog): the
    # HTML export writes it as a link (#583) and the Markdown export leaves
    # it as written. Counted, it put a `[^n]` inside the Markdown export's
    # code and gave the prose citation after it the next number.
    def self.of(body : String) : Hash(String, WikiLinks::Ref)
      found = {} of String => WikiLinks::Ref
      return found unless body.includes?("![[")
      code = MarkdownCode.ranges(body)
      WikiLinks.extract(body).each do |ref|
        next if MarkdownCode.inside?(code, ref.start)
        next unless citation?(body, ref)
        id = ref.id.not_nil!
        found[id] = ref unless found.has_key?(id)
      end
      found
    end

    # The footnote labels `body`'s `count` citations are written under, in
    # order, in both exports: `cite-n`, never a bare `1` (Paul, 2026-10-05,
    # plan note 188). A note may carry its own `[^1]`, and a second
    # definition of a label shadows the first. A number the note already
    # uses, as a reference or a definition, in any case, is skipped. One
    # only quoted in code is not a footnote and takes nothing. GFM readers
    # number footnotes by first reference, not by label, so a reader still
    # sees 1, 2, 3.
    def self.labels(body : String, count : Int32) : Array(String)
      taken = Set(String).new
      code = MarkdownCode.ranges(body)
      body.scan(/\[\^cite-([0-9]+)\]/i) do |match|
        taken << match[1] unless MarkdownCode.inside?(code, match.begin)
      end
      labels = [] of String
      number = 0
      while labels.size < count
        number += 1
        labels << "cite-#{number}" unless taken.includes?(number.to_s)
      end
      labels
    end

    # A cited line as the Markdown export writes it: its text, and the
    # title of the note it is in.
    record Line, text : String, title : String

    # `body` as the Markdown export writes it (Paul, 2026-09-26 night): each
    # citation is `[^cite-n]` where it sat, and after the body one GFM footnote
    # definition per citation, in number order, carrying the cited line as
    # written and the title of its note --
    #
    #     The count moved,[^cite-1] and more.
    #
    #     [^cite-1]: A **bold** claim -- Source one
    #
    # A missing line is its label, saying so, with the title as written --
    # the greyed card's words. `lines` looks a line id up; nil means gone.
    # Everything that is not a citation -- a card, an escaped reference, a
    # plain link -- is left exactly as written: this export is otherwise a
    # copy of the note.
    #
    # The line goes in as its source text, id and all: the Markdown export
    # is burl's own text, and every other link in it keeps its `::id` too.
    # Titles are plain rather than links, because what a link to another
    # exported file should look like is the export's path question, not
    # this one.
    # The run that would close the fenced code block `body` ends inside,
    # or nil when it ends outside one. Only a fence at the top level is
    # asked about: one inside a list item or a quote ends at the next line
    # that is not indented or quoted, which the definitions are, so they
    # land outside it already.
    private def self.unclosed_fence(body : String) : String?
      trimmed = body.rstrip('\n')
      return nil if trimmed.empty?
      block = MarkdownCode.ranges(body).find { |(from, to)| to >= trimmed.size && from < trimmed.size } || return nil
      opener = body[block[0]..].each_line.first? || return nil
      run = opener.match(/\A {0,3}(`{3,}|~{3,})/).try(&.[1]) || return nil
      first_line = body[0...block[0]].count('\n')
      last_line = trimmed.count('\n')
      return run if last_line == first_line
      closer = /\A {0,3}#{Regex.escape(run[0].to_s)}{#{run.size},}[ \t]*\z/
      trimmed.lines.last.matches?(closer) ? nil : run
    end

    def self.to_markdown_footnotes(body : String, & : String -> Line?) : String
      citations = of(body)
      return body if citations.empty?
      names = labels(body, citations.size)
      label_of = citations.keys.zip(names).to_h
      String.build do |io|
        at = 0
        code = MarkdownCode.ranges(body)
        WikiLinks.extract(body).each do |ref|
          next if MarkdownCode.inside?(code, ref.start)
          next unless citation?(body, ref) && (label = label_of[ref.id]?)
          io << body[at...ref.start] << "[^" << label << ']'
          at = ref.end_index
        end
        io << body[at..]
        # A body that ends inside a fence it never closed would take the
        # definitions below into the code block (plan 188 backlog), so the
        # fence is closed first, with its own run.
        if fence = unclosed_fence(body) # rule:closefence
          io << "\n" unless body.ends_with?('\n')
          io << fence
        end
        io << "\n"
        citations.each_with_index do |(id, ref), i|
          io << "\n[^" << names[i] << "]: "
          if line = yield id
            io << line.text << " -- " << line.title
          else
            io << ref.display << " (line missing) -- " << ref.target
          end
        end
      end
    end
  end
end
