require "json"
require "./app"

module Burl
  module UI
    # `#write_manifest`'s sections for the CONTEXT pane, the task
    # counts, the settings panel and the find, tasks and search
    # surfaces. Split out of `app_manifest.cr`, which keeps the call
    # list that fixes the manifest's key order -- see there.
    @[Part("window")]
    class App
      private def session_file_manifest_line : String
        info = File.info?(@db.path)
        size = info ? "#{info.size} B" : "absent"
        "#{File.basename(@db.path)} #{@db.in_memory? ? "in-memory" : "on-disk"} #{size}"
      end

      # Plan 430, VERBLINKS: CALLS, USED BY and a fence's CALLS, each its
      # header and its rows as the last frame drew them, or null on a frame
      # that drew no such section -- so a rule can tell "not there" from
      # "there, and (none)". Recorded by the draw, since the database is
      # closed by the time this is written. Written between `links_out`
      # and `guidance_rows`, where `#manifest_context_pane` calls it.
      private def manifest_calls_sections(j : JSON::Builder) : Nil
        {"context_calls"       => {@drawn_calls_header, @drawn_calls},
         "context_used_by"     => {@drawn_used_by_header, @drawn_used_by},
         "context_fence_calls" => {@drawn_fence_calls_header, @drawn_fence_calls}}.each do |name, (header, rows)|
          if header
            j.field name do
              j.object do
                j.field "header", header
                j.field "rows" { j.array { rows.each { |t| j.string t } } }
              end
            end
          else
            j.field name, nil
          end
        end
      end

      # The guidance box's two answers, written after `guidance_rows`,
      # where `#manifest_context_pane` calls this. `guidance_standing` is
      # how the selected note's guidance lines stand against its stored
      # text: `none`, `same`, `lines_differ` or `not_in_force` (plan 2542,
      # REVIEW 2656). `guidance_notice` is the sentence the box draws
      # above its text, "" when it draws none (DESIGN 2658).
      private def manifest_guidance_box(j : JSON::Builder) : Nil
        j.field "guidance_standing", guidance_standing.to_s.underscore
        j.field "guidance_notice", drawn_guidance_notice
        manifest_guidance_waiting(j)
      end

      private def manifest_context_pane(j : JSON::Builder) : Nil
        # The footer's three text zones, as `#draw_footer` recorded
        # them at the moment it drew them (the truncated file string,
        # not the one it started from). Model-side ground truth for a
        # bar whose whole content is text -- a golden proves the
        # pixels, but only these can say a scenario reached
        # `writing 4.2 MB...` rather than merely something 90 pixels
        # wide in the right place.
        j.field "footer" do
          j.object do
            j.field "file", @footer_file_text
            j.field "save", @footer_save_text
            j.field "chip", @footer_chip
          end
        end
        # What is at the session's path right now, as one line:
        # `untitled.burl in-memory 34 B`, or `absent` for the size.
        # The footer cannot say this for an in-memory session, which
        # reads "no file" whatever sits at its path (A4), so a
        # scenario that seeds a stranger `untitled.burl` needs this to
        # show the stranger was there. The basename only, because the
        # directory is a scenario's random temp dir.
        j.field "session_file", session_file_manifest_line
        # How many times a refused write kept text while the notebook was
        # away, before the quit (app_replaced.cr's `@away_keeps`).
        j.field "away_keeps", @away_keeps
        # The CONTEXT column's backlink rows, as `#draw_context_pane`
        # recorded them at the moment it drew them -- the truncated
        # strings, not the titles they came from, on the same
        # contract the footer's zones keep. Model-side ground truth
        # for the one section of that column with a real query
        # behind it: a golden proves *something* is listed there,
        # only this can say the frame reached "two backlinks, these
        # two" rather than "some text of about the right width".
        j.field "backlinks" do
          j.array { @drawn_backlinks.each { |t| j.string t } }
        end
        # The history panel (plan 285 HV2): which side the column shows,
        # the HISTORY side's rows as drawn (the switch, day headings, and
        # each entry as `time title / detail [button]`), and the band's
        # words over an old version, empty when none is shown.
        j.field "context_side", @settings.context_side
        j.field "history" do
          j.array { @drawn_history.each { |t| j.string t } }
        end
        j.field "history_band", (history_band_shown? ? @history_view.try { |v| HistoryWords.band(v[0]) } : nil) || ""
        # #497's SEARCHES rows and the FILTERS rows under them, on
        # `backlinks`' contract exactly: the strings that were
        # actually inked, after truncation, so a rule reads what the
        # frame drew rather than what it was asked to draw. That is
        # the whole point for these two -- the reference row's
        # subject is what survives being fitted into 158 or 208
        # pixels, and a rule against the untruncated text would pass
        # at every width.
        j.field "searches" do
          j.array { @drawn_searches.each { |t| j.string t } }
        end
        j.field "filters" do
          j.array { @drawn_filters.each { |t| j.string t } }
        end
        # #507's saved-view band, on `searches`' contract exactly:
        # the rows the tree column actually inked, chevrons and
        # indent included, so a rule can say "two views, the first
        # expanded, showing these two filters" rather than "some
        # text at the top of the column". The chevron is in the
        # string because expanded-versus-collapsed is the one thing
        # AC 6 is about and a golden shows it as three pixels.
        j.field "views" do
          j.array { @drawn_views.each { |t| j.string t } }
        end
        # #327: how far the CONTEXT column is scrolled, in pixels
        # from the top of its content.
        #
        # Model-side ground truth for a fact the golden shows only
        # indirectly -- a scrolled column and a short note look alike
        # in a PNG -- and it is what makes `backlinks` above readable
        # now that the array reports the *visible window* rather than
        # the whole list. A rule asserting `context_scroll: 66` over
        # three backlink rows says "these three are on screen because
        # the column is scrolled", which is exactly what a wheel
        # scenario is for.
        #
        # Always emitted, including the 0 that means "it fits" --
        # `matrix_scroll`, later in the manifest, makes the same call, and a field
        # appearing only when non-zero would make its absence
        # ambiguous between "at the top" and "this build has no such
        # thing".
        j.field "context_scroll", context_scroll_offset
        # #525's guidance box, as three numbers rather than as
        # pixels.
        #
        # **Without this a scrolled box and an unscrolled one are
        # told apart only by reading the text in a PNG**, which is
        # what #327's `context_scroll` exists for one column over
        # and for the identical reason: a wheel step that does
        # nothing does it SILENTLY, and two scenarios differing by
        # several notches record byte-identical goldens. That
        # happened here too, and this field is what ended it.
        #
        # `total` and `visible` are reported beside `offset`
        # because the interesting failure is not "the offset is
        # wrong" but "the box was never told it could scroll" --
        # `max_offset` is `total - visible`, so a rule can see a
        # zero offset that had no choice from one that did.
        j.field "guidance_scroll" do
          j.object do
            j.field "offset", @guidance_scroll.offset
            j.field "total", @guidance_scroll.total
            j.field "visible", @guidance_scroll.visible
          end
        end
        # The guidance editor's buffer while it is up, empty otherwise.
        # The box draws it wrapped and scrolled, so a frame shows only
        # part of it as pixels; a paste or a cut is a claim about the
        # whole text, and this is where a rule can read it.
        j.field "guidance_edit", @mode == Mode::EditGuidance ? @guidance_editor.text : ""
        # Every caret the guidance box drew this frame, `[row, col]`, as
        # the draw loop placed it rather than where the buffer says it
        # is: the two disagree exactly when the box's wrap is missing a
        # row (BUG GUIDECARET).
        j.field "guidance_carets" do
          j.array { @drawn_guidance_carets.each { |(row, col)| j.array { j.number row; j.number col } } }
        end
        # The same, for LINKS OUT (D7, ticket #1) -- and it carries
        # a distinction no golden could: a dangling link is drawn in
        # the section colour with a `(new)` suffix, so a scenario
        # asserting `["Storage engine", "Stroage engine (new)"]`
        # proves the frame reached "one resolved, one typo" rather
        # than "two rows of about the right width in slightly
        # different greys".
        j.field "links_out" do
          j.array { @drawn_links_out.each { |t| j.string t } }
        end
        manifest_calls_sections(j)
        # GUIDANCE's rows as drawn, on `links_out`'s contract: on a
        # fork's top note the first is `from home, read-only` (plan 412,
        # F1b), a mark only the frame's text could otherwise show.
        j.field "guidance_rows" do
          j.array { @drawn_guidance_rows.each { |t| j.string t } }
        end
        manifest_guidance_box(j)
        # Plan 185 slice 3 (frames A7, C6): the ANNOTATIONS rows as drawn,
        # `| first words 3` and `| (line deleted) snapshot [x]`, and the
        # header button's label, `""` on a frame with none.
        j.field "annotations" do
          j.array { drawn_annotation_rows.each { |t| j.string t } }
        end
        j.field "annotations_toggle", drawn_annotations_toggle
        # Plan note 188, slice 6 (frame C4): the CITATIONS rows as drawn,
        # `1  A nested note`, and a missing line's with `(line missing)`.
        j.field "citations" do
          j.array { drawn_citations.each { |t| j.string t } }
        end
        # The same, for the ATTACHMENTS section (D5), and worth its
        # own field for a reason backlinks did not have: an
        # attachment row carries a *size* it derived from the
        # database (`outline.md (1.2 KB)`), so this is the only
        # ground truth that can say the column listed the right
        # files at the right sizes rather than merely that something
        # is written under that header. A shortcut's `(link)` --
        # burl kept a path, not a copy -- is likewise a distinction
        # no golden could make legible at 14px.
        # `.text`, not the whole `DrawnAttachment`: the record also
        # carries the rectangle the row was drawn into, which exists
        # for the hit test (`app_attachments.cr`) rather than for the
        # harness, and which `rules.cr` has nothing to say about that
        # the "no ink outside the declared regions" invariant does
        # not already say about the whole column.
        #
        # The armed row's `remove outline.md?` comes through here
        # unchanged, which is what lets a scenario assert the
        # confirm step itself rather than only its outcome.
        j.field "attachments" do
          j.array { @drawn_attachments.each { |a| j.string a.text } }
        end
        # Plan 418 slice 1b: the "+ copy its N pictures" rows under them.
        j.field "svg_reoffers" do
          j.array { @drawn_svg_reoffers.each { |text| j.string text } }
        end
        j.field "svg_reoffer_scans", svg_reoffer_scans
      end

      private def manifest_todo(j : JSON::Builder) : Nil
        # The TASKS section's count row, as drawn -- `3 open - 4
        # done` -- or `""` on every frame where the section is not
        # (ticket #293).
        #
        # The same reason `attachments` and `todo_labels` are here,
        # and the sharpest case of it in the column: this section is
        # *entirely* numbers. A golden can say two rows of small grey
        # glyphs appeared under LINKS OUT; it cannot say the note had
        # three tasks left rather than four, and a count that is off
        # by one looks exactly like a count that is right. The
        # scenarios asserting this line are the only thing standing
        # between "the section drew" and "the section was correct".
        #
        # The drawn string, truncation included, on `@drawn_backlinks`'
        # contract -- and the heading is deliberately *not* recorded:
        # `TASKS (7)` is `3 + 4` computed in the same expression, so
        # a field for it could only ever restate this one.
        j.field "task_counts", @drawn_task_counts
        # #296's reading-view filter, as it stood on the frame that
        # drew its button: `"hidden"`, `"shown"`, or `""` for a
        # frame with no button on it (a note with nothing finished,
        # a note with no tasks, a prose note).
        #
        # This is the field with the least competition from the
        # golden of any in this file. A frame where completed tasks
        # are hidden is a frame with *fewer rows in the body pane*,
        # and there is no pixel anywhere that distinguishes that
        # from a shorter note: a photograph of three tasks cannot
        # say whether a fourth was filtered out or was never
        # written. `completed_tasks hidden` beside
        # `task_counts 3 open - 1 done` and an unchanged `body_text`
        # is the whole claim of the ticket in three lines -- rows
        # gone, the filter is why, and the file still says what it
        # said.
        #
        # A state word and **not the button's drawn label**, which
        # is the one place this field breaks the "record what was
        # drawn" convention its neighbours keep, deliberately. The
        # label names the verb (`Show done` sits on a note that is
        # *hiding* them -- see `TaskList.filter_label`), so an
        # expectation file written in labels would read backwards on
        # every line it appeared.
        j.field "completed_tasks", @drawn_task_filter
        # The TODO section's four row labels, as drawn, or an empty
        # array on every frame where the section is not (ticket
        # #182).
        #
        # Worth a field for the reason `attachments` above is: the
        # label carries a fact the pixels only imply. `PROJECT 1/3`
        # says this control names the first of three tags on this
        # line, and a golden can say that about eleven pixels of
        # grey only by being compared with an earlier golden
        # somebody looked at. This says the count.
        #
        # `#todo_section_drawn?`, which is the same predicate the
        # draw returns on rather than a second reading of the same
        # conditions: a window too short for the section leaves it
        # out of both, and a manifest claiming labels no pixel
        # carries is exactly what this file exists to prevent.
        j.field "todo_labels" do
          j.array do
            if todo_section_drawn?
              (0...TODO_ROWS).each do |row|
                next if row == TODO_ROW_LABEL
                j.string todo_row_label(row)
              end
            end
          end
        end
        # What the two tag rows say (ticket #183), and what the tag
        # editor is showing if it is open.
        #
        # `project` and `context` are the *drawn* strings, dropped
        # tags and count and all -- `+family +urgent`, or
        # `+family (3)` in a column too narrow for three. A golden
        # says a row of small grey glyphs changed; this says the row
        # named every tag on the line, which is the whole of what
        # #183 is.
        #
        # `panel` is `""` when the editor is shut, and otherwise the
        # two sections it is offering -- so a scenario can assert
        # that clicking a chip took the tag out of REMOVE *and* put
        # it back into ADD, which is the round trip that proves the
        # panel is a view of the line rather than a list it built
        # once when it opened.
        #
        # `pairs` is the PAIRS row's drawn string (#284), on the
        # tag rows' terms -- and it is the field that says what the
        # row *left out*. `rec:1m id:7` on a line that also says
        # `due:2026-09-01` and `pri:A` is the assertion that `due`
        # went to its own row and `pri` to PRIORITY; a golden can
        # only say the box has some glyphs in it.
        #
        # `pairs_panel` is the pairs editor (#285) on `panel`'s
        # terms: `""` shut, otherwise its REMOVE chips, its SET
        # header, and the refusal it is showing if any --
        # `REMOVE rec:1m id:7 | SET | not one key:value token`. The
        # field's text and caret are `text_field`, later in the manifest, which
        # names this field while the panel is open.
        j.field "todo_tags" do
          j.object do
            shown = todo_section_drawn? && !todo_line.nil?
            bounds = todo_control_bounds(TODO_ROW_PROJECT)
            j.field "project", shown ? todo_tag_control_text(
              TodoTagKind::Project, bounds.width.to_i - TODO_LABEL_GAP) : ""
            j.field "context", shown ? todo_tag_control_text(
              TodoTagKind::Context, bounds.width.to_i - TODO_LABEL_GAP) : ""
            j.field "pairs", shown ? todo_pairs_control_text(
              bounds.width.to_i - TODO_LABEL_GAP) : ""
            j.field "panel", todo_tag_panel_summary
            j.field "pairs_panel", todo_pairs_panel_summary
            # #325's quadrant, read off the caret's line through
            # `Burl::Ike` rather than off the chips that set it --
            # so this reports what the *text* says, which is the
            # only assertion worth making about a control whose
            # whole job is to put a token on a line. `""` for a
            # task in no quadrant, for a caret on a blank line, and
            # for a note this section is not drawn on, which is
            # what all three of those frames meant.
            #
            # Not gated on the panel being open, unlike
            # `pairs_panel` above: the quadrant is a fact about the
            # line, so a scenario can assign one, close the panel,
            # and still assert what it did.
            j.field "ike", shown ? todo_ike_value : ""
          end
        end
      end

      private def manifest_settings(j : JSON::Builder) : Nil
        # The palette's model-side ground truth (ticket #166), and
        # emitted in every mode for the reason the `find` object
        # below is: "the scheme is `burl` and its `base0D` is
        # `#000000`" is a true and assertable statement about any
        # frame, and a field that only exists on some of them is one
        # nobody can rely on.
        #
        # It carries what no golden can. A theme is *all* colour --
        # two frames under two schemes are the same glyphs in the
        # same places -- so a golden proves the pixels moved and
        # cannot say which slot moved them, or that the hex a
        # scenario typed is the hex that landed, or that the editor
        # is pointed at the slot it looks like it is pointed at.
        # `slot`/`hex` describe the theme editor's selection and are
        # `-1`/`""` in every other mode, on the same
        # "empty means it was not there" convention `format` and
        # `extension` already use.
        j.field "theme" do
          j.object do
            j.field "id", Palette.current.id
            j.field "slots" { j.array { Palette.current.slots.each { |c| j.string c.to_hex } } }
            # `burl02` (null when the scheme did not choose) and the error ink
            # it resolves to, so a scenario can say which red was drawn.
            j.field "burl02", Palette.current.burl02.try(&.to_hex)
            j.field "chrome_error", Palette.current.chrome_error.to_hex
            # `burl01` (null when the scheme did not choose; it is not one of
            # `slots`) and the dark ink it resolves to, which the chrome's
            # borders and secondary text draw with (plan 186 backlog, #250).
            j.field "burl01", Palette.current.burl01.try(&.to_hex)
            j.field "chrome_dark", Palette.current.chrome_dark.to_hex
            # `burl03` (null when the scheme did not choose), and the six
            # inks as drawn, the editor's indices 17 to 22 (plan 1857, theme
            # items 5c and 5b), so `theme_slot 19 #d08a1a` can be asserted.
            j.field "burl03", Palette.current.burl03.try(&.to_hex)
            j.field "inks" { j.array { Theme::INK_COUNT.times { |i| j.string Palette.current.ink(i).to_hex } } }
            j.field "slot", @mode == Mode::ThemeEditor ? @theme_slot : -1
            j.field "hex", @mode == Mode::ThemeEditor ? theme_hex : ""
          end
        end
        # The settings panel's own rows, as values rather than as
        # pixels (ticket #205). Emitted in every mode, on exactly
        # the contract `theme` above keeps: "the font is 18 and
        # autosave is 30s" is a true statement about a frame whose
        # panel is shut, and a field that only exists on some frames
        # is one nobody can rely on.
        #
        # This is the field #205 was actually about. Six scenarios
        # exist to photograph a *changed preference*, and until this
        # there was nothing in the manifest for them to assert --
        # `settings-autosave-interval` and
        # `settings-attachment-threshold` differ from
        # `settings-open` by **87 pixels in an 8x12 box**, one digit
        # in a spinner, with the golden as the only thing standing
        # behind either of them. A golden proves a digit changed and
        # cannot say to what, and 87 pixels is exactly the size of
        # difference a font or raygui bump re-records without
        # anybody reading it.
        #
        # `theme` is deliberately not repeated here: `Palette.current.id`
        # above is the *live* palette, which is the stronger claim
        # (a scheme selected but not applied would satisfy this
        # object and not that one), and one fact wants one field.
        # What the open file pins (ADR-0040), key => value as text,
        # beside the effective values below rather than mixed into
        # them: `setting font_size 14` says what the frame shows,
        # `pinned font_size 14` says *why* -- and only the second
        # keeps meaning "this row is pinned" when the panel's layout
        # moves, which is what a pixel assertion cannot do.
        j.field "settings_pinned" do
          j.object do
            @settings.pins.each { |key, value| j.field key, value }
          end
        end
        j.field "settings" do
          j.object do
            j.field "font_size", @settings.font_size
            j.field "autosave_interval_seconds", @settings.autosave_interval_seconds
            j.field "save_on_close", @settings.save_on_close
            j.field "wrap_at", @settings.wrap_at
            j.field "attachment_link_threshold_mb", @settings.attachment_link_threshold_mb
            # #187's tab width. The stored value rather than
            # `#tab_size_clamped`, exactly as every other row here
            # is the stored value: this object is what the file
            # holds, and a rule about the clamp would be asserting
            # `Settings`' arithmetic rather than the panel's row.
            j.field "tab_size", @settings.tab_size
            # #261's thumbnail scale, the stored value for the
            # reason above. It is the one setting here whose panel
            # row does not exist yet (see
            # `#set_image_scale_percent!`), which makes this field
            # the only way a scenario can say what scale a frame was
            # drawn at. `body_images`' recorded rectangle says how
            # big the picture came out; this says what was asked
            # for, and a build that persisted the number and then
            # ignored it would satisfy exactly one of the two.
            j.field "image_scale_percent", @settings.image_scale_percent
            j.field "spellcheck", @settings.spellcheck
            j.field "keep_place", @settings.keep_place
            # #324's two frame gates, which got their panel rows in
            # #330. The stored values, like every other row here.
            #
            # These two are the reason this object earns its keep
            # twice over: `composite_frames` changes *when* a frame is
            # drawn, not what it shows, so the goldens cannot see it.
            # A scenario asserting the gate is on or off has nothing
            # but this field to assert it with.
            j.field "composite_frames", @settings.composite_frames
            j.field "idle_fps", @settings.idle_fps
            # Plan 186, REVIEW 1532 Q1 and Q5.
            j.field "animation_fps", @settings.animation_fps
            j.field "animation_stop_seconds", @settings.animation_stop_seconds
            # Plan 1857 G4: the effective level, the file's pin first.
            j.field "ground_contrast", @settings.ground_contrast
            # Whether the tree draws note ids (#354). It has no row in
            # the panel; the File menu and a chord toggle it.
            j.field "show_note_ids", @settings.show_note_ids
          end
        end
        # Which rows of the settings form are on screen (#330).
        #
        # Emitted in `Mode::Settings` alone, on the same contract
        # `settings_row` above keeps: outside that mode the key is
        # absent rather than stale, and a rule asserting it against
        # a frame with no panel fails loudly rather than matching
        # whatever the panel last did.
        #
        # **This is the fourth of the four sites that have to agree
        # about a scrolled row**, and the only one a scenario can
        # question directly. The `overlay` field, earlier in the manifest, says the
        # panel fits; the golden says what it looks like; neither
        # can say *which nine of ten rows* produced that picture, and
        # a scroll offset that was quietly stuck at 0 would satisfy
        # both. `total` rides along with `offset` and `visible`
        # because a rules file that asserted only the offset would
        # go on passing if a row were lost.
        if @mode == Mode::Settings
          j.field "settings_scroll" do
            scroll = settings_scroll
            j.object do
              j.field "offset", scroll.offset
              j.field "visible", scroll.visible
              j.field "total", scroll.total
            end
          end
          # The popup strip under the form -- its rows and **the action
          # each one dispatches** (#563 S6b).
          #
          # `menu` (`app_manifest_menus`) has carried the File menu's
          # labels since #11 and this strip has never been in the
          # manifest at all, which is why adding a row to it could not be
          # asserted by anything: `mode`, `rows` and every settings field
          # read identically with the row present and absent, and the
          # only witness was a golden.
          #
          # **The action string is emitted beside the label, and that is
          # the half a labels-only field could not carry.** #561's whole
          # subject is a drawn control whose `action:` is a typo -- lit,
          # hit-testable, and a `KeyError` at the moment somebody clicks
          # it -- and `ui/action-names-check.sh` cannot read these two,
          # because they are positional arguments to
          # `PopupMenu::Entry.new` rather than an `action:` keyword. So
          # this is where that pairing becomes checkable for this menu.
          #
          # Emitted in `Mode::Settings` alone, on `settings_scroll`'s own
          # contract directly above: outside that mode the key is absent
          # rather than stale.
          j.field "settings_menu" do
            j.array do
              settings_entries.each do |entry|
                j.object do
                  j.field "label", entry.label
                  j.field "action", entry.action
                end
              end
            end
          end
        end
      end

      # The Tracing panel's model-side ground truth (#563 S6b,
      # ADR-0044 §7).
      #
      # **Beside `manifest_settings` because these three keys live in
      # `settings.json` beside `font_size`** (ADR-0044 §4), and emitted
      # in *every* mode on exactly the contract that object keeps:
      # "tracing is off and the endpoint is empty" is a true and
      # assertable statement about a frame whose panel is shut, and a
      # field that only exists on some frames is one nobody can rely on.
      #
      # ## `state`, and why `"none"` is not `"off"`
      #
      # `Burl::Trace.tracer.health` is `nil` when no tracer has been
      # installed in this process. That is a different fact from
      # `enabled: false`, and collapsing the two would make the manifest
      # unable to tell "the person turned it off" from "the setting is
      # on and nothing is running", which is precisely the confusion
      # ADR-0044 §7 exists to prevent.
      #
      # **This used to add "which is *every* burl binary as of this
      # commit -- nothing calls `Trace.tracer=` yet", and that stopped
      # being true in the commit that merged #563.** `ui.cr`, `mcp.cr`
      # and `backend.cr` all install one when the settings say so. What
      # is still true is the part this field rests on: no *render
      # scenario* has one, because the harness hands each scenario a
      # fresh empty settings file and `ui.cr` resolves tracing above the
      # script replay. `tracing_status.cr` carries that argument in
      # full; the distinction drawn here holds either way, and would be
      # worth drawing on a machine where a tracer *is* installed.
      #
      # ## `status`, and why it is gated on the mode
      #
      # It is the sentence **as it was drawn**, wrapped and truncated by
      # the panel, recorded during the draw the way
      # `@drawn_settings_shader_message` is -- so the manifest cannot
      # disagree with the pixels about what the panel says. Outside
      # `Mode::Tracing` nothing drew it, so the key is *absent* rather
      # than stale: a rule naming it against a frame with no panel fails
      # loudly instead of matching whatever the panel last said.
      private def manifest_tracing(j : JSON::Builder) : Nil
        j.field "tracing" do
          j.object do
            j.field "enabled", @settings.tracing_enabled
            j.field "endpoint", @settings.tracing_endpoint
            # The **typed** path rather than the expanded one, matching
            # the field the panel draws: `Settings#tracing_ca_file`
            # expands `~` on the way out to OpenSSL, and a rule
            # asserting the expansion would be asserting the home
            # directory of whoever ran the harness.
            j.field "ca_file", @settings.tracing_ca_file_typed
            j.field "state", (health = Burl::Trace.tracer.health) ? health.state.to_s : "none"
            if @mode == Mode::Tracing
              j.field "status", @drawn_tracing_status
              # Which field has the keyboard. `text_field` (earlier in
              # the manifest) already says what that field *holds*; this
              # says **which of the two it is**, and the two fields'
              # contents can legitimately be equal.
              j.field "focus", @tracing_focus
            end
          end
        end
      end

      private def manifest_find_and_tasks(j : JSON::Builder) : Nil
        # Find-as-you-type's model-side ground truth. Emitted in
        # every mode, like the footer's zones and for the same
        # reason: a rule that only exists on some frames is a rule
        # nobody can rely on, and "the query is empty and found
        # nothing" is a true and assertable statement about a tree
        # frame.
        #
        # This is the only thing that can say a find frame reached
        # `postgres` with six hits under two headers rather than
        # merely "some rows in about the right place" -- and, for
        # the deliberately-empty result set, it is the *only*
        # assertion available at all, since a scenario with no
        # results has no rows for the row rules to check.
        j.field "find" do
          j.object do
            j.field "query", find_query
            j.field "scope", Find.chip_label(@find_scope)
            j.field "results", @find_results.hits.size
            # Non-nil exactly when the query was refused rather than
            # answered (a half-typed regex, an unclosed quote) --
            # see `Find.run`.
            j.field "error", @find_results.error
            # The number a Ctrl+G query named when no note has it (plan 410
            # slice 3, frame F7), else null: what `find_missing` asserts.
            j.field "missing", @find_results.missing
            # What a `:n` query says instead of a line (frames F11c, F11d).
            j.field "notice", @find_results.notice
          end
        end
        # Ctrl+F in the open note (plan 410 slice 2): whether the bar is
        # open, its query and the count it shows, and the match bands drawn
        # this frame -- the only witness a match was painted where its text
        # is, and which one was current.
        j.field "note_find" do
          j.object do
            j.field "open", note_find_open?
            j.field "query", @note_find_field.text
            j.field "label", NoteFind.label(@note_find_field.text, @note_find_matches.size, @note_find_current)
            j.field "matches", @note_find_matches.size
            j.field "bands", @drawn_note_find_bands.size
            # The Aa toggle (F12): true when matching is case-sensitive.
            j.field "case_sensitive", @note_find_case_sensitive
            j.field "current_band" do
              if b = @drawn_note_find_current
                j.array { j.number b.x; j.number b.y; j.number b.w; j.number b.h }
              else
                j.null
              end
            end
          end
        end
        # The top-level task list's model-side ground truth (#180),
        # on exactly the contract the `find` object above keeps and
        # emitted in every mode for the same reason: a field that
        # only exists on some frames is one nobody can rely on.
        #
        # It carries three things no golden can. `filter` says *which*
        # chip is lit -- a tag view and the unfiltered list are the
        # same rows in the same places with fewer of them, so a
        # photograph cannot tell "filtered to +burl" from "this file
        # only has two tasks". `tags` is the derived vocabulary,
        # which is the one part of this feature that is a computation
        # rather than a layout: it proves the chips came out of the
        # file's own text rather than out of a list somebody stored.
        # And `count` is the number the header prints, so a scenario
        # can assert the filter actually filtered.
        #
        # A frame that never opened the panel reports `all`, zero and
        # no tags, and that is honest rather than a placeholder: the
        # scan is what *opening* costs (`Burl::Tasks` prices it and
        # says so), and nothing has scanned.
        j.field "tasks" do
          j.object do
            j.field "filter", TaskList.chip_label(@tasks_filter)
            j.field "count", @tasks.size
            j.field "tags" { j.array { @tasks_tags.each { |t| j.string t.label } } }
          end
        end
      end

      private def manifest_search(j : JSON::Builder) : Nil
        # The search drawer's model side (#496, #499): whether the
        # strip is up and has the keys, and the query every control
        # rewrites -- text, kinds, match, lines, the scope chips as
        # drawn -- plus the status line. What a `.rules` file asserts
        # a `search-*` action did, without a pixel.
        j.field "search" do
          j.object do
            j.field "open", @search_open
            # Whether the drawer holds its one transient (#507): the
            # unkept search reference the last Enter produced, which a
            # new query retargets and Escape or `x` throws away.
            j.field "transient", !@search_transient.nil?
            j.field "focus", @mode == Mode::Search ? @search_focus : ""
            # The filters row (#507): the term chips as drawn, in the
            # query's order and with their `-`; whether the field has
            # replaced the button and what it holds; the completion's
            # rows as `label count`, and which is selected.
            # **Every term, not every tag**, which is why the field
            # is `terms`. A chip has been three things since the
            # `Term` union -- a tag, a `key:value` pair, a priority
            # -- and this enumerated only the first, so a pair or a
            # priority chip was drawn on screen and absent from the
            # manifest. A `.rules` file cannot assert a chip the
            # manifest does not emit, so every rule written for AC
            # 3 would have passed while the feature drew nothing:
            # green, and not evidence.
            #
            # The expectations directive is still spelt
            # `search_tags` and reads this field. That lag is
            # deliberate and scheduled: forty expectation files
            # spell it, two lanes are moving that corpus right now,
            # and a rename that moves no pixels would collide
            # textually with them for no behavioural gain.
            #
            # **It is safe to defer because the directive compares
            # the whole list.** The defect this comment is about
            # was fail-*open* -- a drawn chip absent from the
            # manifest made a rule that never mentioned it pass. A
            # name that undersells its contents is fail-*closed*:
            # `search_tags +burl` against a query also holding
            # `due:7d` fails, so no rule can read as correct while
            # ignoring a pair. A misleading label on a correct
            # assertion, not a hole.
            j.field "terms" { j.array { @search_query.terms.each { |t| j.string SearchDrawer.tag_chip_label(t) } } }
            # The grouping itself (#507 AC 3), one string per group
            # spelt `<join> <terms>`.
            #
            # **Without this, AC 3 is unassertable.** `tags` is the
            # flattened list, so `+burl, +design, @desk` is the
            # same three chips whether they are one `all` group or
            # three `any` groups -- the exact difference AC 3
            # exists to make, invisible to every rule. A golden can
            # photograph two rows and cannot say which join each
            # one carries.
            #
            # Emitted on every frame the drawer is on, empty array
            # and all: a field that exists only on some frames is
            # one nobody can rely on.
            j.field "groups" do
              j.array do
                @search_query.groups.each do |group|
                  labels = group.terms.map { |t| SearchDrawer.tag_chip_label(t) }.join(", ")
                  j.string labels.empty? ? SearchDrawer.join_label(group.join) : "#{SearchDrawer.join_label(group.join)} #{labels}"
                end
              end
            end
            j.field "filter_open", @search_filter_open
            j.field "filter_text", @search_filter_field.text
            # One row as it is drawn: the label, the count, and
            # `greyed` when it is drawn greyed (#521).
            #
            # **The suffix is the whole reason this field was not
            # enough.** Until now a row reported its label and count
            # and nothing about whether it could be accepted, so a
            # `.rules` file could assert that `(A) 1` was *listed*
            # and not that it was usable — and listed-but-greyed is
            # exactly what Paul reported. The priority gap was
            # therefore invisible to every instrument the corpus
            # has: a unit spec cannot see a colour, and a golden can
            # see it only as pixels nobody named.
            #
            # `greyed` rather than `unacceptable`, because this
            # field says what the frame drew and `search_greyed_color` is
            # the colour's own name (`app_search.cr`, the one line
            # that branches on `row.acceptable?`). A manifest
            # reporting the model's predicate through a drawing
            # channel would be answering a different question from
            # the one it is named for.
            #
            # Appended only when a row is *not* acceptable, so every
            # acceptable row keeps the string it has always had.
            # Measured before it was written: three `.rules` files
            # assert `search_picker`, six distinct rows between
            # them, and the only non-acceptable one is `(A) 1` —
            # which this same commit makes acceptable. No existing
            # expectation changes.
            j.field "picker" do
              j.array do
                @search_picker_rows.each do |r|
                  j.string "#{r.label} #{r.count}#{r.acceptable? ? "" : " greyed"}"
                end
              end
            end
            j.field "picker_selected", @search_picker_selected
            j.field "text", @search_field.text
            j.field "query", @search_query.text
            j.field "kinds" { j.array { @search_query.kinds.each { |k| j.string SearchDrawer.kind_label(k) } } }
            j.field "match", SearchDrawer.match_label(@search_query.match)
            # AC 4: case, beside the match mode rather than folded
            # into it. Emitted on every frame the drawer is on, like
            # every other field of this object -- a field that exists
            # only on some frames is one nobody can rely on.
            j.field "case", @search_query.case_sensitive
            # Whether the query opts archived notes in (#538).
            #
            # Emitted unconditionally beside `case`, on that field's
            # stated reason one line up: a field that exists only on
            # some frames is one nobody can rely on. It is also the
            # only manifest witness this feature has for the
            # *gesture* -- the band itself is a row of the results
            # document, which no manifest field reports, so the
            # toggle is assertable here and the band it produces is
            # assertable through `body_drawn`, which reports the
            # structural view line by line -- the results pane IS
            # that view, so the document's rows have been in the
            # manifest all along.
            j.field "archived", @search_query.include_archived?
            j.field "lines", SearchDrawer.lines_label(@search_query)
            j.field "scope" do
              j.array do
                search_scope_chips.each do |(place, title)|
                  j.string SearchDrawer.chip_label(title, place.exclude)
                end
              end
            end
            j.field "status", search_status
            # #500: the smart views the file holds, by title, as references.
            j.field "views" { j.array { kept_view_titles.each { |t| j.string t } } }
          end
        end
      end
    end
  end
end
