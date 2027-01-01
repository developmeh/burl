require "./app_to_accept_page"
require "./to_accept_page_layout"

module Burl
  module UI
    # The To accept page's geometry (REVIEW 3101): the pane and the page's
    # words handed to `ToAcceptPageLayout`, and what a press can land on.
    # Every rectangle is computed, never kept from a draw.
    @[Part("window")]
    class App
      ACCEPT_PAGE_TEXT_PX   = ToAcceptPageLayout::TEXT_PX
      ACCEPT_PAGE_META_PX   = ToAcceptPageLayout::META_PX
      ACCEPT_PAGE_TEXT_X    = ToAcceptPageLayout::TEXT_X
      ACCEPT_PAGE_VERB_STEP = ToAcceptPageLayout::VERB_STEP

      # The page laid out as it reads with a live button, the same with the
      # dim button's words when that was needed, and what both were laid out
      # from. An opened text can be thousands of lines, so they are kept
      # until the list, the words or the pane change; a scroll changes none.
      @accept_page_layout : {UInt64, ToAcceptPageLayout::Layout, ToAcceptPageLayout::Layout?}? = nil
      # The pieces of the yellow band that have been in the pane since the
      # page opened, and the band they are pieces of.
      @accept_page_band_seen = Set(String).new
      @accept_page_band_of : String? = nil
      # The first line of the list drawn, by the wheel.
      @accept_page_scroll = 0
      # Whether the layout last asked for has a live button.
      @accept_page_live = true

      private def accept_page_right : Int32
        @body_pane_x + @body_pane_width - UPDATES_RIGHT
      end

      # The page laid out for the pane as it is. In a pane where the yellow
      # band scrolls with the list, the pieces of the band in the pane are
      # noted here, and until every piece has been in the pane the button
      # is dim and the foot says why in place of what the button accepts.
      private def accept_page_layout : ToAcceptPageLayout::Layout
        x, right, top, bottom = body_text_x, accept_page_right, virtual_header_top, content_h
        under, tone = accept_page_under
        banner, put_off, also = accept_page_banner, accept_page_put_off, accept_page_also
        count = accept_page_button_entries.size
        accepts = count.zero? ? nil : ToAcceptPageFace.accepts(count, accept_page_left_titles)
        button = count.zero? ? nil : ToAcceptPageFace.button(count)
        key = {@accept_page_version, x, right, top, bottom, under, tone, banner, put_off, also, accepts, button,
               @accept_page_changed.keys}.hash
        memo = @accept_page_layout
        memo = nil unless memo && memo[0] == key
        measure = ->(text : String, px : Int32, bold : Bool) do
          measure_text(text, px, bold ? Fonts::Face::Bold : Fonts::Face::Regular)
        end
        plain = memo.try(&.[1]) || begin
          input = ToAcceptPageLayout::Input.new(x, right, top, bottom, under, tone, banner, accept_page_items,
            put_off, also, accepts, button)
          ToAcceptPageLayout.build(input, measure)
        end
        gated = memo.try(&.[2])
        @accept_page_layout = {key, plain, gated}
        if banner != @accept_page_band_of
          @accept_page_band_of = banner
          @accept_page_band_seen.clear
        end
        @accept_page_live = true
        return plain if banner.nil? || button.nil? || plain.head_fixed
        return plain if accept_page_band_noted?(plain, plain)
        gated ||= begin
          input = ToAcceptPageLayout::Input.new(x, right, top, bottom, under, tone, banner, accept_page_items,
            put_off, also, ToAcceptPageFace::BAND_FIRST, button)
          ToAcceptPageLayout.build(input, measure)
        end
        @accept_page_layout = {key, plain, gated}
        return plain if accept_page_band_noted?(gated, plain)
        @accept_page_live = false
        gated
      end

      # Notes the pieces of the yellow band that `shown` has in the pane at
      # this scroll; whether every piece of `whole`'s band has now been in
      # the pane.
      private def accept_page_band_noted?(shown : ToAcceptPageLayout::Layout, whole : ToAcceptPageLayout::Layout) : Bool
        ToAcceptPageLayout.band_shown(shown, @accept_page_scroll).each { |piece| @accept_page_band_seen << piece }
        ToAcceptPageLayout.band(whole).all? { |piece| @accept_page_band_seen.includes?(piece) }
      end

      # Whether the button accepts: always, but in a pane where the yellow
      # band scrolls, and there once every piece of the band has been in
      # the pane.
      def accept_page_band_seen? : Bool
        accept_page_layout
        @accept_page_live
      end

      # A press on the dim button: the page goes to the yellow band.
      private def accept_page_to_band! : Nil
        at = accept_page_layout.lines.index(&.kind.band_pad?) || 0
        @accept_page_scroll = at.clamp(0, accept_page_last_first)
        accept_page_layout
      end

      # The lines under the title: what the last press said, that a read
      # is out, that nothing waits, or what accepting is.
      private def accept_page_under : {Array(String), ToAcceptPageLayout::Tone}
        if said = @accept_page_said
          {[said[0]], said[1] ? ToAcceptPageLayout::Tone::Bad : ToAcceptPageLayout::Tone::Plain}
        elsif @accept_page.nil? && @accept_page_failed
          {[ToAcceptPageFace::UNREAD], ToAcceptPageLayout::Tone::Bad}
        elsif @accept_page.nil?
          {[ToAcceptFace::LOOKING], ToAcceptPageLayout::Tone::Faint}
        elsif accept_page_entries.empty?
          {[ToAcceptFace::EMPTY], ToAcceptPageLayout::Tone::Plain}
        else
          {ToAcceptPageFace::INTRO.to_a, ToAcceptPageLayout::Tone::Plain}
        end
      end

      # The list's texts as the layout takes them: a closed row brings
      # only its name and what its right side says.
      private def accept_page_items : Array(ToAcceptPageLayout::Item)
        accept_page_entries.map do |entry|
          key = to_accept_press_of(entry.row)
          meta = @accept_page_changed.has_key?(key) ? ToAcceptPageFace::CHANGED : ToAcceptPageFace.meta(entry.row, entry.about)
          guidance = entry.row.kind.guidance?
          next ToAcceptPageLayout::Item.new(entry.row.title, meta, guidance) unless @accept_page_opened.includes?(key)
          verbs = entry.verbs.map { |verb| ToAcceptPageLayout::Verb.new(ToAcceptPageFace.verb_head(verb), verb.lines) }
          ToAcceptPageLayout::Item.new(entry.row.title, meta, guidance, true, entry.lines, entry.reads, verbs)
        end
      end

      # What the wheel scrolls: the list, with the head before it in a
      # pane too small for the head to stay.
      private def accept_page_lines : Array(ToAcceptPageFace::Line)
        accept_page_layout.lines
      end

      # The last value the scroll can have: the first line from which the
      # rest fits the room.
      private def accept_page_last_first : Int32
        layout = accept_page_layout
        lines = layout.lines
        room = layout.list_bottom - layout.list_top
        used = 0
        first = lines.size
        (lines.size - 1).downto(0) do |i|
          used += lines[i].height
          break if used > room
          first = i
        end
        {first, {lines.size - 1, 0}.max}.min
      end

      # The list from its top.
      private def accept_page_to_top! : Nil
        @accept_page_scroll = 0
      end

      # A page just opened: the list from its top, and no piece of a band
      # seen.
      private def accept_page_top_unseen! : Nil
        @accept_page_scroll = 0
        @accept_page_band_of = nil
        @accept_page_band_seen.clear
      end

      # The list `lines` further down, or up when negative, within its ends.
      private def accept_page_scroll_by!(lines : Int32) : Nil
        @accept_page_scroll = (@accept_page_scroll + lines).clamp(0, accept_page_last_first)
      end

      private def accept_page_clamp! : Nil
        @accept_page_scroll = @accept_page_scroll.clamp(0, accept_page_last_first)
      end

      # A scripted wheel: the page `lines` down, or at its end.
      def script_accept_page_scroll!(lines : Int32) : Nil
        @accept_page_scroll = lines.clamp(0, accept_page_last_first)
        accept_page_layout
      end

      # The head's lines when it stays, each with its top.
      private def each_accept_page_head_line(& : ToAcceptPageFace::Line, Int32 ->) : Nil
        layout = accept_page_layout
        return unless layout.head_fixed
        y = virtual_header_top
        layout.head.each do |line|
          yield line, y
          y += line.height
        end
      end

      # The scrolled lines on screen, each with its top.
      private def each_accept_page_line(& : ToAcceptPageFace::Line, Int32 ->) : Nil
        layout = accept_page_layout
        lines = layout.lines
        y = layout.list_top
        (@accept_page_scroll...lines.size).each do |i|
          line = lines[i]
          break if y + line.height > layout.list_bottom
          yield line, y
          y += line.height
        end
      end

      # The button's rectangle; empty when no button is drawn.
      private def accept_page_button_rect : Tuple(Int32, Int32, Int32, Int32)
        accept_page_layout.foot.button || {0, 0, 0, 0}
      end

      # Everything a press can land on, where the draw puts it.
      private def accept_page_targets : Array(AcceptPageHit)
        hits = [] of AcceptPageHit
        x = body_text_x
        right = accept_page_right
        entries = accept_page_entries
        each_accept_page_line do |line, y|
          key = line.entry.try { |i| entries[i]?.try { |entry| to_accept_press_of(entry.row) } } || next
          if line.of_row?
            hits << AcceptPageHit.new(AcceptPageTarget::Row, {x - 6, y, right - x + 6, line.height}, key)
          elsif line.kind.end?
            w = ToAcceptPageFace::NOT_NOW_W
            hits << AcceptPageHit.new(AcceptPageTarget::NotNow, {right - w, y + 2, w, ToAcceptPageFace::END_H - 6}, key)
          end
        end
        foot = accept_page_layout.foot
        foot.show_rect.try { |rect| hits << AcceptPageHit.new(AcceptPageTarget::Show, rect) }
        foot.button.try { |rect| hits << AcceptPageHit.new(AcceptPageTarget::Accept, rect) }
        hits
      end
    end
  end
end
