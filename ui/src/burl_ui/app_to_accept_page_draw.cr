require "./app_to_accept_page"
require "./app_to_accept_page_layout"

module Burl
  module UI
    # The To accept page drawn (REVIEW 3101, frames au-03 to au-07). Where
    # each word goes is `ToAcceptPageLayout`'s, and where a press lands is
    # `app_to_accept_page_layout.cr`'s.
    @[Part("window")]
    class App
      # The band that warns about texts of an unknown writer, and its ink:
      # one yellow in every theme, as the frames draw it.
      ACCEPT_PAGE_BAND     = Raylib::Color.new(r: 0xFF_u8, g: 0xCC_u8, b: 0x00_u8, a: 255_u8)
      ACCEPT_PAGE_BAND_INK = Raylib::Color.new(r: 0x1A_u8, g: 0x1A_u8, b: 0x1A_u8, a: 255_u8)
      # Behind a row that changed while the list was open.
      ACCEPT_PAGE_CHANGED = Raylib::Color.new(r: 0xFF_u8, g: 0xF0_u8, b: 0xB8_u8, a: 255_u8)

      # The main pane, in place of the note: the head when it stays, the
      # scrolled lines, then the foot.
      private def draw_to_accept_page : Nil
        accept_page_ask!
        x = body_text_x
        right = accept_page_right
        entries = accept_page_entries
        band = [] of Int32
        each_accept_page_head_line { |line, y| draw_accept_page_line(line, y, x, right, entries, band) }
        each_accept_page_line { |line, y| draw_accept_page_line(line, y, x, right, entries, band) }
        record_region("body.to_accept.band", x - 4, band.min, right - x + 8, band.max - band.min) unless band.empty?
        draw_accept_page_thumb
        draw_accept_page_foot(x, right)
        accept_page_targets.each do |hit|
          name = case hit.target
                 in .row?     then "body.to_accept.row"
                 in .not_now? then "body.to_accept.not_now"
                 in .show?    then "body.to_accept.show"
                 in .accept?  then "body.to_accept.accept"
                 end
          record_region(name, *hit.rect)
        end
      end

      # One line of the page at `y`. `band` collects the tops and bottoms
      # of the yellow band's lines, for its region.
      private def draw_accept_page_line(line : ToAcceptPageFace::Line, y : Int32, x : Int32, right : Int32,
                                        entries : Array(Burl::ToAccept::Entry), band : Array(Int32)) : Nil
        case line.kind
        in .pad?
          nil
        in .title?
          updates_text(line.text, x, y + 16, ToAcceptPageLayout::TITLE_PX, Chrome.ink, Fonts::Face::Bold)
        in .intro?
          updates_text(line.text, x, y + 16, ToAcceptPageLayout::WORD_PX, Chrome.ink)
        in .warn?
          updates_text(line.text, x, y + 16, ToAcceptPageLayout::WORD_PX, Chrome.error)
        in .faint?
          updates_text(line.text, x, y + 16, ToAcceptPageLayout::WORD_PX, Chrome.hint)
        in .band_pad?, .band?, .band_more?
          Raylib.draw_rectangle(x - 4, y, right - x + 8, line.height, ACCEPT_PAGE_BAND)
          band << y << y + line.height
          face = line.kind.band? ? Fonts::Face::Bold : Fonts::Face::Regular
          updates_text(line.text, x + 6, y + 14, ToAcceptPageLayout::WORD_PX, ACCEPT_PAGE_BAND_INK, face) unless line.kind.band_pad?
        in .heading?
          updates_text(line.text, x, y + 18, 10, Chrome.hint)
        in .row?, .row_more?, .row_meta?
          line.entry.try { |i| entries[i]? }.try { |entry| draw_accept_page_row(entry, line, x, y, right) }
        in .text?, .reads?
          draw_accept_page_block(x, y, right, line.height)
          tx = x + ACCEPT_PAGE_TEXT_X + line.indent * ACCEPT_PAGE_VERB_STEP
          updates_text(line.text, tx, y + 14, ACCEPT_PAGE_TEXT_PX, Chrome.ink)
        in .verb_head?
          draw_accept_page_block(x, y, right, line.height)
          updates_text(line.text, x + ACCEPT_PAGE_TEXT_X, y + 17, ToAcceptPageLayout::VERB_PX, Chrome.hint)
        in .end?
          draw_accept_page_block(x, y, right, line.height - 4)
          w = ToAcceptPageFace::NOT_NOW_W
          draw_thin_outline(right - w, y + 2, w, line.height - 6, Palette.link)
          label_w = measure_text(ToAcceptPageFace::NOT_NOW, ACCEPT_PAGE_META_PX)
          updates_text(ToAcceptPageFace::NOT_NOW, right - w + (w - label_w) // 2, y + 15, ACCEPT_PAGE_META_PX, Palette.link)
        end
      end

      # An opened row's ground: a bar at its left and a lighter band.
      private def draw_accept_page_block(x : Int32, y : Int32, right : Int32, height : Int32) : Nil
        Raylib.draw_rectangle(x + 19, y, right - x - 19, height, cleared_band)
        Raylib.draw_rectangle(x + 19, y, 2, height, Palette.link)
      end

      # A line of a row: on its first, its mark and its name, with its size
      # and who wrote it, or that it changed, at the right when the line
      # carries that; then the name going on, and the right side's words
      # under it.
      private def draw_accept_page_row(entry : Burl::ToAccept::Entry, line : ToAcceptPageFace::Line,
                                       x : Int32, y : Int32, right : Int32) : Nil
        key = to_accept_press_of(entry.row)
        changed = @accept_page_changed.has_key?(key)
        Raylib.draw_rectangle(x - 4, y, right - x + 8, line.height, ACCEPT_PAGE_CHANGED) if changed
        faint = changed ? ACCEPT_PAGE_BAND_INK : Chrome.hint
        tx = x + ToAcceptPageLayout::ROW_X
        case line.kind
        when .row?
          mark = @accept_page_opened.includes?(key) ? ToAcceptPageFace::OPEN_MARK : ToAcceptPageFace::CLOSED_MARK
          updates_text(mark, x + 4, y + 16, 14, changed ? ACCEPT_PAGE_BAND_INK : Chrome.ink)
          updates_text(line.text, tx, y + 16, ToAcceptPageLayout::WORD_PX, Palette.link)
          unless line.meta.empty?
            updates_text(line.meta, right - measure_text(line.meta, ACCEPT_PAGE_META_PX), y + 16, ACCEPT_PAGE_META_PX, faint)
          end
        when .row_more?
          updates_text(line.text, tx, y + 14, ToAcceptPageLayout::WORD_PX, Palette.link)
        else
          updates_text(line.text, tx, y + 14, ACCEPT_PAGE_META_PX, faint)
        end
      end

      # Where the view is in the lines, when they are longer than their room.
      private def draw_accept_page_thumb : Nil
        layout = accept_page_layout
        total = layout.lines.size
        last = accept_page_last_first
        return if last.zero? || total.zero?
        top = layout.list_top
        height = layout.list_bottom - top
        thumb = Math.max(24, height * (total - last) // total)
        y = top + (height - thumb) * @accept_page_scroll // last
        tx = @body_pane_x + @body_pane_width - 8
        Raylib.draw_rectangle(tx, top, 5, height, RUN_TRACK)
        Raylib.draw_rectangle(tx, y, 5, thumb, RUN_THUMB)
      end

      # The foot: a rule, the rows put off and what waits elsewhere, then
      # what the button accepts, and the button.
      private def draw_accept_page_foot(x : Int32, right : Int32) : Nil
        foot = accept_page_layout.foot
        Raylib.draw_rectangle(x, foot.top, right - x, 1, Chrome.rule)
        foot.words.each { |piece| updates_text(piece.text, piece.x, piece.baseline, ACCEPT_PAGE_META_PX, Chrome.hint) }
        foot.show.try { |link| updates_text(link.text, link.x, link.baseline, ACCEPT_PAGE_META_PX, Palette.link) }
        rect = foot.button || return
        label = foot.label || return
        bx, by, bw, bh = rect
        # Dim until the yellow band has been in the pane.
        Raylib.draw_rectangle(bx, by, bw, bh, accept_page_band_seen? ? Palette.link : Chrome.hint)
        label_w = measure_text(label, 14, Fonts::Face::Bold)
        updates_text(label, bx + (bw - label_w) // 2, by + 18, 14, Palette.background, Fonts::Face::Bold)
      end

      # --- the manifest ------------------------------------------------------

      # `to_accept_page`: whether the page is up, and its words as it would
      # draw them: each row with what its right side says, the lines of the
      # opened rows, the yellow band, the foot and the button; then the
      # head, the rows and the foot in the pieces the pane breaks them into,
      # whether the head stays above the list, and where the button is.
      private def manifest_to_accept_page(j : JSON::Builder) : Nil
        open = @accept_page_open
        entries = open ? accept_page_entries : [] of Burl::ToAccept::Entry
        j.field "to_accept_page" do
          j.object do
            j.field "open", open
            j.field "looking", open && accept_page_looking?
            j.field "said", (open && @accept_page_said.try(&.[0])) || ""
            j.field "banner", (open && accept_page_banner) || ""
            j.field "rows" do
              j.array do
                entries.each do |entry|
                  changed = @accept_page_changed.has_key?(to_accept_press_of(entry.row))
                  j.string "#{entry.row.title} | #{changed ? ToAcceptPageFace::CHANGED : ToAcceptPageFace.meta(entry.row, entry.about)}"
                end
              end
            end
            j.field "text" do
              j.array do
                accept_page_lines.each { |line| j.string line.text if line.kind.text? || line.kind.reads? || line.kind.verb_head? } if open
              end
            end
            layout = open ? accept_page_layout : nil
            j.field "head_stays", layout.try(&.head_fixed) || false
            j.field "head" do
              j.array { layout.try(&.head.each { |line| j.string line.text unless line.text.empty? }) }
            end
            j.field "row_lines" do
              j.array { layout.try(&.list.each { |line| j.string line.meta.empty? ? line.text : "#{line.text} | #{line.meta}" if line.of_row? }) }
            end
            j.field "foot" do
              j.array { layout.try(&.foot.words.each { |piece| j.string piece.text }) }
            end
            j.field "button_live", !layout.nil? && !layout.foot.button.nil? && accept_page_band_seen?
            j.field "button_at" do
              j.array { layout.try(&.foot.button).try { |rect| rect.each { |n| j.number n } } }
            end
            j.field "put_off", (open && accept_page_put_off.try(&.[0])) || ""
            j.field "also", (open && accept_page_also) || ""
            count = open ? accept_page_button_entries.size : 0
            words = accept_page_band_seen? ? ToAcceptPageFace.accepts(count, accept_page_left_titles) : ToAcceptPageFace::BAND_FIRST
            j.field "accepts", count.zero? ? "" : words
            j.field "button", count.zero? ? "" : ToAcceptPageFace.button(count)
          end
        end
      end

      # --- the pages that fill the pane ----------------------------------------
      #
      # The To accept page and the Updates view each take the whole note
      # pane. These three ask both, the To accept page first where a press
      # or a draw could be either's; only one is shown at a time.

      # Esc, for whichever page is shown. True when one closed.
      def pane_page_escape! : Bool
        updates_escape! || accept_page_escape!
      end

      # A press, for whichever page is shown. True when one took it.
      def pane_page_press!(px : Int32, py : Int32) : Bool
        accept_page_press_at!(px, py) || updates_press!(px, py)
      end

      # Draws the page that is shown. True when one was drawn.
      private def draw_pane_page? : Bool
        if to_accept_page_shown?
          draw_to_accept_page
        elsif updates_shown?
          draw_updates_view
        else
          return false
        end
        true
      end
    end
  end
end
