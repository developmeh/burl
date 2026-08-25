require "json"
require "./app_draw"

module Burl
  module UI
    # `BURL_UI_MANIFEST` support (ADR-0013), split out from `app_draw.cr`
    # since it's purely render-harness plumbing, not app behaviour --
    # reopens `App` for the same reason `app_draw.cr` does: everything
    # here is state `#draw` just finished computing for the frame that
    # was actually photographed.
    class App
      # Writes a JSON record of what `#draw` actually drew for the
      # captured frame: every row's text, depth, marker and selection
      # state, plus the exact rectangles each occupies.
      #
      # This is the scene graph a vision model would otherwise have to
      # infer from the pixels. `ui.cr` owns the renderer, so it can be
      # emitted as ground truth instead — and the geometry is measured
      # with raylib's own `MeasureText` rather than recomputed from a
      # second guess at the layout, so the manifest cannot disagree with
      # the pixels about *where* things are. That is what makes it
      # usable as a map for the region rules in `ui/spec/render/rules.cr`.
      #
      # Call after the window has closed and one last time from `#draw`'s
      # last frame -- `ui.cr` writes this from the records captured on
      # the frame that was actually photographed, so the manifest and
      # the PNG describe the same frame rather than two adjacent ones.
      def write_manifest(path : String) : Nil
        colour = ->(c : Raylib::Color) { [c.r.to_i, c.g.to_i, c.b.to_i] }
        File.write(path, JSON.build(indent: "  ") do |j|
          j.object do
            j.field "window" { j.object { j.field "w", @window_w; j.field "h", @window_h } }
            j.field "panel" do
              j.object do
                j.field "x", PANEL_X; j.field "y", PANEL_Y
                j.field "w", @panel_w; j.field "h", @panel_h
              end
            end
            # Emitted rather than hardcoded in the rule checker: a theme
            # change should not quietly turn every colour assertion into
            # a lie.
            j.field "colors" do
              j.object do
                j.field "background" { j.array { colour.call(Palette.background).each { |v| j.number v } } }
                j.field "highlight" { j.array { colour.call(HIGHLIGHT).each { |v| j.number v } } }
              end
            end
            # Every region this frame is allowed to have drawn into.
            #
            # Built by `app_regions.cr` rather than here (ticket #140):
            # ADR-0024 binds decoration to these names, so the list is
            # needed on every frame of an ordinary run and not just when
            # a manifest is being written. This file is harness plumbing;
            # regions stopped being that.
            #
            # Note a name may repeat within one frame -- `body.caret` is
            # one name and N rectangles under multi-cursor. Rules that
            # want "the region called x" and expect one should say so;
            # `Regions.all_named` is the honest accessor.
            j.field "regions" do
              j.array do
                frame_regions.each do |r|
                  j.object do
                    j.field "name", r.name
                    j.field "bbox" { j.array { [r.x, r.y, r.w, r.h].each { |v| j.number v } } }
                  end
                end
              end
            end
            j.field "mode", @mode.to_s
            # The shader-trust boundary's model side (ADR-0023 §5, ticket
            # #124). A manifest that predates it reads as "no shaders,
            # not trusted, no offer", which is what every frame recorded
            # before this meant.
            #
            # `enabled` is the fact with consequences and it is reported
            # separately from `trusted` on purpose: they are the same
            # boolean today only because a trusted file always has a
            # digest, and a scenario asserting "may shaders run" should
            # be asserting the gate `#122` reads rather than one of the
            # two things it is made of.
            j.field "shaders" do
              j.object do
                j.field "count", @shader_count
                j.field "trusted", @shaders_trusted
                j.field "enabled", shader_icons_enabled?
                j.field "offer_visible", shader_offer_visible?
                # The buttons as drawn, with the rectangles a click has
                # to land in -- the same "the manifest cannot disagree
                # with the pixels about *where* things are" contract the
                # tree rows' own bboxes keep. Empty when the offer is
                # down, rather than absent, so a rule can assert the
                # emptiness.
                j.field "offer_buttons" do
                  j.array do
                    @drawn_shader_offer_buttons.each do |b|
                      j.object do
                        j.field "label", b.label
                        j.field "action", b.action
                        j.field "bbox" { j.array { [b.x, b.y, b.w, b.h].each { |v| j.number v } } }
                      end
                    end
                  end
                end
                # The settings panel's shader row (ticket #128), as it
                # was drawn -- the truncated sentence, not the one it
                # started from, on the same "report the frame that
                # happened" contract the footer's text zones keep.
                #
                # Emitted only in `Mode::Settings`, which is the only
                # mode that draws the panel, so these two can never be a
                # frame older than this one: outside that mode the keys
                # are absent rather than stale, and a rule asserting them
                # against a frame with no panel in it fails loudly
                # instead of matching whatever the panel last said.
                if @mode == Mode::Settings
                  j.field "settings_row" do
                    j.object do
                      j.field "message", @drawn_settings_shader_message
                      if b = @drawn_settings_shader_button
                        j.field "button" do
                          j.object do
                            j.field "label", b.label
                            j.field "action", b.action
                            j.field "bbox" { j.array { [b.x, b.y, b.w, b.h].each { |v| j.number v } } }
                          end
                        end
                      end
                    end
                  end
                end
              end
            end
            # The resolver's model-side ground truth (#149). A golden
            # proves the panel's pixels; only these can say the scenario
            # is looking at the *second* of two conflicts, on the block
            # it thinks, with the text it thinks on each side.
            #
            # `queued` is the **resolver's snapshot**, not a count over
            # `merge_conflicts` -- deliberately, because the panel works
            # off a snapshot (see `app_conflicts.cr` for why re-reading
            # per frame would renumber the list under the pointer). It is
            # 0 before any drain and after the last resolution, and it
            # keeps its value if the panel is escaped with rows still in
            # it, which is the honest reading of "how many this session
            # has left to show" rather than a claim about the table.
            #
            # Emitted in every scenario rather than only the ones that
            # opened the panel, so "this drain queued nothing" is an
            # assertion a clean-merge scenario can actually make.
            j.field "conflicts" do
              j.object do
                j.field "queued", conflict_count
                j.field "index", @mode == Mode::Conflicts ? conflict_position : -1
                if @mode == Mode::Conflicts && (c = current_conflict)
                  j.field "note", c.note_title || ""
                  j.field "scalar", c.scalar?
                  j.field "base", c.base_text || ""
                  j.field "mine", c.mine_text || ""
                  j.field "theirs", c.theirs_text
                end
              end
            end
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
                j.field "slot", @mode == Mode::ThemeEditor ? @theme_slot : -1
                j.field "hex", @mode == Mode::ThemeEditor ? @theme_hex : ""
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
            j.field "settings" do
              j.object do
                j.field "font_size", @settings.font_size
                j.field "autosave_interval_seconds", @settings.autosave_interval_seconds
                j.field "save_on_close", @settings.save_on_close
                j.field "wrap_at", @settings.wrap_at
                j.field "attachment_link_threshold_mb", @settings.attachment_link_threshold_mb
                j.field "spellcheck", @settings.spellcheck
              end
            end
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
                j.field "query", @find_query
                j.field "scope", Find.chip_label(@find_scope)
                j.field "results", @find_results.hits.size
                # Non-nil exactly when the query was refused rather than
                # answered (a half-typed regex, an unclosed quote) --
                # see `Find.run`.
                j.field "error", @find_results.error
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
            # The wikilink dropdown's model-side ground truth (ticket
            # #41), on exactly the contract the `find` object above
            # keeps, and needed more than that one is: this surface has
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
            # false` with an empty list, which is every frame of all 111
            # scenarios.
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
            # The `[[links]]` the *body pane* drew this frame, with the
            # rectangles their glyphs went into (ticket #17). Both
            # renderers report through it -- the structural view's laid
            # out spans and the source view's `:link` token runs -- and
            # it is the only ground truth available for the gesture
            # that came with it: a click follows a link because it
            # landed inside one of these boxes, so a scenario asserting
            # a jump can also assert that the pixel it clicked is a
            # pixel burl says it drew a link on. `rules.cr` turns that
            # into a real check by requiring every box to be inside the
            # body region and to have actually inked something.
            #
            # Empty in `Mode::EditBody`? No -- deliberately not: the
            # editor colours its links too, and recording them there is
            # what lets a scenario prove the *caret* rule (a click on a
            # link the editor owns places a caret and does not
            # navigate) rather than merely observing that nothing
            # happened.
            j.field "body_links" do
              j.array do
                @drawn_body_links.each do |l|
                  j.object do
                    j.field "target", l.target
                    j.field "bbox" { j.array { [l.x, l.y, l.w, l.h].each { |v| j.number v } } }
                  end
                end
              end
            end
            # The selection bands the body pane drew this frame, in draw
            # order (ticket #82), on exactly the contract `body_links`
            # above keeps.
            #
            # The *count* is the half no golden can assert and the half
            # the ticket is about: a selection that crosses a soft wrap
            # is several rectangles, and "two bands on two rows" is the
            # statement that the display grid was consulted rather than
            # a single buffer-column rectangle drawn from the first
            # position to the last. Multi-cursor is the same fact again
            # -- four carets selecting four occurrences are four bands,
            # and a frame that drew only the primary's looks entirely
            # reasonable until you count.
            j.field "body_selection" do
              j.array do
                @drawn_body_selection.each do |b|
                  j.array { [b.x, b.y, b.w, b.h].each { |v| j.number v } }
                end
              end
            end
            j.field "body_lines", @body_lines
            # The text the body pane is showing. Model-side (the editor's
            # buffer) rather than measured off the pixels, same as
            # `body_lines` -- what it buys is a rule that can say *which
            # note's text* is on screen, and specifically that an edit
            # typed before the selection moved away came back when the
            # selection came back. A golden proves that too, but only
            # until the next font change re-records every golden; this
            # survives that.
            j.field "body_text", @body_note_id ? @body_editor.text : ""
            # Which of `notes.format`'s five values the body pane is
            # drawing under (ticket #2, and `code` with #160). `@body_format`, which is what
            # `#draw_body_pane` actually branches on -- not the selected
            # row's column, which is the same thing for all but the
            # length of a flush and is therefore the wrong one to
            # photograph.
            #
            # Worth a field of its own for the reason `body_text` is:
            # a format switch rewrites no text and moves no row, so the
            # *only* thing a golden can see is that the same body is now
            # drawn with checkboxes instead of headings -- and a rule
            # that can say "and the model agrees it is todotxt now" is
            # what separates that from a renderer that changed its mind.
            # Empty string when no note is selected, rather than omitted,
            # so a rule naming it in the empty state fails on the value.
            j.field "format", @body_format || ""
            # The selected note's `notes.extension` (ticket #160), for
            # the reason `format` above has a field: a code note's
            # extension changes which keyword table coloured the buffer
            # and not one character of it, so the *only* thing a golden
            # can see is that the same source is now blue in different
            # places -- and a rule that can say "and the model agrees it
            # is Crystal now" is what separates that from a renderer
            # that changed its mind.
            #
            # Empty string for a note with no extension, rather than
            # omitted, so a rule naming it fails on the value the way
            # `format none` does rather than on a missing key.
            j.field "extension", @body_extension || ""
            # The rich-text spans the app is *holding*, serialised the
            # way `#flush_body!` would write them into
            # `notes.rich_spans` -- so this is the stored offsets, not
            # the display projection the frame was drawn from.
            #
            # A field of its own for the reason `body_text` is one,
            # sharpened by ticket #62. Hiding a bound link's id in a
            # richtext note means re-basing every span onto the drawn
            # text (`RichText.hide`), and the cheap way to implement
            # that is to re-base `@rich_spans` in place -- which renders
            # *correctly*, passes every pixel rule, matches the golden,
            # and silently walks the note's stored formatting 34 columns
            # left every time it is drawn. Nothing else in the harness
            # can see that; this can.
            #
            # `RichText.serialize`, not the raw array, because that is
            # exactly the string the database would receive, and empty
            # for every note that has never been styled.
            j.field "rich_spans", RichText.serialize(@rich_spans)
            # The rename field's model-side state. Both fields matter and
            # neither is visible to a golden with any confidence:
            # `rename_text` is what will be committed on Enter (the row's
            # own `title` is still the *old* name until then, which is
            # exactly the distinction worth being able to assert), and
            # `rename_select_all` is the difference between "the next
            # keystroke edits this" and "the next keystroke throws it
            # away" -- a difference a pixel diff can only see as a
            # coloured rectangle it has no way to interpret.
            #
            # Empty and false outside `Mode::Rename`, rather than
            # omitted: a rule that names them in the wrong mode should
            # fail on the value, not on a missing key.
            j.field "rename_text", @mode == Mode::Rename ? @rename_text : ""
            j.field "rename_select_all", @mode == Mode::Rename && @rename_select_all
            j.field "selected", @tree.selected
            j.field "rows" do
              j.array do
                @drawn_rows.each do |r|
                  j.object do
                    j.field "index", r.index
                    j.field "depth", r.depth
                    j.field "marker", r.marker
                    j.field "title", r.title
                    j.field "text", r.text
                    j.field "selected", r.selected
                    j.field "rendered_as", r.rendered_as
                    # **Clipped to the panel**, because the tree column
                    # is drawn inside a scissor (`app_draw.cr`) and this
                    # manifest's job is to describe ink that reached the
                    # framebuffer, not ink a draw call asked for.
                    #
                    # A title wider than its column is the only case
                    # where the two differ, and before this it reported
                    # the unclipped extent: a 66-character title
                    # measured `[10, 32, 495, 18]`, whose right edge sat
                    # 129px past a panel ending at 376, describing ink
                    # the GPU had already discarded. `rules.cr`'s
                    # "row N is inside the panel" caught exactly that --
                    # a global invariant that held across every scenario
                    # only because each demo title happens to fit.
                    #
                    # This narrows what the rectangle *claims*; it does
                    # not decide what the row *reads*. The ellipsis
                    # question `app_draw.cr` leaves open -- what a user
                    # sees on a row too narrow for its title -- is
                    # untouched, and would change the glyphs rather than
                    # this measurement.
                    #
                    # Clamped rather than dropped when a row is entirely
                    # outside: `w` floors at zero, so a rule keyed to
                    # this reads "nothing visible" instead of a negative
                    # width that would silently invert every comparison.
                    j.field "text_bbox" do
                      panel_right = PANEL_X + @panel_w
                      visible_w = { {r.text_x + r.text_w, panel_right}.min - r.text_x, 0 }.max
                      j.array { [r.text_x, r.text_y, visible_w, r.text_h].each { |v| j.number v } }
                    end
                    j.field "band_bbox" do
                      j.array { [r.band_x, r.band_y, r.band_w, r.band_h].each { |v| j.number v } }
                    end
                    # The marker's rectangle, beside the `marker` string
                    # already emitted above (ADR-0023 §4, ticket #120).
                    # That pair is the whole test story for icons: a
                    # scenario can assert *where the marker is*, not only
                    # what it says, and the hit region is what a shader
                    # icon would inherit. The ADR also names an icon id,
                    # and since ticket #123 there is one: see `icon`
                    # below, emitted from the same `DrawnRow`.
                    #
                    # Rounded ints in `[x, y, w, h]`, exactly like
                    # `text_bbox` and `band_bbox` -- one convention for
                    # every rectangle this file reports.
                    #
                    # **Omitted entirely, not emitted as null or as a
                    # zero rect, when the row drew no slot** (a find
                    # result, a row being renamed). `rules.cr` turns a
                    # missing key into a named failure for a `slot_bbox`
                    # expectation; a zero rect would instead quietly
                    # satisfy nothing and assert a rectangle at the
                    # window's corner.
                    if slot = r.slot
                      j.field "slot_bbox" do
                        j.array { [slot.x, slot.y, slot.w, slot.h].each { |v| j.number v } }
                      end
                    end
                    # What the note wears (ADR-0023 §4, ticket #123) --
                    # `notes.icon` exactly as stored, so a rule reads the
                    # namespace `Burl::UI::Icon` defines rather than some
                    # resolved form this file would have to keep in step
                    # with it.
                    #
                    # **Emitted as `""` for a note with no icon, not
                    # omitted**, and that is the opposite call from
                    # `slot_bbox` directly above on purpose. A missing
                    # slot means the row drew no marker at all, which is
                    # a structural fact about three different kinds of
                    # row; a missing icon would mean only "this note has
                    # the default", which is the overwhelmingly common
                    # case and is a *value* worth asserting. Omitting it
                    # would make `row 0 icon` unassertable for exactly
                    # the state 111 scenarios are in.
                    j.field "icon", r.icon || ""
                    # And what the frame actually put in the slot
                    # (ADR-0023 §3, ticket #122). Emitted unconditionally
                    # for the same reason `icon` is: `"marker"` is the
                    # answer for every row of every fixture here, and an
                    # answer that common is exactly the one a rule needs
                    # to be able to assert.
                    #
                    # This is the assertion that holds the trust boundary
                    # without photographing a GPU: a row whose `icon`
                    # names a shader and whose `slot_paint` is `"marker"`
                    # is a row burl declined to run GLSL for, which is
                    # the whole of ADR-0023 §5 stated in two fields.
                    j.field "slot_paint", r.slot_paint
                  end
                end
              end
            end
          end
        end)
        puts "burl: wrote manifest #{path} (#{@drawn_rows.size} rows)"
      end
    end
  end
end
