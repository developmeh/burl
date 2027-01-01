require "raylib-cr/raygui"
require "./app"
require "./footer"
require "./merge_preview_fit"
require "./app_merge_trust_seen"

module Burl
  module UI
    # The merge dialog CLAUDE.md has described for months and the app has
    # never had (#434, #149).
    #
    # ## What it is for
    #
    # `Database#import_report` was written for #149 so "the UI and the
    # MCP server" could ask what a drain *would* do before one happened.
    # The CLI previews (`burl-backend pull` prints a report and stops,
    # ADR-0034 SS11) and so does the MCP server (`burl_merge_report`).
    # `ui/` never called it: `App#import_copy!` went straight to
    # `Database#import_from!`, so the one surface where a **click** lands
    # a merge into the file somebody is editing was the only one that
    # applied without showing anything first.
    #
    # ## Why a mode rather than a confirmation
    #
    # A drain is not a yes/no question. It creates, deletes, renames and
    # reparents notes, it can queue conflicts a person then has to
    # answer, and since #430 it names the base it chose -- which is the
    # fact that makes the rest of the report checkable, and the fact a
    # bare "Import this copy?" throws away. So this is a panel that shows
    # the report and has an Apply button, on `Mode::Serve`'s shape: a
    # fixed centred overlay, Escape and click-away both leave, and every
    # control has a named action behind it so a script can reach it.
    #
    # ## What Apply does about the gap between preview and result
    #
    # `Import.apply!` re-prepares from the live database rather than
    # replaying a plan, so a write that lands between the preview and
    # the click cannot be applied from a stale plan -- but it *can* make
    # the applied result differ from the report shown. This says so when
    # it happens. `Import::Result` carries `nothing_to_do`,
    # `reorders_declined` and, since #450, the note, line, attachment and
    # conflict counts `Import::Report` showed, described the same way. A
    # drain already consumed elsewhere says so; counts that differ are
    # named, the drain's and then the preview's (`#divergence_note`);
    # and a declined reorder is said after Apply however the preview
    # counted it (#376).
    @[Part("window")]
    class App
      # 440, not 520: in an 800x450 window a 520-wide panel spans
      # x 340..860 and the CONTEXT column starts at 830, so it overlapped
      # and the column drew over it. Found by driving the real binary for
      # #434b; the goldens here ask for 1000x700 (the ink-ratio floor,
      # #241) where 520 stops at 760 and never reaches the column, so no
      # scenario could have shown it. `SERVE_PANEL_MAX_W` is 440 and has
      # never hit this.
      MERGE_PREVIEW_MAX_W    = 440
      MERGE_PREVIEW_MAX_H    = 260
      MERGE_PREVIEW_MARGIN   =  16
      MERGE_PREVIEW_PAD      =  10
      MERGE_PREVIEW_TITLE_H  =  26
      MERGE_PREVIEW_LINE_H   =  18
      MERGE_PREVIEW_BUTTON_H =  28
      # A decoration row's indent under its head (frame
      # `forkdecor-preview-both-changed.svg`, plan 1857 FORKDECOR).
      MERGE_PREVIEW_INDENT = 12
      # A blank row in the manifest's list of the rows drawn.
      MERGE_PREVIEW_BLANK = "(blank)"

      private def merge_preview_border_color : Raylib::Color
        Chrome.border
      end

      # The report this panel is showing, and the file it is about. Both
      # nil except in `Mode::MergePreview` -- set together by
      # `#preview_copy!` and cleared together on the way out, because a
      # report without its path cannot be applied and a path without its
      # report has nothing to show.
      @merge_preview : Burl::Import::Report? = nil
      @merge_preview_path : String? = nil
      # Where a pulled file came from (ADR-0055), handed to the drain for
      # the shortcuts it carries. Nil for a copy picked in the browser.
      @merge_preview_origin : String? = nil

      # What the pull that fetched the copy says about the computer it came
      # from, on the line under the file's name (`App#pull_new_key_line`).
      @merge_preview_met : String? = nil
      # Whether the previewed copy's record was rebuilt for the preview, on the
      # person's say (plan 2542; `app_import_unsigned.cr`). Apply says it again.
      @merge_preview_rebuild : Bool = false

      # What the apply had to say beyond the counts: a divergence from
      # the preview, or a refusal. Drawn in the panel it belongs to
      # rather than the footer, on `@serve_error`'s own reasoning -- the
      # place a person is looking when the thing happens.
      @merge_preview_note : String? = nil
      # What the rows list and the count line last drew, as text: the rows
      # after the fit, a blank row as `MERGE_PREVIEW_BLANK`, and the count
      # line after its wrap. The manifest reports them, so a render rule
      # can hold a frame to its heading, its blank row and its "... and N
      # more" (plan 280, PREVIEWGAPS).
      @merge_preview_shown : Array(String) = [] of String
      @merge_preview_count : Array(String) = [] of String

      def merge_preview_bounds : Tuple(Int32, Int32, Int32, Int32)
        w = {MERGE_PREVIEW_MAX_W, @window_w - 2 * MERGE_PREVIEW_MARGIN}.min
        h = {MERGE_PREVIEW_MAX_H, content_h - 2 * MERGE_PREVIEW_MARGIN}.min
        {(@window_w - w) // 2, (content_h - h) // 2, w, h}
      end

      private def in_merge_preview?(px : Int32, py : Int32) : Bool
        x, y, w, h = merge_preview_bounds
        px >= x && px < x + w && py >= y && py < y + h
      end

      # Ask what draining `path` would do, and show it.
      #
      # Replaces the straight-to-`import_from!` call this method used to
      # be. `nothing_to_do` and a `Refused` are both still answered by
      # leaving the browser open and picking a different file out of the
      # list already on screen, but they are not the same *kind* of
      # answer any more (#453): a `Refused` is left to the caller's
      # rescue and drawn as the error it is, while `nothing_to_do` is a
      # successful import that moved nothing -- drawn as a notice, in
      # `@browse_notice` rather than `@browse_error`, on the same
      # reasoning `#browse_hint_error?`'s own comment states. Reported
      # twice as "the feature is broken" when the only thing actually
      # wrong was the colour it was drawn in.
      def preview_copy!(path : String, origin : String? = nil, rebuild : Bool = false, met : String? = nil) : Nil
        flush_body! if @body_autosaver.dirty?
        report, rebuilt = rebuild ? @db.import_report_rebuilt(path) : {@db.import_report(path), false}

        if report.nothing_to_do
          # REVIEW 3080: the trust line is said here too; with nothing to do
          # it is only ever "not asked".
          @browse_notice = [met, report.detail || "import successful, no changes", report.trust_line].compact.join(" ")
          return
        end

        @merge_preview = report
        @merge_preview_path = path
        @merge_preview_origin = origin
        @merge_preview_met = met
        @merge_preview_rebuild = rebuilt
        @merge_preview_note = nil
        # A new preview: no trust row of it is drawn yet.
        merge_trust_take(path)
        close_file_browser!
        @mode = Mode::MergePreview
      end

      # Apply the previewed drain: the button's action. While changes wait or
      # another process holds the lock, it waits in the queue behind them
      # (`app_queue_import.cr`), and the preview closes.
      def apply_merge_preview! : Nil
        path = @merge_preview_path || return
        previewed = @merge_preview || return
        title = merge_preview_title(previewed)
        request = QueuedImport.new(path, @merge_preview_origin, @merge_preview_rebuild, title)
        if queue_import!(request, previewed)
          @actions["escape"].call
          return
        end
        # Where you were, taken before the merge writes anything: the note,
        # the tree's expansion and the caret (N3, note 1523).
        place = merge_place
        # What the window drew of the copy's trust changes, taken before it closes.
        seen = merge_trust_take(path)
        result = merge_copy!(request)
        copy_merged!(path, previewed, result, place) { }
        merge_trust_keep!(seen, result)
      end

      # The only place in `ui/` that writes a merge.
      private def merge_copy!(request : QueuedImport) : Burl::Import::Result
        result = @db.import_from!(request.path, origin: request.origin, rebuild_record: request.rebuild) # rule:importapplysay
        # A file the Pull panel rebuilt by diff carries home's history,
        # which joins this notebook only once its tree is merged
        # (`SyncExchange.keep_pulled!`); any other copy keeps nothing.
        Burl::SyncExchange.keep_pulled!(@db, request.path)
        result
      end

      # Shows the merged file, back at `place`. `block` runs once the window
      # holds it, before the place is put back.
      private def copy_merged!(path : String, previewed : Burl::Import::Report?, result : Burl::Import::Result,
                               place : MergePlace, &) : Nil
        # Read before the tree is rebuilt, because `#reset_to!` is what
        # makes the panel go away and these are the sentences that have to
        # outlive it.
        note = divergence_note(previewed, result)
        declined = result.reorders_declined
        source = File.basename(path)

        close_merge_preview!
        close_file_browser!
        reset_to!(Notes.new(@db.db), @db)
        yield
        deleted = restore_merge_place!(place)
        # Said in the footer, after the rebuild (#376). The divergence note
        # used to go to `@browse_error` -- the file browser's line -- the
        # moment that browser was closed, so nobody saw it unless they
        # opened it again. A declined reorder was not said at all after
        # Apply, though the preview had shown it as a row. The divergence
        # comes first: it is the more surprising of the two, and a narrow
        # window's cut takes the tail (burl-fb, on burl-ff's pass).
        line = [note, deleted, declined > 0 ? Footer.import_reorders_declined(source, declined) : nil].compact
        say_status!(line.join(Footer::SEPARATOR)) unless line.empty?
        # MR-PANE (note 1068; REVIEW 1045, the footer frame: "no dialog opens
        # on arrival"): what waits is said in the footer, whose
        # "[ Proposals ]" opens the pane. The resolver is still F10's
        # "Resolve conflicts".
        refresh_queued_conflicts
      end

      # --- keeping your place across Apply (plan 285, N3, note 1523) ----
      #
      # Apply rebuilds the whole app from the merged file (`#reset_to!`, as
      # opening a file does), and that used to be the end of it: the tree
      # came back collapsed on the first note and no caret was anywhere,
      # whatever the drain changed (measured on cf3ac9c4: note 2 with the
      # caret on line 30 in the preview, note 1 collapsed after Apply). So
      # the note, the tree's expansion and the caret -- its line by stable
      # id, its column and its row on screen -- are taken before the merge
      # and put back after it.
      #
      # Which caret is yours depends on the view you were in when the file
      # menu, the file browser or the Serve panel first covered the note --
      # the preview is always opened from one of those, never from the
      # editor itself (burl-support2's F1 on 346a3e13: recorded at the
      # preview, the view was always FileBrowser or Serve, and the editor's
      # caret was dropped). From the editor, it is the editor's caret, put
      # back in the editor (unless the note is now read-only, where it
      # becomes the reading caret); a reading caret left over from entering
      # the editor (`enter_edit_from_read!` does not blur it) is ignored,
      # since it is where you came in, not where you typed (F2). From the
      # reading view, it is the reading caret if there is one. Otherwise
      # there was no caret, and only the note and the expansion come back:
      # the editor's cursor sits at the top of every note, and taking it
      # drew a caret nobody placed (the first full render, 12 scenarios).
      # With no reading caret, the dimmed one the last Escape kept comes
      # back the same way, still dimmed (`kept`; plan 285 D1, REVIEW 1539
      # Q4: a write leaves it on its line).
      record MergePlace, note_id : Int64?, expanded : Array(Int64),
        line_id : String?, col : Int32, screen : Int32?, editing : Bool,
        before : Array(Note), kept : Bool = false

      # The view the first covering overlay found (`#remember_note_view!`).
      @note_view_before_overlay : Mode = Mode::Tree

      # Called by the file menu, the file browser and the Serve panel as
      # they open. Moving from one of them to another (the menu's Import
      # opening the browser) keeps the view the first one covered.
      def remember_note_view! : Nil
        return if @mode.file_menu? || @mode.file_browser? || @mode.serve? || @mode.merge_preview?
        @note_view_before_overlay = @mode
      end

      private def merge_place : MergePlace
        expanded = @notes.all.compact_map { |n| @tree.expanded?(n.id) ? n.id : nil }
        editing = @note_view_before_overlay.edit_body?
        line_id = nil
        col = 0
        screen = nil
        if editing && @body_note_id
          cursor = @body_editor.cursor
          line_id = @body_editor.line_id(cursor.row)
          col = cursor.col
          screen = editor_caret_screen_row
        elsif (offset = read_caret || read_kept) && (at = read_line_of(offset))
          line_id, col = at
          screen = caret_screen_row
        end
        MergePlace.new(@body_note_id, expanded, line_id, col, screen, editing, @notes.all,
          kept: !editing && read_caret.nil? && !line_id.nil?)
      end

      # Returns the footer sentence when the merge deleted the note you had
      # open: you land on the nearest surviving note, by the rule the tree
      # uses for an outside delete (`TreeKeepPlace`, TREEJUMP (d)), under
      # the same "Keep my place" setting; with it off, today's landing.
      private def restore_merge_place!(place : MergePlace) : String?
        place.expanded.each { |id| @tree.expand(id) if @notes.find(id) }
        note_id = place.note_id || return nil
        unless @notes.find(note_id)
          return nil unless @settings.keep_place
          title = place.before.find { |n| n.id == note_id }.try(&.title) || return nil
          survivor = TreeKeepPlace.nearest_surviving_note(place.before, @notes.all, note_id)
          if survivor
            @tree.reveal(survivor.id)
            sync_body_to_selection!
          end
          return Footer.apply_note_deleted(title, survivor.try(&.title))
        end
        @tree.reveal(note_id)
        sync_body_to_selection!
        line = place.line_id.try { |id| annotation_buffer_row(id) } || return nil
        pos = RaylibWidgets::TextEditor::Pos.new(line, place.col.clamp(0, @body_editor.line(line).size))
        # A caret that was off screen comes back one row below the top, as
        # `#scroll_to_remarked_line!` puts one.
        screen = place.screen || 1
        if place.editing && !editor_refused?
          @mode = Mode::EditBody
          @body_editor.move_to(pos)
          keep_caret_screen_row!(screen)
        elsif place.kept
          read_keep_at!(body_offset_of(pos))
          defer_caret_screen_row!(@body_note_id, screen)
        else
          read_focus_at!(body_offset_of(pos))
          # At the next draw: C3's deferred keep, which lays nothing out here.
          defer_caret_screen_row!(@body_note_id, screen)
        end
      end

      # Back in the editor when the caret was on a line with no id yet, one
      # typed while the import waited: the row it was on.
      private def import_editor_again!(place : MergePlace, caret : RaylibWidgets::TextEditor::Pos) : Nil
        return if @mode.edit_body? || @body_note_id != place.note_id || @body_note_id.nil? || editor_refused?
        row = caret.row.clamp(0, @body_editor.line_count - 1)
        @mode = Mode::EditBody
        @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, caret.col.clamp(0, @body_editor.line(row).size)))
      end

      # What `Import::Result` and `Import::Report` disagree on, in Paul's
      # words (plan 280, #450 part b, 2026-11-19): name only the counts
      # that differ, the drain's first and then the preview's --
      # "applied to 1 note and 2 lines; the preview showed 2 notes and 1
      # line" -- so a narrow footer's cut takes the preview's half. A
      # conflict count that differs joins that one sentence; differing
      # alone, it keeps the sentence it always had. `reorders_declined`
      # is said after Apply whatever the preview showed
      # (`#apply_merge_preview!`), and settings are not compared: no
      # frame put them in this sentence.
      private def divergence_note(previewed : Burl::Import::Report?,
                                  result : Burl::Import::Result) : String?
        return nil unless report = previewed
        if result.nothing_to_do && !report.nothing_to_do
          return "the copy was drained by something else before this applied"
        end
        counts = [
          {"note", result.note_count, report.notes.size},
          {"line", result.block_count, report.block_change_count},
          {"attachment", result.attachment_count, report.attachment_count},
          {"conflict", result.conflict_count, report.conflict_count},
        ].reject { |(_, applied, previewed_n)| applied == previewed_n }
        return nil if counts.empty?
        if counts.size == 1 && counts[0][0] == "conflict"
          return "applied with #{result.conflict_count} conflict(s); " \
                 "the preview showed #{report.conflict_count}"
        end
        applied = divergence_list(counts.map { |(word, n, _)| divergence_count(n, word) })
        shown = divergence_list(counts.map { |(word, _, n)| divergence_count(n, word) })
        "applied to #{applied}; the preview showed #{shown}"
      end

      # "no conflicts", "1 note", "2 lines": the frame's spelling, so a
      # zero reads as a word rather than "0 conflicts".
      private def divergence_count(n : Int32, word : String) : String
        return "no #{word}s" if n.zero?
        n == 1 ? "1 #{word}" : "#{n} #{word}s"
      end

      # "a", "a and b", "a, b and c".
      private def divergence_list(items : Array(String)) : String
        return items.join if items.size < 2
        "#{items[0..-2].join(", ")} and #{items[-1]}"
      end

      # `remote-move:<from>:<before>` (#376): line `from` of the selected
      # note moved to stand before line `before`, every line keeping its id,
      # through `Notes#set_body_lines` -- the write `burl_task_move` ends in.
      # It stands for an agent working beside the window. No gesture here
      # reorders lines (`Blocks#reconcile` keeps a line's ordinal), and a
      # reorder on both sides of a drain is the only way one is declined, so
      # a scenario runs this on the copy and again at home. A line out of
      # range is a no-op, for `#script_remote_write!`'s reason.
      def script_remote_move!(from : Int32, before : Int32) : Nil
        id = @tree.selected_row.try(&.item.id) || return
        lines = Burl::Blocks.new(@db.db).of(id).map { |block| {block.stable_id.as(String?), block.text} }
        return if from < 0 || from >= lines.size || before < 0 || before > lines.size
        moved = lines.delete_at(from)
        lines.insert(before < from ? before : before - 1, moved)
        @notes.set_body_lines(id, lines)
        reload_from_disk!
      end

      def close_merge_preview! : Nil
        @merge_preview = nil
        @merge_preview_path = nil
        @merge_preview_origin = nil
        @merge_preview_met = nil
        @merge_preview_rebuild = false
        @merge_preview_note = nil
      end

      private def update_merge_preview : Nil
        return if dispatch_keys(Keys::Chain::MergePreviewCommit) { |row| fire!(row); true }
        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        # `#update_serve`'s early return, for its reason: a press inside
        # the panel belongs to whichever raygui control hit-tests itself
        # later this frame in `#draw`.
        return if in_merge_preview?(mx, my)
        @actions["escape"].call
      end

      private def draw_merge_preview_panel : Nil
        return unless report = @merge_preview
        x, y, w, h = merge_preview_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        draw_thin_outline(x, y, w, h, merge_preview_border_color)
        record_thin_outline("panel.merge_preview.border", x, y, w, h)

        draw_text(merge_preview_title(report), x + MERGE_PREVIEW_PAD, y + 5,
          MENU_FONT_SIZE, Palette.text)
        draw_hrule(x + 1, y + MERGE_PREVIEW_TITLE_H, w - 2, merge_preview_border_color)

        Raygui.set_style(Raygui::Control::Default.value,
          Raygui::DefaultProperty::TextSize.value, MENU_FONT_SIZE)

        text_w = w - 2 * MERGE_PREVIEW_PAD
        # The return is dropped, and `#draw_serve_panel` had already
        # written down why one line over: the buttons are anchored to
        # the panel bottom (`y + h`) rather than flowed after the
        # content, so where the body stopped is not read by anything,
        # and "assigning that return would be a variable that looks
        # load-bearing and is not". I assigned it anyway, and
        # `checks.burl-lint` caught it as `Lint/UselessAssign` -- the
        # same paragraph, in the file I copied this panel's shape from,
        # arguing against the exact line I wrote.
        #
        # The method still returns the row, on the "each drawer says
        # where the next one starts" shape the other panels use, so a
        # future section below it has somewhere to begin.
        button_y = y + h - MERGE_PREVIEW_PAD - MERGE_PREVIEW_BUTTON_H
        draw_merge_preview_body(report, x, y + MERGE_PREVIEW_TITLE_H + MERGE_PREVIEW_PAD, text_w,
          draw_preview_rebuilt(x + MERGE_PREVIEW_PAD, button_y))
        half = (text_w - MERGE_PREVIEW_PAD) // 2
        apply = Raylib::Rectangle.new(
          x: (x + MERGE_PREVIEW_PAD).to_f32, y: button_y.to_f32,
          width: half.to_f32, height: MERGE_PREVIEW_BUTTON_H.to_f32)
        cancel = Raylib::Rectangle.new(
          x: (x + MERGE_PREVIEW_PAD + half + MERGE_PREVIEW_PAD).to_f32, y: button_y.to_f32,
          width: half.to_f32, height: MERGE_PREVIEW_BUTTON_H.to_f32)
        record_region("panel.merge_preview.buttons", apply.x.to_i, button_y,
          text_w, MERGE_PREVIEW_BUTTON_H)
        @actions["merge-preview-apply"].call if Raygui.button(apply, "Apply") != 0
        @actions["escape"].call if Raygui.button(cancel, "Cancel") != 0
      end

      # Every line the panel draws below its title, drawn and recorded as a
      # region of one line-height, so the `region_above` rule can say that
      # none of them reaches the buttons (plan 412 PREVIEWOVERFLOW).
      private def draw_preview_line(text : String, x : Int32, y : Int32, size : Int32,
                                    color : Raylib::Color) : Nil
        draw_text(text, x, y, size, color)
        record_region("panel.merge_preview.line", x, y,
          merge_preview_bounds[2] - 2 * MERGE_PREVIEW_PAD, MERGE_PREVIEW_LINE_H)
      end

      # One row of the report, cut to the panel's text width with the
      # footer's ".." (#376). A declined reorder's row -- "the copy reordered
      # these lines; this order stands", after the note's title -- ran past
      # the panel into the CONTEXT column, and so would any long title or
      # line. The kind label stays whole, so a cut row still says what it
      # is; the title and the text after it are what get cut.
      private def merge_preview_row(kind : String, text : String, width : Int32) : String
        Footer.truncate_keeping("  #{kind}  ", text, "", width) { |s| measure_text(s, MENU_FONT_SIZE) }
      end

      # The report, in the order a person reads it: what would change,
      # then how many questions it would ask, then which base it diffed
      # from. Returns the next free row on `#draw_serve_stopped`'s "each
      # drawer says where the next one starts" shape.
      private def draw_merge_preview_body(report : Burl::Import::Report,
                                          x : Int32, row : Int32, text_w : Int32,
                                          limit : Int32) : Int32
        left = x + MERGE_PREVIEW_PAD
        # **Which file.** Written first and found missing by looking at
        # the first golden rather than by review: the panel said "Import
        # from a copy" and named no copy, so the one fact a person needs
        # before approving a merge -- which file is about to be merged
        # into this one -- was the fact it did not carry. The basename
        # rather than the path, on the footer's own reasoning: the
        # directory is where they just were.
        source = @merge_preview_path.try { |p| File.basename(p) } || "(a copy)"
        fork = report.fork
        # A fork also says which note it came from and how much of home
        # it carried (plan 412 F2, the fork-preview frame). The note's
        # title is what gets cut, so the file and the count stay whole.
        if fork
          source = Footer.truncate_keeping("#{source} - a fork of \"", fork.note_title,
            "\", #{fork_note_count(fork.carried)}", text_w) { |s| measure_text(s, MENU_FONT_SIZE) }
        end
        draw_preview_line(source, left, row, MENU_FONT_SIZE, Palette.text)
        row += MERGE_PREVIEW_LINE_H
        if met = @merge_preview_met
          draw_preview_line(Footer.truncate(met, text_w) { |s| measure_text(s, MENU_FONT_SIZE) }, left, row, MENU_FONT_SIZE, Palette.text)
          row += MERGE_PREVIEW_LINE_H
        end

        summary = "#{report.notes.size} note change(s), " \
                  "#{report.block_change_count} block change(s), " \
                  "#{report.conflict_count} conflict(s)"
        draw_preview_line(summary, left, row, MENU_FONT_SIZE, Palette.text)
        # ADR-0055 ruling 5, "Just a count": the attachments this drain
        # changes at home and the bytes that arrive, on its own line under
        # the counts. Left out at zero, so a drain with no attachment
        # change draws exactly the panel it always did.
        attachments = attachment_line(report)
        if attachments
          row += MERGE_PREVIEW_LINE_H
          draw_preview_line(attachments, left, row, MENU_FONT_SIZE, Palette.text)
        end
        # Plan 285 SETTINGSCOUNT: the settings it changes, named, on the
        # next line, and left out at zero for the same reason.
        settings = settings_line(report)
        if settings
          row += MERGE_PREVIEW_LINE_H
          draw_preview_line(settings, left, row, MENU_FONT_SIZE, Palette.text)
        end
        # Plan 1857 FORKDECOR (frame `forkdecor-preview-both-changed.svg`):
        # the fork's decoration changes, a head and one indented row each,
        # left out at zero for the same reason.
        if head = report.decoration_line
          row += MERGE_PREVIEW_LINE_H
          draw_preview_line(head, left, row, MENU_FONT_SIZE, Palette.text)
          report.decoration.each do |change|
            row += MERGE_PREVIEW_LINE_H
            draw_preview_line(change, left + MERGE_PREVIEW_INDENT, row, MENU_FONT_SIZE, Palette.text)
          end
        end
        # Plan 412 F4a (`f4-fork-new-link`, mark 1): the link halves the
        # fork brings, counted, on the line under the others and left out
        # at zero. The count is the report's, which is the list the drain
        # applies.
        identity = report.identity_line
        if identity
          row += MERGE_PREVIEW_LINE_H
          draw_preview_line(identity, left, row, MENU_FONT_SIZE, Palette.text)
        end
        # Plan 430 slice 6 (ADR-0061): the run records the drain brings, on
        # the same kind of line and left out at zero, so a copy that differs
        # only by a run is not "nothing to do".
        if runs = report.runs_line
          row += MERGE_PREVIEW_LINE_H
          draw_preview_line(runs, left, row, MENU_FONT_SIZE, Palette.text)
        end
        # REVIEW 3054: how many people or agents have a trust level that
        # changes, on the same kind of line and left out at zero.
        if trust = report.trust_line
          row += MERGE_PREVIEW_LINE_H
          draw_preview_line(trust, left, row, MENU_FONT_SIZE, Palette.text)
        end
        row += MERGE_PREVIEW_LINE_H + MERGE_PREVIEW_LINE_H // 2

        row = draw_merge_preview_rows(report, left, row, text_w, limit)
        draw_merge_preview_tail(report, left, row + MERGE_PREVIEW_LINE_H // 2, text_w)
      end

      # The change rows and the "... and N more" line under them; returns
      # the next free row.
      private def draw_merge_preview_rows(report : Burl::Import::Report, left : Int32,
                                          row : Int32, text_w : Int32, limit : Int32) : Int32
        fork = report.fork
        # Notes then blocks, sharing one budget rather than a budget
        # each: a drain that renames forty notes and a drain that
        # rewrites forty lines are the same amount of panel, and giving
        # each list its own cap would let one of them push the base line
        # off the bottom.
        #
        # The rows get what is left between the header lines above them and
        # the lines below them, measured against the buttons' top (`limit`)
        # rather than counted by hand: the count had no line for "... and N
        # more", and a fork with four changes and a link row drew its base
        # line under Apply and Cancel (plan 412 PREVIEWOVERFLOW). When every
        # row fits they all draw; when not, the last line that fits is the
        # "and N more" line, so it is always visible. A count line that
        # wraps takes its second line out of the same space.
        gives = MergePreviewFit.trusted_line(report, TrustedShaders.on?)
        fit = MergePreviewFit.fit(limit - row, MERGE_PREVIEW_LINE_H,
          fork ? fork_outside_lines(fork, text_w).size : 0, !!fork.try(&.linked_unidentified), !gives.nil?)
        rows = MergePreviewFit.rows(report) { |change| merge_preview_block_text(change) }
        shown, hidden = MergePreviewFit.shown(rows, fit)
        merge_trust_drew!(@merge_preview_path, merge_trust_shown(report, shown, text_w) { |s| measure_text(s, MENU_FONT_SIZE) })
        drawn = [] of String
        shown.each do |entry|
          if entry.is_a?(Tuple)
            drawn << "#{entry[0]}  #{entry[1]}"
            draw_preview_line(merge_preview_row(entry[0], entry[1], text_w), left, row, MENU_FONT_SIZE, Palette.text)
          elsif entry.heading?
            drawn << Burl::Import::ForkReach::HEADING
            draw_preview_line(Burl::Import::ForkReach::HEADING, left, row, MENU_FONT_SIZE, Palette.muted)
            record_region("panel.merge_preview.outside", left, row, text_w, MERGE_PREVIEW_LINE_H)
          else
            # A blank row draws nothing and takes its line.
            drawn << MERGE_PREVIEW_BLANK
          end
          row += MERGE_PREVIEW_LINE_H
        end
        if hidden > 0
          more = MergePreviewFit.more_line(rows, shown, hidden)
          drawn << more
          draw_preview_line(Footer.truncate("  #{more}", text_w) { |s| measure_text(s, MENU_FONT_SIZE) }, left, row, MENU_FONT_SIZE, Palette.muted)
          record_region("panel.merge_preview.more", left, row, text_w, MERGE_PREVIEW_LINE_H)
          row += MERGE_PREVIEW_LINE_H
        end
        @merge_preview_shown = drawn
        row
      end

      # A fork's count line as the window draws it: one line, or two when
      # one cannot hold it (`MergePreviewFit.count_lines`).
      private def fork_outside_lines(fork : Burl::Import::ForkSummary, text_w : Int32) : Array(String)
        MergePreviewFit.count_lines(fork_outside_line(fork), text_w) { |s| measure_text(s, MENU_FONT_SIZE) }
      end

      # The lines under the rows: a fork's two notes about what it left
      # alone, then the base the diff was taken from. Returns the next
      # free row.
      private def draw_merge_preview_tail(report : Burl::Import::Report,
                                          left : Int32, row : Int32, text_w : Int32) : Int32
        @merge_preview_count = [] of String
        # REVIEW 3054: what trusted gives, first under the rows, when one of
        # them adds or raises a person to it.
        if gives = MergePreviewFit.trusted_line(report, TrustedShaders.on?)
          draw_preview_line(Footer.truncate(gives, text_w) { |s| measure_text(s, MENU_FONT_SIZE) }, left, row, MENU_FONT_SIZE, Palette.muted)
          record_region("panel.merge_preview.trusted", left, row, text_w, MERGE_PREVIEW_LINE_H)
          row += MERGE_PREVIEW_LINE_H
        end
        if fork = report.fork
          @merge_preview_count = fork_outside_lines(fork, text_w)
          @merge_preview_count.each do |line|
            draw_preview_line(line, left, row, MENU_FONT_SIZE, Palette.muted)
            row += MERGE_PREVIEW_LINE_H
          end
          if fork.linked_unidentified
            draw_preview_line(Footer.truncate(FORK_LINKED_UNIDENTIFIED, text_w) { |s| measure_text(s, MENU_FONT_SIZE) },
              left, row, MENU_FONT_SIZE, Palette.muted)
            row += MERGE_PREVIEW_LINE_H
          end
        end
        draw_preview_line(base_line(report), left, row, MENU_FONT_SIZE, Palette.muted)
        row + MERGE_PREVIEW_LINE_H
      end

      # A line's text after its kind: the note, then the line's excerpt,
      # or for a table cell the row and the column, `Releases, row
      # v1.69.0: Status` (R1).
      def merge_preview_block_text(change : Burl::Import::BlockChange) : String
        separator = change.cell ? ", " : ": "
        "#{change.note_title}#{separator}#{change.preview}"
      end

      # `3 attachments, 12 MB`, or nil when the drain changes none. The
      # backend words it, so the CLI's preview prints the same line.
      def attachment_line(report : Burl::Import::Report) : String?
        report.attachment_line
      end

      # The file settings this drain changes at home, named with their
      # values as far as the panel's width allows, then counted: `2 file
      # settings: font size 23, wrap width unpinned`, or `5 file settings:
      # font size 23, and 4 more` (plan 285 SETTINGSCOUNT; Paul, REVIEW
      # 1542 Q1). nil when the drain changes none, so the panel draws what
      # it always did. A fork's own settings are never among them (Q2:
      # they never change at home, ADR-0040 §6).
      def settings_line(report : Burl::Import::Report) : String?
        return nil if report.settings.empty?
        width = merge_preview_bounds[2] - 2 * MERGE_PREVIEW_PAD
        report.settings.size.downto(1) do |shown|
          line = report.settings_line(shown).not_nil!
          return line if measure_text(line, MENU_FONT_SIZE) <= width
        end
        report.settings_line(0)
      end

      def merge_preview_title(report : Burl::Import::Report) : String
        report.fork ? "Import from a fork" : "Import from a copy"
      end

      # The fork's three sentences are `Import::ForkSummary`'s, so the CLI's
      # report and `burl_merge_report` say what this panel says (plan 280
      # backlog). These keep their names for the panel and the manifest.

      # The file line for a fork, whole: what the panel draws before it
      # cuts the title to fit, and what the manifest records.
      def fork_line(source : String, fork : Burl::Import::ForkSummary) : String
        fork.line(source)
      end

      # The count at the end of the file line, "a fork of "X", N notes".
      def fork_note_count(carried : Int32) : String
        Burl::Import::ForkSummary.note_count(carried)
      end

      # The line a fork's preview adds when its *Linked from home* folder
      # was not found (plan 412 F2b).
      FORK_LINKED_UNIDENTIFIED = Burl::Import::ForkSummary::LINKED_UNIDENTIFIED

      # The fork-preview frame's line under the rows: what the import does
      # among the notes the fork did not carry, or that it touches none.
      def fork_outside_line(fork : Burl::Import::ForkSummary) : String
        fork.outside_line
      end

      # #430's three fields, rendered for a person rather than echoed.
      #
      # The first draft printed `base #{base_name} (#{base_kind})` and
      # the golden showed what that is: `fork:a77f282dc2804adfa196f58035f93251
      # (pin)` -- a 32-hex name nobody can act on, which is the same
      # failure as the bare hash #430 added these fields to replace. The
      # *kind* is the half that carries the meaning -- a `checkpoint` is
      # a tree this database saved, a `pin` is one an import or a
      # copy-out named -- and `created_at` is when, which is the half a
      # person can check against their own memory of the afternoon.
      #
      # So: the kind, in words. The opaque name is deliberately not
      # drawn; it is in `burl stats` and the CLI report for anybody who
      # needs to grep for it.
      #
      # **And `base_created_at`, when that tree was named**: "diffed from
      # a fork point, 07Sep2026 19:23 EDT", the half a person can check
      # against their own memory of the afternoon. It is printed as the
      # bell popup prints a time (`BellFace.when_label`, Paul's
      # 2026-11-05 form), so one notebook shows one kind of timestamp.
      #
      # It was drawn once and dropped (#434): the stamp is the fork pin's
      # `created_at`, minted when the scenario's `save-as` ran, so the
      # same script a minute later drew different pixels (5, measured
      # against a golden recorded seconds earlier). It is back under the
      # pin the footer's saved time and the bell already use (#449, plan
      # 279 S3): with `BURL_UI_CLOCK` set, only the *drawn* text is
      # pinned, to `BURL_UI_TODAY` and the clock; whether there is a
      # stamp at all still comes from the report, and with the variable
      # unset, as in every real run, the stored time is drawn. A stamp
      # that cannot be read draws nothing rather than a guess.
      def base_line(report : Burl::Import::Report) : String
        kind = case report.base_kind
               when "checkpoint" then "a save"
               when "history"    then "a version kept before a delete"
               when "pin"        then "a fork point"
               when "live"       then "the current tree"
               else                   "a shared tree"
               end
        stamp = report.base_created_at.try { |at| BellFace.when_label(at, CLOCK_OVERRIDE, TODAY_OVERRIDE) } || ""
        stamp.empty? ? "diffed from #{kind}" : "diffed from #{kind}, #{stamp}"
      end
    end
  end
end
