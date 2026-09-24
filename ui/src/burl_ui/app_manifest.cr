require "json"
require "./shader_feature"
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
      #
      # Cyclomatic complexity 37 against the tree's limit of 30 (#304).
      # Every branch in here is one field's "emit this if the state
      # exists", in one flat `JSON.build`; the count is the number of
      # things the manifest describes and goes up by one each time it
      # learns to describe another. Splitting it would put half the
      # scene graph's shape in a second method for no reader's benefit
      # -- the value of this method is that the whole document is
      # visible in one place.
      # ameba:disable Metrics/CyclomaticComplexity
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
                # #476: the tree's selected row, which is dimmed while the
                # reading view has the keys -- a colour of its own, so the
                # built-in row rules check what was meant to be painted.
                j.field "tree_highlight" { j.array { colour.call(read_focus? ? TREE_DIMMED_HIGHLIGHT : HIGHLIGHT).each { |v| j.number v } } }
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
            # #525's guidance row. Emitted by `app_settings.cr` rather
            # than written out here, because that is where this project
            # puts a surface's manifest support -- "one surface's own
            # state, drawing and manifest support in its own
            # reopened-class file", the split `app_shader_offer.cr`
            # states and `app_empty_state.cr` and `app_footer.cr`
            # follow.
            #
            # It was written out here first and
            # `checks.burl-shape` refused the file at 506 non-comment
            # lines against a limit of 500. The gate was right about
            # the file and the fix was not to raise it: the block was
            # in the wrong file by the project's own rule, and moving
            # it puts `app_manifest.cr` back at 491.
            write_settings_guidance_manifest(j)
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
                #
                # And only while the feature is live at all: a dormant
                # build (`shader_feature.cr`) never calls
                # `#draw_settings_shader_row`, so the two ivars below
                # would hold what they were initialised to rather than
                # what a frame drew. Absent is the honest answer for a
                # row nobody drew, and it is the *loud* one -- the
                # `settings_shaders` rule directive fails on a missing
                # key and would have quietly matched an empty string.
                if ShaderFeature::ENABLED && @mode == Mode::Settings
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
            # The floating panel this frame has up, if any, and the
            # rectangle it claims (#191, #256).
            #
            # The `regions` array above already carries most of these,
            # and this is not a duplicate of it. A region is a *licence
            # to draw* -- the "no ink outside" rule reads their union,
            # so a box that is too tall passes as long as some other
            # region covers where it spilled to, which is exactly what
            # let two panels overhang the footer for months without a
            # single scenario going red. This field is the panel's own
            # claim, on its own, with no slack added to it (the regions
            # get a pixel each side for their borders; an assertion
            # about whether something *fits* cannot afford that), so
            # `rules.cr` can measure it against the content area and
            # fail the frame.
            #
            # It also covers the three popup menus, which declare no
            # region at all: the File menu draws inside `tree` and is
            # therefore invisible to every rule in the suite. That is
            # the one #191 is about.
            #
            # Emitted as `null` rather than omitted when no panel is up,
            # so a rules file can tell "this frame has no overlay" from
            # "this manifest predates the field".
            j.field "overlay" do
              if overlay = modal_overlay
                name, bbox = overlay
                x, y, w, h = bbox
                j.object do
                  j.field "name", name
                  j.field "bbox" { j.array { [x, y, w, h].each { |v| j.number v } } }
                end
              else
                j.null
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
                  # #525. Without this the manifest cannot tell a
                  # guidance conflict from a body one, and the rules
                  # layer reads the panel's kind off exactly this
                  # object -- `rules.cr` takes `conflicts["scalar"]`
                  # into `conflict_scalar`, which three `.rules` files
                  # assert on.
                  #
                  # **No `.rules` can assert this one yet, and the
                  # reason is not cost.** A conflict scenario is built
                  # by DRIVING the app (`scenarios.tsv`'s
                  # `import-copy … merge-preview-apply`), not by
                  # seeding a row, and #525 ships no UI verb that
                  # writes guidance -- so a scripted run cannot
                  # construct a guidance conflict at all. The
                  # `rules.cr` getter and its directive are therefore
                  # NOT added here: a directive no scenario can
                  # exercise is the escape hatch #205 refuses, and the
                  # next person would inherit it by copying a
                  # neighbour.
                  #
                  # The field is written now because it is the
                  # prerequisite and it is forensic on its own -- `jq`
                  # over a manifest dir answers "which kind was on the
                  # panel" today. It becomes assertable the day #525's
                  # UI slice gives a script a way to edit guidance, and
                  # that is one getter and one `when` clause away.
                  j.field "block_set", c.block_set
                  j.field "base", c.base_text || ""
                  j.field "mine", c.mine_text || ""
                  j.field "theirs", c.theirs_text
                  # A scalar row's context half (#385), and the reason
                  # the three strings above are no longer the whole row.
                  # They render the fields still in question; this is
                  # what the note already holds from theirs, which the
                  # panel draws as one muted line naming the fields.
                  #
                  # Emitted always rather than only when non-empty,
                  # unlike `refusal` below, because "this row has no
                  # settled fields" is the assertion `conflict-cycle-row`
                  # wants to keep making -- that frame's `parent` reads
                  # as uncontested against the base and is the question
                  # anyway, which is the whole of what #385 got wrong on
                  # its first pass.
                  j.field "settled" do
                    j.array { c.settled_fields.each { |f| j.string f } }
                  end
                  # The refusal on this row (#378), reported the way the
                  # file browser's hint is and for that ticket's reason:
                  # both halves, because the failure worth catching is
                  # the *difference* between them.
                  #
                  # `#conflict_refusal_lines` wraps the sentence to the
                  # panel and folds anything past
                  # `CONFLICT_REFUSAL_MAX_LINES` into the last line,
                  # where `Footer.truncate` cuts it. A refusal that
                  # outgrew its budget is still a perfectly well-formed
                  # array of lines whose tail — the half naming the
                  # recovery — is simply gone, and nothing structural
                  # can see that without the whole sentence beside it.
                  # #195 put exactly that bug back into the browser's
                  # hint three commits after #197 fixed it, from another
                  # file, for another ticket; the sentence here lives in
                  # `backend/src/burl/conflicts.cr` and is one edit away
                  # from the same fate.
                  #
                  # Emitted only when there is one, so the invariant in
                  # `rules.cr` stays off every frame that never refused.
                  if reason = conflict_refusal
                    j.field "refusal", reason
                    j.field "refusal_lines" do
                      j.array { conflict_refusal_lines.each { |l| j.string l } }
                    end
                  end
                end
              end
            end
            # #338's queue, and its surface. Model-side ground truth for
            # a feature whose whole visible form is a 3px bar and a
            # digit: a golden proves *something* is in the gutter, only
            # this can say it is the line it should be on, carrying the
            # number of versions it should carry, attributed the way the
            # rows say.
            #
            # `marked` is the open note's marked lines in the order they
            # were drawn -- which is the order `body-conflict:N` indexes
            # -- so a scenario asserting `body_conflicts 1` and one
            # scripting `body-conflict:0` are counting the same list.
            # `queued` is the file-wide line count behind the footer,
            # emitted always so "this write collided with nothing" is an
            # assertion an ordinary scenario can make.
            j.field "write_conflicts" do
              j.object do
                j.field "queued", queued_write_conflicts
                j.field "marked", body_conflict_marks
                j.field "hover", body_conflict_hover ? true : false
                j.field "versions" do
                  j.array do
                    visible_conflict_versions.each do |row|
                      j.object do
                        j.field "n", row.number
                        j.field "origin", row.origin.to_column
                        j.field "mine", row.mine_text
                        j.field "theirs", row.theirs_text
                        j.field "base", row.base_text || ""
                      end
                    end
                  end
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
            # `matrix_scroll` below makes the same call, and a field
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
            # field's text and caret are `text_field` below, which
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
                # #324's two frame gates, which got their panel rows in
                # #330. The stored values, like every other row here.
                #
                # These two are the reason this object earns its keep
                # twice over: `composite_frames` changes *how the frame
                # was produced* -- a render texture presented with
                # `DrawTexturePro` rather than a direct draw -- and the
                # goldens are deliberately insensitive to that (#326
                # measured 241 of 255 byte-identical and the other 14
                # inside the fuzz). So a scenario asserting compositing
                # is on or off has nothing but this field to assert it
                # with.
                j.field "composite_frames", @settings.composite_frames
                j.field "idle_fps", @settings.idle_fps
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
            # question directly. The `overlay` field below says the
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
                j.field "query", find_query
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
                # field says what the frame drew and `SEARCH_GREYED` is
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
            # where the two disagree that this field exists for.
            j.field "archive_armed", armed_archive_title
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
            # #434's preview panel, so its claims are assertable rather
            # than only photographed. A golden alone would catch a
            # changed sentence as moved pixels, which is the ambiguity
            # #429 is about -- "rules green, pixels red" is also the
            # signature of a regression nobody wrote a rule for. These
            # are the four things the panel asserts about a drain that
            # has not happened, so these are the four a rule can check.
            if report = @merge_preview
              j.field "merge_preview" do
                j.object do
                  j.field "source", @merge_preview_path.try { |p| File.basename(p) }
                  j.field "notes", report.notes.size
                  j.field "blocks", report.blocks.size
                  j.field "conflicts", report.conflict_count
                  j.field "base", base_line(report)
                end
              end
            end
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
                  j.field "rows" do
                    j.array do
                      browser.entries.each_with_index do |entry, i|
                        next if i < offset || i >= offset + visible
                        j.string "#{BrowserMark.for(entry).to_s.downcase} #{entry_label(entry)}"
                      end
                    end
                  end
                else
                  j.field "open", false
                  j.field "directory", ""
                  j.field "selected", ""
                  j.field "rows" { j.array { } }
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
            # alone, for the reason the `overlay` field above covers the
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
                    # #97: whether the link was drawn as pointing
                    # nowhere. The only instrument that can say so -- a
                    # golden sees a broken rule and cannot name the link
                    # it belongs to, and in the editing view it cannot
                    # see the colour at all.
                    j.field "dangling", l.dangling
                    j.field "bbox" { j.array { [l.x, l.y, l.w, l.h].each { |v| j.number v } } }
                  end
                end
              end
            end
            # Is the pointer being offered a link or a checkbox right
            # now (#514)?
            #
            # **The one thing this app does that leaves no mark on the
            # frame.** `#update_body_link_cursor` ends in
            # `Raylib.set_mouse_cursor`, so its entire effect is the
            # shape of the OS pointer: not drawn by burl, not in a
            # screenshot, and not recoverable from a real-display pass
            # either, since the capture does not include the cursor.
            # Every other rule in the render suite reads something burl
            # painted.
            #
            # That is how a modal panel could stop suppressing it
            # without anything noticing. `#modal_overlay_bounds` is one
            # of the three things that method refuses on, and
            # `Mode::MergePreview` was absent from it, so the hand came
            # up over a link behind the merge preview and no gate in the
            # tree could have said so.
            #
            # A plain `Bool`, and deliberately the *latch* rather than a
            # fresh computation: `@body_link_cursor` exists so
            # `set_mouse_cursor` fires only on the frames the answer
            # changes on, which makes it the value the app acted on
            # rather than a second opinion about it.
            j.field "body_link_cursor", @body_link_cursor
            # The inline images the body pane drew this frame, in draw
            # order (#87), on exactly the contract `body_links` above
            # keeps -- and for a reason that is sharper here than it is
            # there.
            #
            # A golden can see that a picture is on screen. What it
            # cannot see is the difference between *no image reference
            # in this body* and *an image reference that failed and said
            # nothing*, because both are a paragraph of text. `state`
            # is what makes those two different frames: it is `"drawn"`
            # for a thumbnail and one of `TextureCache::Failure`'s
            # labels otherwise, recorded at the rectangle the apology
            # was actually drawn in. Failure is the case worth
            # asserting, and it is the case a picture cannot assert.
            j.field "body_images" do
              j.array do
                @drawn_body_images.each do |img|
                  j.object do
                    j.field "name", img.name
                    j.field "state", img.state
                    j.field "bbox" { j.array { [img.x, img.y, img.w, img.h].each { |v| j.number v } } }
                  end
                end
              end
            end
            # #93's attachment chips, in draw order, on `body_images`'
            # contract: name and state, recorded as one was drawn.
            #
            # **Deliberately not in `body_links`, though a chip's span
            # carries a `LinkTarget` like every other link here.** The
            # split is not about the type; it is about what a `.rules`
            # file asserts. `body_links 2` is a claim about how many
            # links a frame drew, and folding chips into it would make
            # that number change in scenarios that have no chip in them
            # and no opinion about attachments -- a rule quietly
            # measuring something other than what it says. So a chip is
            # its own field, and `#link_manifest_target`'s
            # `AttachmentRefs::Ref` arm exists for exhaustiveness rather
            # than for this array. See `AttachmentRefs` for the other
            # direction of this cross-reference.
            #
            # `state` is mandatory for `body_images`' reason, which that
            # field's rule states better than this comment could: a
            # frame asserting `not attached` says the reference was
            # found, was resolved, failed, and said so where a reader
            # would see it. Presence alone says none of that.
            # #364: the actions the drawn body's spans carry, in view
            # order -- `tag:+burl` for a token a click filters by.
            #
            # Beside `body_links` and `body_chips` because it is the
            # same kind of claim: what the pane drew that a click can
            # reach. It is the one of the three that says a thing is
            # **clickable** without saying where, which is what lets a
            # scenario assert a token survives the drawing changing.
            #
            # **Nothing wrote this before #364**, and a merged commit
            # message and a source comment both said it did. See
            # `app_results.cr` for the correction; this field is where
            # the claim became true.
            j.field "body_actions" do
              j.array { @body_actions.each { |a| j.string a } }
            end
            j.field "body_chips" do
              j.array do
                @drawn_body_chips.each do |chip|
                  j.object do
                    j.field "name", chip.name
                    j.field "state", chip.state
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
            # #476: where the two carets are, as the *source* that follows
            # each -- a caret's meaning is which characters it stands
            # before, and that survives a relayout and a font change where
            # a pixel does not. The reading caret only when one was drawn
            # this frame; the editor's only while editing. And the source a
            # reading selection covers, which is what Ctrl+C copies.
            j.field "read_caret_after", @drawn_read_caret ? read_caret.try { |o| source_after(o) } : nil
            j.field "read_selection_text", read_selection_source || ""
            j.field "read_focus", read_focus?
            j.field "body_caret_after", editing_body? ? source_after(body_offset_of(@body_editor.cursor)) : nil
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
            # The same body as the *view* laid it out (#309), which is a
            # different claim from `body_text` above and became one with
            # this ticket. `body_text` is the buffer, which is the file:
            # an adopted markdown checkbox line keeps its `x` and both
            # dates there and must, because burl never rewrites a line
            # to make a view tidier. This is what a reader sees, with
            # those characters suppressed -- so the pair of fields is
            # what says "the rendering changed and the note did not",
            # which is the one thing neither a golden nor `body_text`
            # can say on its own.
            #
            # Empty for the editing view and the plain path, which draw
            # no structural rendering at all.
            j.field "body_drawn", @body_drawn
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
            # The selected note's `notes.view` (ticket #325), for the
            # reason `format` and `extension` above each have a field,
            # and more sharply than either: a view switch rewrites no
            # text, moves no row and changes no colour table -- it
            # changes the *layout*, and `body_drawn` a few fields up is
            # what shows that it did. The pair is the assertion #325
            # asked for: the same `body_text`, a different `body_drawn`,
            # and the model agreeing that it is the matrix now rather
            # than a renderer having changed its mind on its own.
            #
            # Empty string for a note in its format's own rendering,
            # rather than omitted, so a rule naming it fails on the
            # value the way `extension none` does rather than on a
            # missing key.
            j.field "view", @body_view || ""
            # The quadrant a release would drop into, while #325's drag
            # is in progress, and `""` the rest of the time.
            #
            # A gesture nothing can hold still is a gesture no rule can
            # assert about, which is what `matrix-drag-hover:` exists
            # for -- and this is the model half of the same answer. The
            # outline drawn round the target says *a* quadrant was
            # marked; this says which one the app thinks it is, which is
            # the difference between a hit test that works and one that
            # is a row out and marking the neighbour.
            j.field "matrix_drag", matrix_drag_summary
            # The tree's drop target, while a reparent drag is held:
            # which row the insertion line and the outlined parent
            # describe, and the `y` each was actually drawn at. `""` on
            # every frame that drew neither. #508.
            #
            # **This is the drawing half, where `matrix_drag` above is
            # the model half, and the two are opposite on purpose.**
            # There, a correct hit test is the thing in doubt, so
            # reporting which quadrant the app believes in is the useful
            # question. Here the model was never wrong: `#insertion_index_for`
            # resolved the right row throughout #508 -- which is why the
            # drop landed where Paul aimed it -- and the drawing was a
            # band-height above it. A field saying which row the app
            # *meant* would have read identically before and after the
            # fix, and the defect would still have no name.
            #
            # So the `y` is the payload and the row index is what gives
            # it something to be checked against: `rules.cr` compares it
            # to that row's own `band_y` out of `@drawn_rows`, which is
            # two independently recorded numbers agreeing rather than one
            # number repeated. That comparison is the invariant #507
            # broke, and it holds whatever the band's height becomes --
            # where a rule pinning `line_y 83` would be a third
            # expression of the placement rule, and so the next thing to
            # go stale.
            #
            # Emitted unconditionally, as an object whose two halves are
            # nullable -- see `#build_drag_target` for why the shape
            # rather than a string is the part that matters.
            j.field "drag_target" { build_drag_target(j) }
            # Where each of #332's four quadrants is scrolled to, in
            # `Ike::QUADRANTS` order, as `"do 0 schedule 0 delegate 3
            # drop 0"`.
            #
            # A field rather than something read off `body_drawn`,
            # because the two say different things and the difference is
            # the bug this is here to catch. `body_drawn` says which
            # rows were drawn; this says which offset the model thinks
            # each cell is at -- and a wheel that moved the drawing
            # without moving the state, or the reverse, is exactly the
            # class of failure #296's click-addressing bug was. It is
            # also the only way a scenario can assert that a wheel over
            # the gutter, a rule or a header scrolled *nothing*: a frame
            # where nothing happened and a frame where the wheel was
            # never delivered are the same picture.
            #
            # Always the four, even outside the matrix, on `view`'s
            # convention two fields up: a rule naming this fails on the
            # value rather than on a missing key.
            j.field "matrix_scroll",
              Ike::QUADRANTS.zip(matrix_scroll_offsets)
                .map { |(q, n)| "#{q} #{n}" }.join(' ')
            # Which month #374's calendar is showing, as `"2026-09"`,
            # and how far its agenda is scrolled.
            #
            # Two fields for `matrix_scroll`'s reason, sharpened: the
            # month is **not a function of the note at all**. It is
            # where the reader has paged to, so a wheel over the grid
            # redraws forty-two cells with the buffer, the format, the
            # width and the view all unchanged -- and a golden of a
            # month grid is a golden of a month grid whichever month it
            # is. The header prints a name; this says which month the
            # *model* is on, which is the difference between a page that
            # worked and a header that was relabelled.
            #
            # `calendar_scroll` is the same argument about the list
            # underneath, and it is the only way to assert that a wheel
            # did **nothing** -- a notch over an agenda with nothing
            # below the fold moves it by decision, and "did not scroll"
            # and "was never delivered" are the same photograph.
            #
            # Always present, even outside the calendar, on `view`'s
            # convention above: a rule naming either fails on the value
            # rather than on a missing key.
            j.field "calendar_month", calendar_month_key
            j.field "calendar_scroll", calendar_agenda_offset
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
            # What the four toolbar buttons SAY, which no other field and
            # no golden can name (#102, criterion 5 of #3).
            #
            # A golden can witness the lit bar under a button; it cannot
            # say which button, and it cannot tell "lit because the caret
            # is in a bold run" from "lit because a bold is queued" --
            # they paint the same pixels. A rule reading this field names
            # the button and the state, so a frame that lights the wrong
            # one fails with the answer in the message instead of as a
            # rectangle somebody has to go and look at.
            #
            # Empty whenever the strip is not drawn, which is every
            # non-richtext scenario and every richtext one not in
            # EditBody. **Emitted unconditionally all the same**, on
            # `rich_spans` above's precedent: a field that appears only
            # sometimes makes "absent" and "nothing to say" the same
            # string, and this file's whole job is keeping those apart.
            #
            # Derived from each button's own `action` rather than a
            # hand-written label list, so a fifth button cannot be added
            # without appearing here.
            j.field "rich_toolbar", rich_toolbar_manifest
            # And what is QUEUED there, which the line above cannot say:
            # `bold:on` is the same string whether the caret sits in a
            # bold run or a bold is waiting for the next character. Two
            # fields because they are two claims (#102).
            j.field "rich_pending", rich_pending_manifest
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
            j.field "rename_text", @mode == Mode::Rename ? rename_text : ""
            j.field "rename_select_all", @mode == Mode::Rename && rename_select_all
            # The hand-built field that has the keyboard, whichever one
            # that is (#188, `app_text_field.cr`). One object rather
            # than a caret key per field, on the same argument the
            # router itself rests on: this is one field's state, and
            # which field it belongs to is already `mode`.
            #
            # It is here because a caret is the one thing about these
            # fields a golden photographs *and cannot assert*. The
            # caret is two pixels of drawn geometry -- there is no
            # glyph for it, the font atlas holds raylib's 95 ASCII
            # defaults and nothing else -- so a wrong caret position is
            # a two-pixel image diff that reads as noise. `caret` and
            # `anchor` are the model saying where it meant to be.
            #
            # `-1` for both in a mode with no field, on the same "empty
            # means it was not there" convention `theme` and `format`
            # use: a rule naming them in the wrong mode fails on the
            # value rather than on a missing key.
            j.field "text_field" do
              j.object do
                field = focused_field
                j.field "text", field ? field.text : ""
                j.field "caret", field ? field.caret : -1
                j.field "anchor", field ? field.anchor : -1
              end
            end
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
                    # the state every scenario in the corpus is in.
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
                    # How many notes a section row stands for (#538) --
                    # the number drawn after the Archive section's title.
                    #
                    # **Omitted when the row is not a section**, which is
                    # `slot_bbox`'s call rather than `icon`'s two
                    # paragraphs up, and for `slot_bbox`'s reason: "this
                    # row has no count" is a structural fact about every
                    # row of every fixture but one, and not a common
                    # *value* worth asserting. A `0` here would be a
                    # claim, an empty section, and a false one
                    # on every ordinary note. `rules.cr` turns the
                    # missing key into a named failure for a
                    # `row N count` expectation, so a rule written
                    # against the wrong row says which row it was,
                    # instead of comparing against a zero nobody wrote.
                    #
                    # This is the field that makes the count falsifiable
                    # at all: the drawn string is `title` plus a suffix,
                    # and a manifest that reported only `title` would
                    # leave a golden as the sole witness to the number --
                    # a golden can see that a number is drawn and cannot
                    # say it is 3 rather than 8.
                    if section_count = r.section_count
                      j.field "section_count", section_count
                    end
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
