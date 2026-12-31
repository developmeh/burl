require "./to_accept_page_face"

module Burl
  module UI
    # Where every word of the To accept page goes in a pane of a given
    # size (REVIEW 3101). Nothing here draws or reads a notebook: the
    # words come in, a way to measure them comes in, and the lines and
    # rectangles come out, so a spec can lay the page out at any width.
    #
    # - **Every sentence is whole.** The title, the lines under it, the
    #   yellow band, a row's name and what its right side says, an opened
    #   row's lines and the foot's words are broken into the pieces that
    #   fit the pane, never cut.
    # - **The button is always in the pane.** The foot is at the pane's
    #   bottom at every size, and the list scrolls above it.
    # - **The head stays while the list keeps `LIST_MIN` of height.** In
    #   a pane too small for that, the title, the lines under it and the
    #   band are the list's first lines and scroll with it.
    module ToAcceptPageLayout
      alias Line = ToAcceptPageFace::Line
      alias Kind = ToAcceptPageFace::Kind
      # A text, its size in pixels, whether bold: its width.
      alias Measure = Proc(String, Int32, Bool, Int32)
      alias Rect = Tuple(Int32, Int32, Int32, Int32)

      TITLE_PX  =  18
      WORD_PX   =  14
      TEXT_PX   =  13
      META_PX   =  13
      VERB_PX   =  10
      HEAD_PX   =  10
      ROW_X     =  24
      TEXT_X    =  30
      VERB_STEP =  14
      BUTTON_W  = 160
      BUTTON_H  =  26
      # The least height the list keeps under a head that stays.
      LIST_MIN = 110
      # The foot with one line of each kind, as the frames draw it.
      FOOT_TOP_PAD    =  6
      FOOT_LINE_H     = 18
      FOOT_BOTTOM_PAD = 16

      enum Tone
        Plain
        Bad
        Faint
      end

      # A verb note under an opened recipe: its heading and its lines.
      record Verb, head : String, body : Array(String)

      # One text of the list: its name, what its right side says, and,
      # when its row is open, its lines.
      record Item, title : String, meta : String, guidance : Bool, opened : Bool = false,
        body : Array(String) = [] of String, reads : Bool = false, verbs : Array(Verb) = [] of Verb

      # The pane and the page's words. `under` is the lines under the
      # title; `accepts` and `button` are nil when no button is drawn.
      record Input, x : Int32, right : Int32, top : Int32, bottom : Int32,
        under : Array(String), tone : Tone, banner : String?, items : Array(Item),
        put_off : {String, String}? = nil, also : String? = nil,
        accepts : String? = nil, button : String? = nil

      # A piece of the foot's words, where it is drawn.
      record Placed, text : String, x : Int32, baseline : Int32

      # The foot: its rule's y, its words, the Show link and the button.
      record Foot, top : Int32, words : Array(Placed), show : Placed?, show_w : Int32,
        button : Rect?, label : String? do
        def show_rect : Rect?
          show.try { |link| {link.x, link.baseline - 12, show_w, FOOT_LINE_H} }
        end
      end

      # The page laid out. `lines` is what the wheel scrolls, from
      # `list_top` to `list_bottom`: the list, with the head before it when
      # the head does not stay.
      record Layout, head : Array(Line), list : Array(Line), lines : Array(Line), foot : Foot,
        head_fixed : Bool, list_top : Int32, list_bottom : Int32

      def self.build(input : Input, measure : Measure) : Layout
        room = input.right - input.x
        low = foot(input, measure)
        above = head(input, measure)
        rows = list(input, measure)
        bottom = low.top - 6
        under_head = input.top + ToAcceptPageFace.height(above)
        fixed = bottom - under_head >= LIST_MIN || room <= 0
        Layout.new(above, rows, fixed ? rows : above + rows, low, fixed, fixed ? under_head : input.top, bottom)
      end

      # The yellow band in its pieces.
      def self.band(layout : Layout) : Array(String)
        layout.head.select { |line| line.kind.band? || line.kind.band_more? }.map(&.text)
      end

      # The pieces of the yellow band that are in the pane with the lines
      # scrolled to `scroll`: all of them under a head that stays.
      def self.band_shown(layout : Layout, scroll : Int32) : Array(String)
        return band(layout) if layout.head_fixed
        shown = [] of String
        y = layout.list_top
        ({scroll, 0}.max...layout.lines.size).each do |i|
          line = layout.lines[i]
          break if y + line.height > layout.list_bottom
          shown << line.text if line.kind.band? || line.kind.band_more?
          y += line.height
        end
        shown
      end

      # `text` in the pieces that fit `room`: broken at spaces, its indent
      # kept on every piece, and a word wider than the room broken where it
      # stops fitting, so every character is on the page. An indent that
      # leaves less than half the room is not kept: the words start at the
      # left, since a piece of a few characters under a wide indent makes a
      # line of the page for each of them.
      def self.wrap(text : String, room : Int32, px : Int32, measure : Measure, bold : Bool = false) : Array(String)
        return [text] if room <= 0
        lead = text[0, text.size - text.lstrip.size]
        inner = room - measure.call(lead, px, bold)
        lead, inner = "", room if inner < room // 2
        pieces = [] of String
        words(text.lstrip, inner, px, bold, measure).each do |piece|
          if piece.size > 1 && measure.call(piece, px, bold) > inner
            parts(piece, inner, px, bold, measure).each { |part| pieces << lead + part }
          else
            pieces << lead + piece
          end
        end
        pieces
      end

      # A word wider than `room` in the parts that fit it, each at least
      # one character. The word is walked once, by index: a part is looked
      # for from where the last one ended, in steps that double and then
      # halve, so what is measured for a part is a few times its own
      # length and never the rest of the word.
      private def self.parts(word : String, room : Int32, px : Int32, bold : Bool, measure : Measure) : Array(String)
        chars = word.chars
        found = [] of String
        at = 0
        while at < chars.size
          fits = ->(n : Int32) { measure.call(chars[at, n].join, px, bold) <= room }
          left = chars.size - at
          # `low` characters fit, or it is the one a part always has;
          # `high` is past the end or does not fit.
          low, high = 1, 2
          while high <= left && fits.call(high)
            low, high = high, high * 2
          end
          high = {high, left + 1}.min
          while high - low > 1
            middle = (low + high) // 2
            fits.call(middle) ? (low = middle) : (high = middle)
          end
          found << chars[at, low].join
          at += low
        end
        found
      end

      private def self.words(text : String, room : Int32, px : Int32, bold : Bool, measure : Measure) : Array(String)
        lines = [""]
        text.split(' ').each do |word|
          trial = lines[-1].empty? ? word : "#{lines[-1]} #{word}"
          if measure.call(trial, px, bold) > room && !lines[-1].empty?
            lines << word
          else
            lines[-1] = trial
          end
        end
        lines
      end

      # The title, the lines under it and the yellow band, top to bottom.
      # The gaps are those of the frames when nothing wraps.
      def self.head(input : Input, measure : Measure) : Array(Line)
        room = input.right - input.x
        lines = [Line.new(Kind::Pad, "", gap: 12)]
        wrap(ToAcceptPageFace::TITLE, room, TITLE_PX, measure, bold: true).each { |piece| lines << Line.new(Kind::Title, piece) }
        kind = case input.tone
               in .plain? then Kind::Intro
               in .bad?   then Kind::Warn
               in .faint? then Kind::Faint
               end
        said = input.under.flat_map { |text| wrap(text, room, WORD_PX, measure) }
        said.each { |piece| lines << Line.new(kind, piece) }
        lines << Line.new(Kind::Pad, "", gap: (2 - said.size) * ToAcceptPageFace::WORD_H) if said.size < 2
        banner = input.banner
        return lines << Line.new(Kind::Pad, "", gap: 16) unless banner
        inner = room - 8
        lines << Line.new(Kind::Pad, "", gap: 12)
        lines << Line.new(Kind::BandPad, "", gap: 6)
        wrap(banner, inner, WORD_PX, measure, bold: true).each { |piece| lines << Line.new(Kind::Band, piece) }
        wrap(ToAcceptPageFace::BANNER_READ, inner, WORD_PX, measure).each { |piece| lines << Line.new(Kind::BandMore, piece) }
        lines << Line.new(Kind::BandPad, "", gap: 4)
        lines << Line.new(Kind::Pad, "", gap: 10)
      end

      # The list: a heading over each kind that has texts, each text's row,
      # and under an opened row its lines, then each verb note it reaches,
      # in full, and the line its Not now is on.
      def self.list(input : Input, measure : Measure) : Array(Line)
        lines = [] of Line
        last = nil
        input.items.each_with_index do |item, i|
          if item.guidance != last
            heading = item.guidance ? ToAcceptFace::GUIDANCE : ToAcceptFace::RECIPES
            wrap(heading, input.right - input.x, HEAD_PX, measure).each { |piece| lines << Line.new(Kind::Heading, piece) }
            last = item.guidance
          end
          row(input, item, i, measure, lines)
          next unless item.opened
          item.body.each { |text| wrap(text, text_room(input, 0), TEXT_PX, measure).each { |piece| lines << Line.new(Kind::Text, piece, i) } }
          if item.reads
            wrap(ToAcceptPageFace::READS, text_room(input, 0), TEXT_PX, measure).each { |piece| lines << Line.new(Kind::Reads, piece, i) }
          end
          item.verbs.each do |verb|
            wrap(verb.head, input.right - input.x - TEXT_X - 8, VERB_PX, measure).each { |piece| lines << Line.new(Kind::VerbHead, piece, i) }
            verb.body.each { |text| wrap(text, text_room(input, 1), TEXT_PX, measure).each { |piece| lines << Line.new(Kind::Text, piece, i, 1) } }
          end
          lines << Line.new(Kind::End, "", i)
        end
        lines
      end

      # The room an opened row's line has, at `indent` steps.
      def self.text_room(input : Input, indent : Int32) : Int32
        input.right - (input.x + TEXT_X + indent * VERB_STEP) - 8
      end

      # A row. Its name and what its right side says share a line when
      # both fit, and the line then carries both. Otherwise the name takes
      # as many lines as it needs and the rest goes under it.
      private def self.row(input : Input, item : Item, i : Int32, measure : Measure, lines : Array(Line)) : Nil
        room = input.right - (input.x + ROW_X)
        beside = measure.call(item.title, WORD_PX, false) + 16 + measure.call(item.meta, META_PX, false) <= room
        if beside
          lines << Line.new(Kind::Row, item.title, i, meta: item.meta)
          return
        end
        name = wrap(item.title, room, WORD_PX, measure)
        lines << Line.new(Kind::Row, name.first, i)
        name.skip(1).each { |piece| lines << Line.new(Kind::RowMore, piece, i) }
        wrap(item.meta, room, META_PX, measure).each { |piece| lines << Line.new(Kind::RowMeta, piece, i) }
      end

      # The foot, from the pane's bottom up: the button with what it
      # accepts beside it, or over it when that does not fit; above them a
      # line for what waits elsewhere and one for the rows put off, each
      # as many lines as it needs and never less than one, so the rule is
      # where the frames draw it when nothing wraps.
      def self.foot(input : Input, measure : Measure) : Foot
        x, right = input.x, input.right
        room = {right - x, 0}.max
        put_off, link, link_w, link_beside = put_off_pieces(input, room, measure)
        also = input.also.try { |text| wrap(text, room, META_PX, measure) } || [] of String
        width = room >= 40 ? {BUTTON_W, room}.min : BUTTON_W
        accepts = input.accepts
        over = [] of String
        if accepts && measure.call(accepts, META_PX, false) > right - width - 12 - x
          over = wrap(accepts, room, META_PX, measure)
        end
        upper = {put_off.size + (link && !link_beside ? 1 : 0), 1}.max + {also.size, 1}.max
        height = FOOT_TOP_PAD + upper * FOOT_LINE_H + (over.empty? ? 0 : over.size * FOOT_LINE_H + 4) + BUTTON_H + FOOT_BOTTOM_PAD
        top = input.bottom - height
        words = [] of Placed
        y = top + FOOT_TOP_PAD
        put_off.each_with_index { |piece, n| words << Placed.new(piece, x, y + n * FOOT_LINE_H + 12) }
        show = link.try { |text| Placed.new(text, right - link_w, y + (link_beside ? 0 : put_off.size) * FOOT_LINE_H + 12) }
        y += {put_off.size + (link && !link_beside ? 1 : 0), 1}.max * FOOT_LINE_H
        also.each_with_index { |piece, n| words << Placed.new(piece, x, y + n * FOOT_LINE_H + 12) }
        y += {also.size, 1}.max * FOOT_LINE_H
        over.each_with_index { |piece, n| words << Placed.new(piece, x, y + n * FOOT_LINE_H + 12) }
        y += over.size * FOOT_LINE_H + 4 unless over.empty?
        button = input.button ? {right - width, y, width, BUTTON_H} : nil
        words << Placed.new(accepts, x, y + 20) if accepts && over.empty?
        Foot.new(top, words, show, link_w, button, input.button)
      end

      # The words about the rows put off in their pieces, the Show link,
      # its width, and whether it is on the words' one line.
      private def self.put_off_pieces(input : Input, room : Int32, measure : Measure) : {Array(String), String?, Int32, Bool}
        pair = input.put_off || return({Array(String).new, nil.as(String?), 0, true})
        words, link = pair
        link_w = measure.call(link, META_PX, false)
        beside = measure.call(words, META_PX, false) + 12 + link_w <= room
        {beside ? [words] : wrap(words, room, META_PX, measure), link, link_w, beside}
      end
    end
  end
end
