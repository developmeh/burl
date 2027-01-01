require "./author_card"
require "./tree_tooltip"

module Burl
  module UI
    @[Part("window")]
    class App
      # The changes view's author card (plan 411, ID1-NAMES; 1104's "The
      # hover hook in the changes view"): resting the pointer on a changed
      # line's tint shows who wrote it. The source view's gutter tint shows
      # the same card (1097's legend; plan 411 backlog). What the card says is
      # `AuthorCard`'s, and who wrote it is `Attribution.line_author`'s;
      # this file finds the line under the pointer and draws the card.
      #
      # It keeps the tree tooltip's settle rule (burl-coordinator's ruling,
      # 2026-11-01): the same `TreeTooltip::Hover` timer, a second of rest,
      # and a frame whose update did not reach `#tick_author_card` hides
      # it. With nothing hovered it draws nothing, so the changes view is
      # today's frame (1104's AC).
      @author_tip = TreeTooltip::Hover(String).new
      @author_tip_ticked = false
      @author_tip_changed = false

      # `wait:`'s seconds, kept until a frame finds the pinned pointer on a
      # line. A script runs before the first frame, when no row has been
      # drawn yet to find it on.
      @author_tip_waited = 0.0

      # One changed row as `#draw_seen_view_rows` drew it, bar and tint, with
      # the line it draws: the hit-test is held to that row, and a removed
      # row or an unchanged one is never in this list.
      record DrawnSeenRow, stable_id : String, x : Int32, y : Int32, w : Int32, h : Int32 do
        def contains?(px : Int32, py : Int32) : Bool
          px >= x && px < x + w && py >= y && py < y + h
        end
      end

      @drawn_seen_rows = [] of DrawnSeenRow

      # Where the pointer was when the card appeared: the card stays there
      # while the pointer moves along the line, as the tree tooltip does.
      @author_card_anchor_x = 0

      # What the shown line's card says, read when the line or its text
      # changes rather than on every frame, and forgotten when the card
      # hides or the file's rows may have changed (`#forget_author_card!`).
      @author_card_for : {String, String, String?, AuthorCard::Card}? = nil

      # One drawn row of the card: its text, whether it is the bold first
      # line, and its measured width, so the manifest can say it fits.
      record AuthorCardRow, text : String, bold : Bool, w : Int32

      record AuthorCardLayout, stable_id : String, card : AuthorCard::Card, rows : Array(AuthorCardRow),
        x : Int32, y : Int32, w : Int32, h : Int32 do
        def bounds : Tuple(Int32, Int32, Int32, Int32)
          {x, y, w, h}
        end
      end

      @author_card_layout : AuthorCardLayout? = nil

      # The frames' card (j4-merged-card): text 8 px in, lines 16 px apart,
      # 6 px of padding above and below, at least 300 px wide, and its top
      # 6 px under the hovered row.
      AUTHOR_CARD_TITLE_SIZE =  14
      AUTHOR_CARD_LINE_SIZE  =  12
      AUTHOR_CARD_LINE_H     =  16
      AUTHOR_CARD_PAD_X      =   8
      AUTHOR_CARD_PAD_Y      =   6
      AUTHOR_CARD_GAP        =   6
      AUTHOR_CARD_MIN_W      = 300

      private def note_seen_row_drawn(stable_id : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        @drawn_seen_rows << DrawnSeenRow.new(stable_id, x, y, w, h)
      end

      private def forget_seen_rows_drawn! : Nil
        @drawn_seen_rows.clear
      end

      # The line whose card the pointer at (`mx`, `my`) asks for: on a
      # changed line's tint, last frame, in the changes view. Not under plan
      # 369's '← Updates', which floats over a first line and is hit-tested
      # first (burl-coordinator, 2026-11-06).
      private def author_card_line_at(mx : Int32, my : Int32) : String?
        return nil unless author_card_view?
        return nil unless @panes.body.contains?(mx, my)
        return nil if updates_back_at?(mx, my)
        @drawn_seen_rows.find(&.contains?(mx, my)).try(&.stable_id)
      end

      # `pointer:x:y`'s pin, else the real pointer while it is inside the
      # window (`#cursor_in_window?` says why that check is needed).
      private def author_card_pointer : {Int32, Int32}?
        if pinned = @body_pointer_pinned
          pinned
        elsif cursor_in_window?
          {Raylib.get_mouse_x, Raylib.get_mouse_y}
        end
      end

      # Called by `#update_tree` beside `#tick_tree_tooltip`.
      private def tick_author_card : Nil
        pointer = author_card_pointer
        line = pointer.try { |(x, y)| author_card_line_at(x, y) }
        dismiss = !line.nil? && tree_tooltip_dismissed?
        before = @author_tip.shown
        @author_tip_changed = @author_tip.tick(line, frame_seconds, dismiss)
        if line && @author_tip_waited > 0
          @author_tip_changed = @author_tip.tick(line, @author_tip_waited, false) || @author_tip_changed
          @author_tip_waited = 0.0
        end
        @author_card_anchor_x = pointer.not_nil![0] if @author_tip.shown && @author_tip.shown != before
        @author_tip_ticked = true
      end

      private def settle_author_card : Nil
        @author_tip_changed = @author_tip.tick(nil, 0.0, false) unless @author_tip_ticked
        @author_tip_ticked = false
        forget_author_card! unless @author_tip.shown
      end

      # Forgets what the card read, so the next one reads the rows again
      # (burl-support's F4: a drain that brings a newer row for the same
      # text left the card naming the old writer). Called when the card
      # hides, by `#refresh_seen!` after a write of this session's, and by
      # `#adopt_external_change_work!` for any other.
      def forget_author_card! : Nil
        @author_card_for = nil
        @author_card_source_block = nil
      end

      private def wait_author_card(seconds : Float64) : Nil
        @author_tip_waited += seconds if @body_pointer_pinned
      end

      private def author_card_repaint_hint? : Bool
        @author_tip_changed
      end

      # Where a card can be asked for: the changes view, and the source
      # view of a note whose lines are marked, on a tinted line's gutter
      # (1097's legend for j4-changes-view-authors: *"hovering a tinted
      # line there shows the same card"*; plan 411 backlog). The source
      # view's rows are the tints `#draw_seen_tint` drew.
      private def author_card_view? : Bool
        changes_view? || (editing_body? && seen_line_marks?)
      end

      # The stored line the card reads. The changes view laid its lines
      # out from the stored blocks (`@seen_view_blocks`); the source view
      # draws the editor's buffer, so the card reads the stored line, as
      # the changes view does, looked up once per line shown and
      # forgotten with the card's memo.
      @author_card_source_block : Burl::Blocks::Block? = nil

      private def author_card_block(stable_id : String) : Burl::Blocks::Block?
        return @seen_view_blocks[stable_id]? if changes_view?
        if (held = @author_card_source_block) && held.stable_id == stable_id
          return held
        end
        found = @body_note_id.try { |id| @notes.blocks.of(id).find(&.stable_id.==(stable_id)) }
        @author_card_source_block = found
      end

      # What the shown line's card says, for its text as it reads now.
      private def author_card_for(stable_id : String) : AuthorCard::Card?
        return nil unless block = author_card_block(stable_id)
        if (memo = @author_card_for) && memo[0] == stable_id && memo[1] == block.text && memo[2] == block.rich_spans
          return memo[3]
        end
        card = AuthorCard.card(Attribution.line_author(@db.db, stable_id, block.text, block.rich_spans))
        @author_card_for = {stable_id, block.text, block.rich_spans, card}
        card
      end

      # Lays the card out against this frame's drawn rows, or records none:
      # nothing is shown, or the line is no longer drawn. Under the row the
      # pointer is on (a wrapped line has several), or the line's first.
      private def lay_out_author_card! : AuthorCardLayout?
        @author_card_layout = author_card_layout_for
      end

      private def author_card_layout_for : AuthorCardLayout?
        return nil unless author_card_view?
        return nil unless id = @author_tip.shown
        rows = @drawn_seen_rows.select { |r| r.stable_id == id }
        return nil if rows.empty?
        return nil unless card = author_card_for(id)
        py = author_card_pointer.try(&.[1])
        row = rows.find { |r| py && py >= r.y && py < r.y + r.h } || rows.first
        max_w = {TreeTooltip.max_text_width(@window_w), @body_pane_width - 4 - 2 * AUTHOR_CARD_PAD_X}.min
        rows = author_card_rows(card, {max_w, 1}.max, {(content_h - 4 - 2 * AUTHOR_CARD_PAD_Y) // AUTHOR_CARD_LINE_H, 1}.max)
        text_w = rows.max_of(&.w)
        right = @body_pane_x + @body_pane_width
        w = {text_w + 2 * AUTHOR_CARD_PAD_X, AUTHOR_CARD_MIN_W}.max.clamp(1, {@body_pane_width - 4, 1}.max)
        h = 2 * AUTHOR_CARD_PAD_Y + AUTHOR_CARD_LINE_H * rows.size
        x = @author_card_anchor_x.clamp(@body_pane_x + 2, {right - w - 2, @body_pane_x + 2}.max)
        y = row.y + row.h + AUTHOR_CARD_GAP
        y = row.y - AUTHOR_CARD_GAP - h if y + h > content_h - 2
        AuthorCardLayout.new(id, card, rows, x, y.clamp(2, {content_h - 2 - h, 2}.max), w, h)
      end

      # The card's rows: each line wrapped to `max_w` as the tree tooltip
      # wraps a title (Paul, 2026-11-06: *"Wrap the text"*), at most
      # `budget` rows in all, so the card fits above the footer; the last
      # row that fits ends in "..." when a line is cut, except that an
      # import card keeps the copy's short id (`AuthorCard.rows`).
      private def author_card_rows(card : AuthorCard::Card, max_w : Int32, budget : Int32) : Array(AuthorCardRow)
        measure = ->(s : String, bold : Bool) { measure_text(s, author_card_size(bold), author_card_face(bold)) }
        AuthorCard.rows(card, max_w, budget) { |s, bold| measure.call(s, bold) }.map do |(text, bold)|
          AuthorCardRow.new(text, bold, measure.call(text, bold))
        end
      end

      private def author_card_size(bold : Bool) : Int32
        bold ? AUTHOR_CARD_TITLE_SIZE : AUTHOR_CARD_LINE_SIZE
      end

      private def author_card_face(bold : Bool) : Fonts::Face
        bold ? Fonts::Face::Bold : Fonts::Face::Regular
      end

      # In the tree tooltip's colours: the page fill and the border outline.
      private def draw_author_card : Nil
        return unless tip = lay_out_author_card!
        Raylib.draw_rectangle(tip.x, tip.y, tip.w, tip.h, Palette.background)
        draw_thin_outline(tip.x, tip.y, tip.w, tip.h, Chrome.border)
        each_kit_surface_region(kit_surface(HostSurface::Id::AuthorCard),
          RaylibCompose::Rect.new(tip.x, tip.y, tip.w, tip.h)) { |name, rx, ry, rw, rh| record_region(name, rx, ry, rw, rh) }
        record_thin_outline("body.author_card.border", tip.x, tip.y, tip.w, tip.h)
        ink = author_card_ink(tip.card.tone)
        detail_ink = author_card_ink(tip.card.detail_tone || tip.card.tone)
        tip.rows.each_with_index do |row, k|
          draw_text(row.text, tip.x + AUTHOR_CARD_PAD_X, tip.y + AUTHOR_CARD_PAD_Y + k * AUTHOR_CARD_LINE_H,
            author_card_size(row.bold), row.bold ? ink : detail_ink, author_card_face(row.bold))
        end
      end

      # Amber is the remark ink, the one amber burl draws with; grey is
      # `Palette.muted`, as a disabled row's. Green is the changes view's
      # one green, `Palette.seen_added`.
      private def author_card_ink(tone : AuthorCard::Tone) : Raylib::Color
        case tone
        in .ink?   then Palette.text
        in .green? then Palette.seen_added
        in .amber? then Palette.remark
        in .grey?  then Palette.muted
        end
      end

      # The `attribute-all:<client>:<author>:<host>[:<copy id>[:theirs]]`
      # script step: every attribution row the script's writes recorded,
      # rewritten as that writer's, so a render scenario can show each card.
      # The script's own writes are burl-ui's, and a scenario cannot run
      # burl-mcp or a drain. `none` deletes the rows instead, as before
      # ID1-NAMES. `import` also gives each write the `imports` row a drain
      # keys it by, and `theirs` each line the resolved conflict row
      # "Theirs" leaves (`Conflicts#write_line!`).
      #
      # On the app's own connection, as a seed is, so no external change
      # fires; and before the first frame, so no card has been read yet.
      def script_attribute_all!(spec : String) : Nil
        flush_body!
        conn = @db.db
        if spec == "none"
          conn.exec("DELETE FROM line_attributions")
          conn.exec("DELETE FROM attribution_writes")
          return
        end
        client, author, host, copy, theirs = (spec.split(':') + [""] * 5).first(5)
        conn.exec("UPDATE attribution_writes SET client = ?, author = ?, host = ?", client, author, host)
        return unless client == "import"
        conn.exec(<<-SQL, copy.presence)
          INSERT OR IGNORE INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root)
          SELECT write_id, 'copy', ?, x'01', x'02', x'03' FROM attribution_writes
          SQL
        return unless theirs == "theirs"
        conn.exec(<<-SQL)
          INSERT OR IGNORE INTO merge_conflicts (import_id, note_stable_id, block_stable_id, theirs_hash, resolved_at, resolution)
          SELECT l.write_id, n.stable_id, l.line_stable_id, x'09', '2026-11-06T10:00:00.000Z', 'theirs'
          FROM line_attributions l JOIN blocks b ON b.stable_id = l.line_stable_id JOIN notes n ON n.id = b.note_id
          SQL
      end

      # The `attribute-alias:<name>:<host>:<hhmm>` script step (ID1-ALIAS-2): the
      # script's writes, rewritten as burl-mcp `--as <name>`'s and then signed
      # for real: the alias key is minted, this machine's root certifies it
      # (through the key file a fixture holds, as no agent reaches the app), and
      # each write is signed by the alias, so a card reads it as proven and
      # the Identity dialog lists the alias. `attribute-all:` cannot do this:
      # it rewrites a row that a signature covers. The certificate's time is
      # pinned to `<hhmm>` on 2026-11-22 so a frame can draw it. Needs identity
      # on for the file, which a scenario's `.identity` fixture gives it.
      def script_attribute_alias!(spec : String) : Nil
        flush_body!
        name, host, hhmm = (spec.split(':') + [""] * 3).first(3)
        store = Attribution.identity || raise "attribute-alias: no identity store, so there is nothing to certify with"
        @db.db.using_connection do |conn|
          conn.exec("UPDATE attribution_writes SET client = 'mcp', author = ?, host = ?, key_fingerprint = NULL, signature = NULL WHERE client <> 'mcp'", name, host)
          signer = Burl::Identity::Alias.prepare!(conn, store, Attribution.file_of(conn), name) ||
                   raise "attribute-alias: identity is off for this file"
          fingerprint = signer.root.fingerprint
          conn.query_all("SELECT write_id FROM attribution_writes WHERE client = 'mcp' AND author = ?", name, as: String).each do |write_id|
            rows = conn.query_all("SELECT line_stable_id, content_hash, seq FROM line_attributions WHERE write_id = ?",
              write_id, as: {String, Bytes, Int64})
            signature = signer.sign(Attribution.statement(write_id, name, "mcp", host, fingerprint, rows))
            conn.exec("UPDATE attribution_writes SET key_fingerprint = ?, signature = ? WHERE write_id = ?",
              fingerprint, signature, write_id)
          end
          conn.exec("UPDATE alias_certificates SET created_at = ? WHERE alias_name = ?",
            "2026-11-22T#{hhmm[0, 2]}:#{hhmm[2, 2]}:00.000Z", name)
        end
      end

      # The `attribute-last:<n>:<hhmm>:<client>:<author>:<host>` script step
      # (plan 369 slice 4): the last `n` writes the script made, re-timed to
      # that time on 2026-11-22 and, unless `<client>` is `keep`, rewritten as
      # that writer's, so one note can have several writers in a known order.
      # `none` in place of the client deletes those writes' rows instead, as
      # a line written before burl recorded writers has none. A write is one
      # `attribution_writes` row, in the order the script made them.
      def script_attribute_last!(spec : String) : Nil
        # No flush: a write the script made is already on disk, and flushing the
        # open note would move its time past a note created after it.
        count, hhmm, client, author, host = (spec.split(':') + [""] * 5).first(5)
        conn = @db.db
        last = "SELECT write_id FROM attribution_writes ORDER BY rowid DESC LIMIT #{count.to_i}"
        if client == "none"
          conn.exec("DELETE FROM line_attributions WHERE write_id IN (#{last})")
          conn.exec("DELETE FROM attribution_writes WHERE write_id IN (#{last})")
          return
        end
        at = "2026-11-22T#{hhmm[0, 2]}:#{hhmm[2, 2]}:00.000Z"
        conn.exec("UPDATE attribution_writes SET at = ? WHERE write_id IN (#{last})", at)
        return if client == "keep"
        conn.exec("UPDATE attribution_writes SET client = ?, author = ?, host = ? WHERE write_id IN (#{last})",
          client, author, host)
      end

      # The manifest's `author_card`: null, or the card this frame drew, so a
      # render rule can assert its text and its tone. `rows` are the rows
      # drawn, each with where its text starts and its measured width.
      private def write_author_card_manifest(j : JSON::Builder) : Nil
        j.field "author_card" do
          if tip = @author_card_layout
            j.object do
              j.field "line", tip.stable_id
              j.field "tone", tip.card.tone.to_s.downcase
              tip.card.detail_tone.try { |detail| j.field "detail_tone", detail.to_s.downcase }
              card_lines = tip.card.lines
              j.field "lines" { j.array { card_lines.each { |l| j.string l } } }
              j.field "bbox" { j.array { tip.bounds.each { |v| j.number v } } }
              j.field "rows" do
                j.array do
                  tip.rows.each do |row|
                    j.object do
                      j.field "text", row.text
                      j.field "x", tip.x + AUTHOR_CARD_PAD_X
                      j.field "w", row.w
                    end
                  end
                end
              end
            end
          else
            j.null
          end
        end
      end
    end
  end
end
