require "json"
require "./app"

module Burl
  module UI
    # `#write_manifest`'s sections for the body pane: what it drew, where
    # its links, images and chips landed, and the caret, selection and
    # view state behind them. Split out of `app_manifest.cr`, which keeps
    # the call list that fixes the manifest's key order -- see there.
    @[Part("window")]
    class App
      # `body_text` as it stood on the photographed frame, recorded by
      # `ui.cr` as it takes the screenshot. Nil until then.
      @photographed_body_text : String? = nil

      def record_photographed_body! : Nil
        @photographed_body_text = live_body_text
      end

      private def live_body_text : String
        @body_note_id ? @body_editor.text : ""
      end

      private def manifest_body(j : JSON::Builder) : Nil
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
        # Plan 430, VERBLINKS: each run of a verb's own words the body
        # drew in the verb ink, with the verb note it follows to, on
        # `body_links`' contract. A golden shows purple; this names the
        # verb, and its box is where a click follows.
        j.field "body_verbs" do
          j.array do
            @drawn_body_verbs.each do |l|
              j.object do
                j.field "target", l.target
                j.field "bbox" { j.array { [l.x, l.y, l.w, l.h].each { |v| j.number v } } }
              end
            end
          end
        end
        # The links inside embed cards, which `body_links` cannot see (a
        # card keeps only the links its source would follow; see
        # `App#card_links`), with whether
        # each was drawn dangling. Plan 188's backlog: a card must colour
        # its links as its SOURCE note does, not against the host's list.
        j.field "body_card_links" do
          j.array do
            card_links.each do |l|
              j.object do
                j.field "target", l.target
                j.field "dangling", l.dangling
              end
            end
          end
        end
        # The citation markers the body pane drew, with whether each was
        # drawn dangling: a marker is not a body link, so neither field
        # above can see its colour (`App#record_citation_marker!`).
        j.field "citation_markers" do
          j.array do
            drawn_citation_markers.each do |m|
              j.object do
                j.field "number", m.number
                j.field "dangling", m.dangling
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
        # How far the body is scrolled, in rows. A citation's click scrolls to
        # its card (plan note 188, slice 6), and a scrolled body and a short
        # one photograph alike -- `context_scroll`'s reason, one pane over.
        j.field "body_scroll", @body_scroll.offset
        # The rows the scroll is over and how many show (plan 285): the
        # note bar is drawn exactly when total exceeds visible, and an
        # offset alone cannot say whether it should be.
        j.field "body_scroll_total", @body_scroll.total
        j.field "body_scroll_visible", @body_scroll.visible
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
        # The heading above the text: the open note and its parents, root
        # first, as `#draw_path_row` names them (`#path_row_titles`). A
        # golden sees the row change and this says to which titles (plan
        # 2623 slice 2b: it follows a waiting rename).
        j.field "path_row", path_row_titles
      end

      private def manifest_body_state(j : JSON::Builder) : Nil
        # #476: where the two carets are, as the *source* that follows
        # each -- a caret's meaning is which characters it stands
        # before, and that survives a relayout and a font change where
        # a pixel does not. The reading caret only when one was drawn
        # this frame; the editor's only while editing. And the source a
        # reading selection covers, which is what Ctrl+C copies.
        j.field "read_caret_after", @drawn_read_caret ? read_caret.try { |o| source_after(o) } : nil
        # Plan 285 D1: the dimmed caret, the same way, and where it was
        # painted, so a rule can read its pixels.
        j.field "read_kept_after", @drawn_read_kept ? read_kept.try { |o| source_after(o) } : nil
        j.field "read_kept_at" do
          if at = @drawn_read_kept
            j.array { j.number at[0]; j.number at[1] }
          else
            j.null
          end
        end
        j.field "read_selection_text", read_selection_source || ""
        j.field "read_focus", read_focus?
        # #563: is this notebook open read-only because a newer burl
        # wrote it, and what the footer said about it. Two fields rather
        # than one because the *flash* is a state a scenario has to
        # assert separately -- an edit gesture that changes nothing is
        # indistinguishable from one that was never delivered unless the
        # wording is readable.
        #
        # **As drawn, not as asked**, and the difference is not
        # pedantry: `#write_manifest` runs after the window has closed,
        # `Database#close` has by then called `SchemaKnowledge.forget`,
        # and a live `#read_only?` therefore answers `false` for every
        # file. A real frame showed the footer reading
        # `read-only: written by a newer burl, upgrade to edit` beside
        # `"read_only": false` in its own manifest -- the two halves of
        # one frame disagreeing, with the half a `.rules` file reads
        # being the wrong one. Same contract as `footer.save`.
        j.field "read_only", drawn_read_only?
        j.field "read_only_message", drawn_read_only_message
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
        #
        # The buffer as photographed, not as it is when this runs:
        # `#shutdown!` runs between the two, and its keep commits a table
        # cell being typed in through this buffer (#579). Live only when
        # no frame was photographed.
        j.field "body_text", @photographed_body_text || live_body_text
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
        # The rows of that rendering drawn past the pane's right edge, as
        # `[row, extent, width]` (lane-wrapdrop): the scissor hides what
        # they lose, so the frame cannot say it and this does. Empty
        # whenever `body_drawn` is.
        j.field "body_rows_past_pane", body_rows_past_pane.map { |(row, extent, width)| [row, extent, width] }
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
        # Plan 1009's boards as this pass laid them out, and the line under
        # a board while one of its cards or columns is dragged
        # (app_board_drag.cr): what a frame's columns and cards are, in the
        # order drawn, and where a release would drop.
        j.field "boards", manifest_boards_summary
        j.field "board_drag", manifest_board_drag_summary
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
        # The row drawn raised by a hold (Open 365), or null. Emitted
        # unconditionally, so `lifted none` can tell "no row was raised"
        # from a manifest written before the field existed.
        j.field "tree_lifted", @drawn_lifted_row
        # The carried copy's drawn top-left and the pointer, or null.
        j.field "drag_copy" do
          if copy = @drawn_drag_copy
            j.object do
              j.field "x", copy[0]
              j.field "y", copy[1]
              j.field "pointer_x", copy[2]
              j.field "pointer_y", copy[3]
            end
          else
            j.null
          end
        end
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
      end
    end
  end
end
