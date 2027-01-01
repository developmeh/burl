require "json"
require "./app"

module Burl
  module UI
    # `#write_manifest`'s sections for the pickers and menus: the
    # dictionary, the link, file and icon pickers, the merge preview and
    # the popup menus. Split out of `app_manifest.cr`, which keeps the
    # call list that fixes the manifest's key order -- see there.
    @[Part("window")]
    class App
      private def manifest_pickers(j : JSON::Builder) : Nil
        # The personal dictionary panel's model-side ground truth
        # (#252), on the contract the two objects above keep and
        # emitted in every mode for their reason: a field that only
        # exists on some frames is one nobody can rely on.
        #
        # It carries the one thing no golden can, and it is not the
        # word list -- the words are drawn rows, so `rows` and
        # `row n title` already see them. It is **`armed`**: an
        # armed row and an ordinary one differ in a colour and a
        # question mark, which is exactly the kind of difference a
        # pixel comparison notices and cannot name, and the state is
        # the whole safety of the gesture. A frame that photographed
        # `forget teh?` while the model thought nothing was armed
        # would mean the next Delete removes a word with no question
        # having been asked.
        #
        # `words` is here anyway, and it earns its place on the two
        # frames where the rows cannot speak: an empty dictionary
        # draws a sentence and no rows at all, and a scrolled list
        # draws only the window. It is what the *panel* holds, not
        # what the table holds -- a frame that never opened the panel
        # reports none, which is honest in `tasks`' sense rather than
        # a placeholder: the `SELECT` is what opening costs, and
        # nothing has selected.
        j.field "dictionary" do
          j.object do
            j.field "words" { j.array { @dictionary_words.each { |w| j.string w } } }
            # The word the question is about, or the empty string.
            # A word rather than the index it is stored as, because
            # an expectations file asserting `dictionary_armed 2`
            # would be asserting the alphabet as much as the arm.
            j.field "armed", (@dictionary_armed.try { |i| @dictionary_words[i]? }) || ""
          end
        end
        # #538's armed archive: the title of the note the tree is
        # currently asking about, or the empty string. Emitted in
        # every mode on the contract the objects around it keep --
        # a field that only exists on some frames is one nobody can
        # rely on.
        #
        # A **title** rather than the note id it is stored as, on
        # `dictionary.armed`'s argument one panel over: an
        # expectations file asserting `archive_armed 47` would be
        # asserting the id allocation as much as the arm.
        #
        # It is not redundant with `row n rendered_as archive_armed`,
        # which says the same thing about a row that is on screen.
        # An arm survives scrolling, and `rows` reports only the
        # window -- so an armed row scrolled out of view is a
        # question the app is sitting in and the row list cannot
        # mention. That is `dictionary.words`' second frame ("a
        # scrolled list draws only the window") applied to the
        # state rather than to the contents, and it is the frame
        # where the two disagree that this field exists for. The delete
        # guard's question, `delete_armed`, is written beside it on the
        # same terms (`#manifest_tree_questions`).
        manifest_tree_questions(j)
        j.field "leave_question", leaving_lines
        # The wikilink dropdown's model-side ground truth (ticket
        # #41), on exactly the contract the `find` object earlier in the
        # manifest keeps, and needed more than that one is: this surface has
        # no column of its own, so its rows are *not* in
        # `@drawn_rows` -- the row rules cannot see it at all, and
        # without this a golden would be the only thing asserting
        # that a dropdown appeared, let alone which notes it offered.
        #
        # `query` is what the results were computed from rather than
        # what has been typed, which is the distinction the debounce
        # creates and therefore the one worth photographing.
        #
        # Row text is joined with `Find::SEPARATOR` (` - `) when a
        # candidate has a tree path, because the path is the whole
        # disambiguation story: two notes called "Notes" produce two
        # rows that differ only there, and a rule that could not see
        # it could not tell the feature was working.
        # #434's preview panel, so its claims are assertable rather
        # than only photographed. A golden alone would catch a
        # changed sentence as moved pixels, which is the ambiguity
        # #429 is about -- "rules green, pixels red" is also the
        # signature of a regression nobody wrote a rule for. These
        # are the four things the panel asserts about a drain that
        # has not happened, so these are the four a rule can check.
        # Plan 280, ORPHANFORKS: the rows and the open question of the "Held
        # forks..." panel, as drawn text, so a rule asserts the wording a
        # golden only photographs.
        if @mode == Mode::HeldForks
          held_forks_manifest(j)
        end
        merge_preview_manifest(j)
        import_stop_manifest(j)
        j.field "link_picker" do
          j.object do
            j.field "open", link_picker_open?
            j.field "query", @link_picker_query
            j.field "selected", @link_picker_selected
            j.field "rows" do
              j.array do
                @link_picker_results.rows.each do |row|
                  j.string(row.detail.empty? ? row.text : "#{row.text}#{Find::SEPARATOR}#{row.detail}")
                end
              end
            end
            # Which of those rows are labelled archived (#538), by
            # index.
            #
            # **A field of its own rather than folded into the row
            # string above**, and for the reason the tree's
            # `section_count` is a field rather than a suffix on the
            # title: that string is `text` and `detail` composed, and
            # `detail` is the path -- the thing that tells two notes
            # with one title apart. A state label mixed into it would
            # be competing for the same characters `fit_path` is
            # already truncating, and a rule asserting a path would
            # start asserting a state by accident.
            #
            # Indices rather than a parallel array of booleans: the
            # rule reads `link_picker_archived 1` and a reader sees
            # which row, where `false, true, false` makes them count.
            j.field "archived" do
              j.array do
                @link_picker_results.rows.each_with_index do |row, i|
                  j.number(i) if row.archived
                end
              end
            end
          end
        end
      end

      # The merge preview's section of the manifest, split out of
      # `#manifest_pickers` to keep it under the shape gate's def length.
      private def merge_preview_manifest(j : JSON::Builder) : Nil
        if report = @merge_preview
          j.field "merge_preview" do
            j.object do
              j.field "source", @merge_preview_path.try { |p| File.basename(p) }
              j.field "notes", report.notes.size
              j.field "blocks", report.block_change_count
              j.field "conflicts", report.conflict_count
              # #376: the rows that say a reorder was declined, so a rule can
              # check the fixture made one before the frame it photographs.
              j.field "declined", report.blocks.count(&.kind.==("declined"))
              j.field "base", base_line(report)
              # Plan 412 F2: the panel's title, and a fork's two lines
              # whole, or empty for any other drain.
              j.field "title", merge_preview_title(report)
              fork = report.fork
              j.field "fork", fork ? fork_line(@merge_preview_path.try { |p| File.basename(p) } || "", fork) : ""
              j.field "outside", fork ? fork_outside_line(fork) : ""
              j.field "linked", fork.try(&.linked_unidentified) ? FORK_LINKED_UNIDENTIFIED : ""
              # ADR-0055: the count line as drawn, or empty when the panel
              # draws none.
              j.field "attachments", attachment_line(report) || ""
              # Plan 285 SETTINGSCOUNT: the settings line as drawn, after
              # fitting, or empty when the panel draws none.
              j.field "settings", settings_line(report) || ""
              # Plan 1857 FORKDECOR: the decoration head and its rows, as drawn.
              j.field "decoration" { j.array { ([report.decoration_line].compact + report.decoration).each { |l| j.string l } } }
              # Plan 412 F4a: the link-statements line as drawn, or empty.
              j.field "identity", report.identity_line || ""
              # REVIEW 3054: the trust line and the line of what trusted gives,
              # as drawn, or empty.
              j.field "trust", report.trust_line || ""
              j.field "trusted", MergePreviewFit.trusted_line(report, TrustedShaders.on?) || ""
              # Each line's kind and text as the rows list draws them, notes
              # first, before the panel cuts them to width, so a rule can name
              # a table row's lines by cell (plan 1009, TABLE-RESOLVE, R1) or a
              # note row's kind (plan 280, "restyled").
              j.field "lines" do
                j.array do
                  report.notes.each { |change| j.string "#{change.kind}  #{change.title}" }
                  report.blocks.each { |change| j.string "#{change.kind}  #{merge_preview_block_text(change)}" }
                  report.identity_links.each { |link| j.string "link  #{link.name}: #{link.row_text}" }
                  report.identity_revocations.each { |revocation| j.string "revoked  #{revocation.row_text}" }
                  report.identity_kept.each { |kept| j.string "kept  #{kept.row_text}" }
                  report.identity_trust.each { |change| j.string "trust  #{change.row_text}" }
                end
              end
              # The rows as drawn after the fit, in drawing order: the heading
              # over a fork's rows outside it, a blank row, the changes whole,
              # and "... and N more"; then a fork's count line as wrapped
              # (plan 280, PREVIEWGAPS).
              j.field "shown" { j.array { @merge_preview_shown.each { |line| j.string line } } }
              j.field "count" { j.array { @merge_preview_count.each { |line| j.string line } } }
            end
          end
        end
      end

      private def manifest_browsers(j : JSON::Builder) : Nil
        # The file browser's list (#78), on `link_picker`'s precedent
        # directly above and for the same reason: its rows are not in
        # `@drawn_rows`, so before this a golden was the only thing
        # asserting anything about them, and "is `scenario.burl` the
        # row wearing the solid page" had no answer on the model side.
        #
        # **Three choices here are the whole of it.**
        #
        # **Visible rows, not every entry.** The question #52 needed
        # was *is the selected row still on screen after a held
        # Down*, and a list of everything cannot answer that without
        # also exporting the scroll offset and the row capacity and
        # making the reader do arithmetic. Emitting what was drawn
        # answers it directly: the selected name is in `rows` or it
        # is not. That question was previously settled by scanning
        # the screenshot for scanlines of `colors.highlight`, which
        # is the pixel-inference this object exists to retire.
        #
        # **`selected` is a NAME, not an index.** An index into all
        # entries does not line up with a window of visible ones, so
        # the two fields would need to be read together to mean
        # anything. A `.rules` line saying `scenario.burl` is also
        # something a person can check against the picture; `3` is
        # not.
        #
        # **Mark and label in one string**, `link_picker`'s shape:
        # `database scenario.burl`. #249 gave every row a mark -- up
        # triangle for `..`, folder, solid page for a `.burl`, hollow
        # page otherwise -- and `browser_mark_spec.cr` asserts the
        # classification while nothing asserted the *mapping onto
        # rows*. One string per row carries both, so a rule that
        # names the rows names their marks for free.
        #
        # The label is `#entry_label`'s, before `Footer.truncate`.
        # Truncation is a width concern and the render rule about ink
        # inside the region already owns it; what a caller wants from
        # here is which file, not how much of its name fitted.
        #
        # Emitted on every frame, closed or open, on this file's
        # standing rule that a field existing only sometimes is one
        # nobody can rely on.
        j.field "file_browser" do
          j.object do
            if browser = @file_browser
              offset = @file_browser_scroll.offset
              visible = file_browser_visible_rows
              j.field "open", true
              # Emitted for a person reading a manifest, and NOT
              # assertable from a `.rules` file: the harness gives
              # every scenario a fresh `mktemp -d`, so the whole
              # tail is random per run. A `file_browser_directory`
              # directive existed here briefly and was removed once
              # its first assertion could not be written -- "ends
              # with tmp." is satisfied by nothing, because what
              # follows `tmp.` is the random part.
              j.field "directory", browser.directory
              j.field "selected", browser.selected_entry.try(&.name) || ""
              j.field "path", browse_path_text
              j.field "rows" do
                j.array do
                  browser.entries.each_with_index do |entry, i|
                    next if i < offset || i >= offset + visible
                    j.string "#{BrowserMark.for(entry).to_s.downcase} #{entry_label(entry)}"
                  end
                end
              end
              # Export HTML's Links choice (#583): what it is, where the
              # keyboard is, the Base URL typed and the hint drawn. "" for
              # every other purpose, which has no such row.
              j.field "links", export_links? ? (@export_links_absolute ? "absolute" : "relative") : ""
              j.field "focus", @browse_focus
              j.field "base_url", @export_base_field.text
              j.field "links_hint", export_links? ? export_links_hint : ""
            else
              j.field "open", false
              j.field "directory", ""
              j.field "selected", ""
              j.field "rows" { j.array { } }
              j.field "links", ""
              j.field "focus", ""
              j.field "base_url", ""
              j.field "links_hint", ""
            end
          end
        end
        # The icon picker (ADR-0023 §4, ticket #123), on the same
        # contract the two objects above keep and needing it for the
        # same reason: the panel has no column of its own, so its
        # rows are not in `@drawn_rows` and nothing but a golden
        # could otherwise say which icons a file offered.
        #
        # Emitted on every frame, closed or open, exactly as `find`
        # and `link_picker` are -- "a rule that only exists on some
        # frames is a rule nobody can rely on". Closed is `open:
        # false` with an empty list, which is every frame of every
        # scenario in the corpus.
        #
        # A row is rendered as `[x] Label` / `[ ] Label` plus its
        # detail, which is what the panel draws -- the `[x]` is the
        # assertion that matters, since it is the *only* place the
        # note's current icon is visible until #122 paints the slot.
        j.field "icon_picker" do
          j.object do
            j.field "open", @mode == Mode::IconPicker
            j.field "selected", @icon_picker_selected
            # Which note the write would land on. A rowid rather
            # than a title because it is the thing
            # `#accept_icon_picker!` actually captured, and the
            # point of reporting it is that it may differ from the
            # tree's selection (see `@icon_picker_note_id`).
            j.field "note_id", @icon_picker_note_id
            j.field "rows" do
              j.array do
                @icon_picker_entries.each do |entry|
                  mark = entry.current ? ICON_PICKER_ON : ICON_PICKER_OFF
                  row = "#{mark}#{entry.label}"
                  row = "#{row}#{Find::SEPARATOR}#{entry.detail}" unless entry.detail.empty?
                  j.string row
                end
              end
            end
          end
        end
      end

      private def manifest_menus(j : JSON::Builder) : Nil
        # The system menu's rows, as it is currently open, in drawn
        # order -- empty when it is closed, which is every frame
        # outside `Mode::FileMenu`.
        #
        # Ticket #11 is what needed this: "Open recent >" turns the
        # dropdown into a list of remembered databases, and a golden
        # can prove that *some* rows are drawn there while having
        # nothing to say about which files they name. This is the
        # model-side ground truth for that, the same contract the
        # footer's zones and the CONTEXT column's three lists keep --
        # and it is the labels as the menu holds them, so an
        # expectation asserts what the user can read rather than the
        # paths behind them (`Settings.recent_label` truncates, and a
        # rule that asserted the untruncated name would pass against
        # a menu drawing something nobody could read).
        j.field "menu" do
          j.array { @file_menu.entries.each { |e| j.string e.label } }
        end
        # The label of the File menu row the keyboard has highlighted, or
        # "" when none is. A golden shows that a band is drawn; this says
        # which row it is on.
        j.field "menu_highlight", @file_menu.highlighted.try { |i| @file_menu.entries[i].label } || ""
        # The tree context menu's submenu, when one is open (#481).
        #
        # **Added because a scenario could not fail the way the
        # feature broke.** `Copy reference >` resolved its press
        # through `PopupMenu#click`, which closes the menu on *any*
        # press -- so a real click dismissed the parent and opened
        # nothing. No rule could see that: nothing in this manifest
        # described this menu at all, and the frame was asserted
        # through `mode`, `rows` and the tree, every one of which is
        # identical whether the submenu opened or not. The only
        # witness was a golden that did not exist yet.
        #
        # `menu` above stays the File menu's alone -- widening it
        # would move fifteen expectations for no gain -- so this is
        # a second field rather than a change to the first.
        #
        # Empty on every frame with no submenu up, which is nearly
        # all of them, so a rules file that says nothing about it
        # asserts nothing about it. Labels as the menu holds them,
        # on `menu`'s own contract; `menu_overflow` below is what
        # reports a row that could not be *drawn* in full, and
        # keeping the two apart is what lets this one be an
        # assertion about which branches exist.
        j.field "context_submenu" do
          j.array do
            @context_submenu.entries.each { |e| j.string e.label } if @context_submenu.open?
          end
        end
        # The tree context menu itself, when it is open (2026-09-24).
        #
        # Until Format and View became submenus, the parent's rows were
        # witnessed only by goldens -- which say whether a frame
        # changed, never which row moved. Its order carries a rule now
        # (`Delete` last, see `CONTEXT_MENU_ENTRIES`) and two of its
        # labels carry the note's current format and view, and a rule
        # can only name what the manifest publishes. Same contract as
        # `context_submenu`: empty on every frame the menu is shut.
        j.field "context_menu" do
          j.array do
            @context_menu.entries.each { |e| j.string e.label } if @context_menu.open?
          end
        end
        # The highlighted row's label in the mouse-opened menu the keys
        # act on (`#keyboard_popup`: a context submenu before its
        # parent), and in the context menu itself, which keeps its row lit
        # beside a submenu. "" when no row is.
        j.field "popup_highlight", keyboard_popup.try { |m| m.highlighted.try { |i| m.entries[i].label } } || ""
        j.field "context_menu_highlight", (@context_menu.open? && (i = @context_menu.highlighted)) ? @context_menu.entries[i].label : ""
        # The labels any popup this frame drew could not draw in
        # full (#342), untruncated. Empty on every healthy frame.
        #
        # Not part of `menu` above, and the difference is the whole
        # point of having it. `menu` is the File menu's rows *as the
        # menu holds them* -- the model side, which is what makes it
        # an assertion about which files "Open recent >" listed
        # rather than about pixels. That contract is why it cannot
        # also carry this: a field reporting the drawn strings would
        # make `file-menu-open.rules` fail with a diff of fifteen
        # labels when one of them got three characters too long, and
        # would still say nothing about *why*.
        #
        # It also covers all four popups rather than the File menu
        # alone, for the reason the `overlay` field, earlier in the manifest, covers the
        # three that declare no region: the context and spell menus
        # are in `tree` and `body` respectively, so a label spilling
        # out of either is ink in a place something was already
        # allowed to draw.
        #
        # `rules.cr` fails any frame where this is non-empty, with
        # no rules file opting in.
        j.field "menu_overflow" do
          j.array { @menu_overflow.each { |label| j.string label } }
        end
        # The file browser's hint line (ticket #200): the message in
        # full, the lines it was actually drawn as, and the band
        # they went into.
        #
        # Both halves of the message, because the failure this
        # exists to catch is the *difference* between them.
        # `#browse_hint_lines` wraps the hint to the panel and then
        # truncates at `HINT_MAX_LINES`, so a refusal that outgrew
        # its budget is still a perfectly well-formed array of
        # lines -- the last one just ends in `Footer.truncate`'s
        # `..` with the half that says what to do instead gone.
        # Nothing structural can see that without the untruncated
        # string beside it, and a golden sees it only where somebody
        # happened to photograph that panel: #195 lengthened two
        # refusals in another file for another ticket and put the
        # bug straight back, three commits after #197 was called
        # fixed.
        #
        # Emitted only while the browser is up. `#browse_hint`
        # answers for a shut panel too -- it reads `@browse_purpose`,
        # which is never nil -- and a hint reported for a frame that
        # drew none would be a rule asserting something invisible.
        if @mode == Mode::FileBrowser
          j.field "browse_hint" do
            j.object do
              j.field "full", browse_hint
              j.field "lines" { j.array { browse_hint_lines.each { |l| j.string l } } }
              j.field "bbox" do
                j.array { file_browser_hint_bounds.each { |v| j.number v } }
              end
            end
          end
        end
        # The stopped Serve panel's sentence (#420, #433), whole and as
        # drawn -- `browse_hint`'s pair above, for the same failure: the
        # wrap caps at `SERVE_INTRO_MAX_LINES` and then truncates.
        # Only while the stopped half is what the panel draws.
        if @mode == Mode::Serve && @serve_host.nil?
          j.field "serve_intro" do
            j.object do
              j.field "full", serve_intro
              j.field "lines" { j.array { serve_intro_lines.each { |l| j.string l } } }
            end
          end
        end
        # The running panel's `this machine's words` line as drawn (REVIEW
        # 2558 item 5): the words a machine asking to pair checks. Null
        # while the panel is stopped, and with identity off.
        # Under it, the line about this computer's key and its button
        # (`#manifest_serve_running`, app_serve_sign.cr).
        manifest_serve_running(j, @serve_words_drawn) if @mode == Mode::Serve
        # Which pixels of the panel's middle the frame showed (plan 285),
        # `settings_scroll`'s three numbers for the same reason: an
        # offset alone would pass a panel that had lost its fields.
        if @mode == Mode::Serve
          j.field "serve_scroll" do
            scroll = serve_scroll
            j.object do
              j.field "offset", scroll.offset
              j.field "visible", scroll.visible
              j.field "total", scroll.total
            end
          end
          # Where the field with the keyboard was drawn, and the band it has
          # to be inside (plan 285): a field that opens below the band is a
          # field somebody types into without seeing. Null when no field
          # was drawn (a link pull).
          top, band_h = serve_scroll_band
          j.field "serve_focus" do
            j.object do
              j.field "field_y", @pull_focused_field_y
              j.field "field_h", PULL_FIELD_H
              j.field "band_top", top
              j.field "band_h", band_h
            end
          end
        end
        # Pair's word check (plan 2583 PF9), while it is asked: which of
        # home's words, and the prompt as drawn. Null otherwise.
        j.field "pair_check", pair_check_manifest if @mode == Mode::Serve
        # The list and Send, wherever the Serve panel is drawn: opened, or frozen by
        # Decorate (plan 186 9b, F-b), which draws it as opened.
        write_serve_panel_manifest(j) if @mode == Mode::Serve || decorate_frozen == "panel.serve"
      end
    end
  end
end
