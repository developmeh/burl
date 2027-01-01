require "html"
require "burl-md"

module Burl
  # A question on a published page, drawn as burl draws it (plan 285, BUG
  # EXPORTKINDS; Paul, REVIEW 1519: publishing *"should make it look like it
  # does in burl"*). burl-md reads the questions, as it does for burl-ui
  # and the MCP tools, and each becomes a card: the title without its
  # `{single}`/`{multi}` marker, a tag saying "pick one" or "pick any" and
  # whether it is answered, `( )`/`(o)` or `[ ]`/`[x]` marks, the chosen
  # option in full ink, and a field drawn as a field. The page stays
  # read-only: nothing on it is a form control.
  #
  # A question's heading and its option list are each swapped for a
  # sentinel paragraph before cmark runs, and the card's two halves are put
  # back after, as code links are (`CodeLinkMarks`). Whatever stands between
  # the heading and the first option -- often a paragraph of cost, buys and
  # fails -- stays where it is and is drawn inside the card, as burl-ui
  # draws it. Only an ATX heading at column 0 is carded, and only when the lines from
  # its first option to its last are options or blank. Any other shape, a
  # setext or quoted heading, a nested list, an option that wraps onto a
  # second line, is left to cmark as before, rather than dropping a line
  # the card does not hold.
  module HtmlExport
    # The sentinels: three private-use code points the note's own text does
    # not hold, picked per note. U+E000 to U+F8FF is where icon fonts keep
    # their glyphs, so pasted text can hold any fixed choice, and a fixed
    # choice crashed the export on a page whose text matched a card number
    # no card had (burl-support's Q1). The code-link sentinels
    # (`CodeLinkMarks`) are picked the same way from the top of the range
    # down, so the two do not meet.
    record QuestionMarks, head : Char, list : Char, close : Char do
      # cmark puts a sentinel line, alone between blank lines, in its own
      # paragraph, which names its source line on the phone's page
      # (`data-sourcepos`, slice REMARKS).
      def pattern : Regex
        Regex.new("<p(?: data-sourcepos=\"[^\"]*\")?>([#{Regex.escape(head.to_s)}#{Regex.escape(list.to_s)}])(\\d+)#{Regex.escape(close.to_s)}</p>\\n?")
      end
    end

    # `markdown` with the text of every line it pulls in from another note
    # -- an embed, or a citation's footnote -- which `#markdown_with_links`
    # writes into the page after the sentinels are chosen. Chosen against
    # the note alone, an embedded line holding a chosen code point and a
    # card's number was drawn as that card (burl-support's LOW on
    # EXPORTKINDS 0b264013, plan 285).
    private def self.pulled_in(markdown : String, site : Site) : String
      pulled = WikiLinks.extract(markdown).compact_map { |ref| site.line(ref).try(&.text) }
      pulled.empty? ? markdown : ([markdown] + pulled).join('\n')
    end

    private def self.question_marks(text : String) : QuestionMarks
      free = (0xE002..0xF8FF).each.map(&.chr).reject { |c| text.includes?(c) }.first(3).to_a
      raise ArgumentError.new("no three private-use code points are free in this note") if free.size < 3
      QuestionMarks.new(free[0], free[1], free[2])
    end

    # `html` with each sentinel paragraph replaced by its card's half. A
    # number with no card leaves the paragraph as written.
    def self.put_question_cards(html : String, cards : Array(QuestionCard), marks : QuestionMarks) : String
      html.gsub(marks.pattern) do |whole, match|
        card = cards[match[2].to_i]?
        next whole unless card
        match[1] == marks.head.to_s ? card.head : card.list
      end
    end

    # A card's opening, up to and including its heading, and its option
    # list with the card's close.
    record QuestionCard, head : String, list : String

    # `markdown` with every cardable question's heading and option list
    # replaced by sentinel lines, and the cards, indexed by the sentinels'
    # numbers. The last is each output line's line in `markdown` (0-based),
    # since a sentinel takes more lines than it replaces: the phone's page
    # names source lines through it (`.remap_sourcepos`, slice REMARKS).
    def self.question_cards(markdown : String, note_id : Int64, site : Site, words : Array(String)? = nil) : {String, Array(QuestionCard), QuestionMarks?, Array(Int32)?}
      cards = [] of QuestionCard
      lines = markdown.split('\n')
      heads = {} of Int32 => Int32
      lists = {} of Int32 => {Int32, Int32}
      BurlMd.questions(markdown).each_with_index do |question, ordinal|
        next unless span = card_span(lines, question)
        heads[question.line] = cards.size
        lists[span[0]] = {span[1], cards.size}
        cards << question_card(question, ordinal, note_id, site, words.try(&.[ordinal]?))
      end
      return {markdown, cards, nil, nil} if cards.empty?
      marks = question_marks(pulled_in(markdown, site))
      out = [] of String
      origin = [] of Int32
      i = 0
      while i < lines.size
        if number = heads[i]?
          out << "" << "#{marks.head}#{number}#{marks.close}" << ""
          3.times { origin << i }
          i += 1
        elsif list = lists[i]?
          out << "" << "#{marks.list}#{list[1]}#{marks.close}" << ""
          3.times { origin << i }
          i = list[0] + 1
        else
          out << lines[i]
          origin << i
          i += 1
        end
      end
      {out.join('\n'), cards, marks, origin}
    end

    # The lines of a question's option list, first and last, or nil when
    # its shape is not one the card holds whole.
    private def self.card_span(lines : Array(String), question : BurlMd::Question) : {Int32, Int32}?
      return nil if question.items.empty? || question.marker_line != question.line
      # Column 0 only: a heading indented into a list item would be lifted
      # out of it by a sentinel at column 0, splitting the list (Q2).
      return nil unless lines[question.line]?.try(&.starts_with?('#'))
      item_lines = question.items.map(&.line).to_set
      first, last = QuestionWords.list_start(question), question.items.last.line
      (first...last).each do |i|
        return nil unless item_lines.includes?(i) || lines[i].strip.empty?
      end
      following = lines[last + 1]?
      return nil if following && !following.strip.empty? && following.starts_with?(' ')
      {first, last}
    end

    # `ordinal` is the question's place among `BurlMd.questions` of the
    # note's body. On an answerable page (`Site#answerable`, the phone's
    # engine, plan 1507 DROID-ENGINE) the card names its note and that
    # ordinal, and each option its index, so a tap can say which option it
    # chose. Positions, not line numbers: `map_attachments` rewrites link
    # targets before this runs, and an ordinal cannot move under that.
    # The desktop's publish never sets it, so its pages are unchanged.
    private def self.question_card(question : BurlMd::Question, ordinal : Int32, note_id : Int64, site : Site,
                                   words : String?) : QuestionCard
      level = question.level.clamp(1, 6)
      head = String.build do |io|
        io << "<section class=\"burl-question\""
        io << " data-burl-note=\"" << note_id << "\" data-burl-question=\"" << ordinal << "\"" if site.answerable
        io << " data-burl-words=\"" << words << "\"" if words
        io << ">\n"
        io << "<h" << level << ">" << inline_html(question.title, note_id, site)
        io << "<span class=\"burl-question-kind\">" << HTML.escape(question_tag(question)) << "</span>"
        io << "</h" << level << ">\n"
      end
      list = String.build do |io|
        io << "<ul class=\"burl-question-options\">\n"
        question.items.each_with_index do |item, index|
          io << "<li" << (item.checked? ? " class=\"burl-question-chosen\"" : "")
          io << " data-burl-option=\"" << index << "\"" if site.answerable
          io << ">"
          io << "<span class=\"burl-question-mark\">" << question_mark(question.kind, item.checked?) << "</span>"
          io << question_option(item, note_id, site) << "</li>\n"
        end
        io << "</ul>\n</section>\n"
      end
      QuestionCard.new(head, list)
    end

    # "pick one · answered", as burl-ui's question tag reads, with a middle
    # dot as Paul's approved frame draws it (REVIEW 1519, export-q484-after).
    private def self.question_tag(question : BurlMd::Question) : String
      short = question.items.size == 1 && (question.items[0].field? || question.items[0].filled?)
      kind = short ? "short answer" : (question.kind.single? ? "pick one" : "pick any")
      state = case question.state
              in .answered?   then "answered"
              in .unanswered? then "open"
              in .stale?      then "closed"
              in .invalid?    then "needs a look"
              end
      "#{kind} · #{state}"
    end

    private def self.question_mark(kind : BurlMd::Kind, checked : Bool) : String
      if kind.single?
        checked ? "(o)" : "( )"
      else
        checked ? "[x]" : "[ ]"
      end
    end

    # An option's text, or a field: its label, then the field holding the
    # answer when one is filled in, empty when not. A label is plain text
    # (`""` or `"Other: "`, burl-md's two), escaped as it stands, because
    # cmark would trim the space that separates it from the field. The field
    # ends in a no-break space so its underline sits on the text's baseline
    # whether or not it holds an answer, as the approved frame draws it.
    private def self.question_option(item : BurlMd::Item, note_id : Int64, site : Site) : String
      if label = item.label
        "#{HTML.escape(label)}<span class=\"burl-question-field\">&nbsp;</span>"
      elsif label = item.filled_label
        answer = item.text.lchop(label)
        "#{HTML.escape(label)}<span class=\"burl-question-field\">#{inline_html(answer, note_id, site)}&nbsp;</span>"
      else
        inline_html(item.text, note_id, site)
      end
    end

    # One line of markdown as inline HTML, with its wiki links resolved as
    # the page's body resolves them. Destinations were already mapped to
    # exported files, because the body was mapped before questions were
    # read.
    private def self.inline_html(markdown : String, note_id : Int64, site : Site) : String
      return "" if markdown.strip.empty?
      anchors = [] of String
      links = code_link_marks(markdown, site)
      inline = inline_only(markdown_with_links(markdown, site, anchors, links))
      html = Cmark.gfm_to_html(inline, Cmark::Option::None).strip
      html = html.lchop("<p>").rchop("</p>")
      put_code_links(html, anchors, links)
    end

    # A line that opens like a block -- `1. `, `# `, `- `, `> ` -- would
    # come out of cmark as a list, a heading or a quote, and an option
    # such as "1. Leave it as today" is ordinary text in its card. The
    # marker is escaped so it stays inline.
    BLOCK_OPENING = /\A(\s*)(#|>|[-+*](?=\s)|\d+(?=[.)]))/

    private def self.inline_only(markdown : String) : String
      markdown.sub(BLOCK_OPENING) do |_, match|
        marker = match[2]
        marker.each_char.all?(&.ascii_number?) ? "#{match[1]}#{marker}\\" : "#{match[1]}\\#{marker}"
      end
    end
  end
end
