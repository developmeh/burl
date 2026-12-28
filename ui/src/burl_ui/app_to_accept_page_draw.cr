require "./app_to_accept_page"

module Burl
  module UI
    # The To accept page drawn (REVIEW 3101, frames au-03 to au-07). What
    # is drawn, and where a press lands, is `app_to_accept_page.cr`'s.
    class App
      # The band that warns about texts of an unknown writer, and its ink:
      # one yellow in every theme, as the frames draw it.
      ACCEPT_PAGE_BAND     = Raylib::Color.new(r: 0xFF_u8, g: 0xCC_u8, b: 0x00_u8, a: 255_u8)
      ACCEPT_PAGE_BAND_INK = Raylib::Color.new(r: 0x1A_u8, g: 0x1A_u8, b: 0x1A_u8, a: 255_u8)
      # Behind a row that changed while the list was open.
      ACCEPT_PAGE_CHANGED = Raylib::Color.new(r: 0xFF_u8, g: 0xF0_u8, b: 0xB8_u8, a: 255_u8)

      # The main pane, in place of the note.
      private def draw_to_accept_page : Nil
        accept_page_ask!
        x = body_text_x
        top = virtual_header_top
        updates_text(ToAcceptPageFace::TITLE, x, top + ACCEPT_PAGE_TITLE_DY, 18, Chrome.ink, Fonts::Face::Bold)
        draw_accept_page_head(x, top)
        draw_accept_page_list(x)
        draw_accept_page_foot(x)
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

      # Under the title: what the last press said, or the two lines that
      # say what accepting is; then the yellow band when burl does not know
      # who wrote a text.
      private def draw_accept_page_head(x : Int32, top : Int32) : Nil
        right = accept_page_right
        if said = @accept_page_said
          text = Footer.truncate(said[0], right - x) { |s| measure_text(s, 14) }
          updates_text(text, x, top + ACCEPT_PAGE_INTRO_DY, 14, said[1] ? Chrome.error : Chrome.ink)
        elsif @accept_page.nil?
          updates_text(ToAcceptFace::LOOKING, x, top + ACCEPT_PAGE_INTRO_DY, 14, Chrome.hint)
        elsif accept_page_entries.empty?
          updates_text(ToAcceptFace::EMPTY, x, top + ACCEPT_PAGE_INTRO_DY, 14, Chrome.ink)
        else
          ToAcceptPageFace::INTRO.each_with_index do |line, i|
            text = Footer.truncate(line, right - x) { |s| measure_text(s, 14) }
            updates_text(text, x, top + ACCEPT_PAGE_INTRO_DY + i * 18, 14, Chrome.ink)
          end
        end
        banner = accept_page_banner || return
        band_y = top + ACCEPT_PAGE_BAND_DY
        Raylib.draw_rectangle(x - 4, band_y, right - x + 8, ACCEPT_PAGE_BAND_H, ACCEPT_PAGE_BAND)
        updates_text(banner, x + 6, band_y + 20, 14, ACCEPT_PAGE_BAND_INK, Fonts::Face::Bold)
        updates_text(ToAcceptPageFace::BANNER_READ, x + 6, band_y + 39, 14, ACCEPT_PAGE_BAND_INK)
        record_region("body.to_accept.band", x - 4, band_y, right - x + 8, ACCEPT_PAGE_BAND_H)
      end

      private def draw_accept_page_list(x : Int32) : Nil
        entries = accept_page_entries
        right = accept_page_right
        each_accept_page_line do |line, y|
          entry = line.entry.try { |i| entries[i]? }
          case line.kind
          in .heading?
            updates_text(line.text, x, y + 18, 10, Chrome.hint)
          in .row?
            entry.try { |one| draw_accept_page_row(one, x, y, right) }
          in .text?, .reads?
            draw_accept_page_block(x, y, right, line.height)
            tx = x + ACCEPT_PAGE_TEXT_X + line.indent * ACCEPT_PAGE_VERB_STEP
            updates_text(line.text, tx, y + 14, ACCEPT_PAGE_TEXT_PX, Chrome.ink)
          in .verb_head?
            draw_accept_page_block(x, y, right, line.height)
            text = Footer.truncate(line.text, right - x - ACCEPT_PAGE_TEXT_X - 8) { |s| measure_text(s, 10) }
            updates_text(text, x + ACCEPT_PAGE_TEXT_X, y + 17, 10, Chrome.hint)
          in .end?
            draw_accept_page_block(x, y, right, line.height - 4)
            w = ToAcceptPageFace::NOT_NOW_W
            draw_thin_outline(right - w, y + 2, w, line.height - 6, Palette.link)
            label_w = measure_text(ToAcceptPageFace::NOT_NOW, ACCEPT_PAGE_META_PX)
            updates_text(ToAcceptPageFace::NOT_NOW, right - w + (w - label_w) // 2, y + 15, ACCEPT_PAGE_META_PX, Palette.link)
          end
        end
        draw_accept_page_thumb
      end

      # An opened row's ground: a bar at its left and a lighter band.
      private def draw_accept_page_block(x : Int32, y : Int32, right : Int32, height : Int32) : Nil
        Raylib.draw_rectangle(x + 19, y, right - x - 19, height, cleared_band)
        Raylib.draw_rectangle(x + 19, y, 2, height, Palette.link)
      end

      # A row: its mark, its title, and at the right its size and who wrote
      # it, or that it changed.
      private def draw_accept_page_row(entry : Burl::ToAccept::Entry, x : Int32, y : Int32, right : Int32) : Nil
        key = to_accept_press_of(entry.row)
        changed = @accept_page_changed.has_key?(key)
        Raylib.draw_rectangle(x - 4, y, right - x + 8, ToAcceptPageFace::ROW_H, ACCEPT_PAGE_CHANGED) if changed
        mark = @accept_page_opened.includes?(key) ? ToAcceptPageFace::OPEN_MARK : ToAcceptPageFace::CLOSED_MARK
        updates_text(mark, x + 4, y + 16, 14, changed ? ACCEPT_PAGE_BAND_INK : Chrome.ink)
        meta = changed ? ToAcceptPageFace::CHANGED : ToAcceptPageFace.meta(entry.row, entry.about)
        meta_w = measure_text(meta, ACCEPT_PAGE_META_PX)
        room = right - meta_w - 16 - (x + 24)
        updates_text(Footer.truncate(entry.row.title, room) { |s| measure_text(s, 14) }, x + 24, y + 16, 14, Palette.link)
        updates_text(meta, right - meta_w, y + 16, ACCEPT_PAGE_META_PX, changed ? ACCEPT_PAGE_BAND_INK : Chrome.hint)
      end

      # Where the view is in the list, when the list is longer than its room.
      private def draw_accept_page_thumb : Nil
        total = accept_page_lines.size
        last = accept_page_last_first
        return if last.zero? || total.zero?
        top = accept_page_list_top
        height = accept_page_list_bottom - top
        thumb = Math.max(24, height * (total - last) // total)
        y = top + (height - thumb) * @accept_page_scroll // last
        tx = @body_pane_x + @body_pane_width - 8
        Raylib.draw_rectangle(tx, top, 5, height, RUN_TRACK)
        Raylib.draw_rectangle(tx, y, 5, thumb, RUN_THUMB)
      end

      # The foot: a rule, the rows put off and what waits elsewhere, then
      # what the button accepts, and the button.
      private def draw_accept_page_foot(x : Int32) : Nil
        right = accept_page_right
        foot = content_h - ACCEPT_PAGE_FOOT_H
        Raylib.draw_rectangle(x, foot, right - x, 1, Chrome.rule)
        if put_off = accept_page_put_off
          updates_text(put_off[0], x, foot + 18, ACCEPT_PAGE_META_PX, Chrome.hint)
          updates_text(put_off[1], right - measure_text(put_off[1], ACCEPT_PAGE_META_PX), foot + 18, ACCEPT_PAGE_META_PX, Palette.link)
        end
        accept_page_also.try { |also| updates_text(also, x, foot + 36, ACCEPT_PAGE_META_PX, Chrome.hint) }
        count = accept_page_button_entries.size
        return if count.zero?
        bx, by, bw, bh = accept_page_button_rect
        words = ToAcceptPageFace.accepts(count, accept_page_left_titles)
        updates_text(Footer.truncate(words, bx - 12 - x) { |s| measure_text(s, ACCEPT_PAGE_META_PX) }, x, foot + 62, ACCEPT_PAGE_META_PX, Chrome.hint)
        Raylib.draw_rectangle(bx, by, bw, bh, Palette.link)
        label = ToAcceptPageFace.button(count)
        label_w = measure_text(label, 14, Fonts::Face::Bold)
        updates_text(label, bx + (bw - label_w) // 2, by + 18, 14, Palette.background, Fonts::Face::Bold)
      end

      # --- the manifest ------------------------------------------------------

      # `to_accept_page`: whether the page is up, and its words as it would
      # draw them: each row with what its right side says, the lines of the
      # opened rows, the yellow band, the foot and the button.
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
                accept_page_lines.each { |line| j.string line.text unless line.kind.heading? || line.kind.row? || line.kind.end? } if open
              end
            end
            j.field "put_off", (open && accept_page_put_off.try(&.[0])) || ""
            j.field "also", (open && accept_page_also) || ""
            count = open ? accept_page_button_entries.size : 0
            j.field "accepts", count.zero? ? "" : ToAcceptPageFace.accepts(count, accept_page_left_titles)
            j.field "button", count.zero? ? "" : ToAcceptPageFace.button(count)
          end
        end
      end
    end
  end
end
