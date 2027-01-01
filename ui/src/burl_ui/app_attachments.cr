require "raylib-cr"
require "./app"
require "./footer"

module Burl
  module UI
    # The ATTACHMENTS section of the CONTEXT column, whole: its per-frame
    # query, the row labels, the section's own drawing, the per-row hit
    # testing that drawing records, and the three verbs a hit can mean --
    # add, open, remove.
    #
    # ## Why this is not in `app_context_pane.cr`
    #
    # That file draws a column of text. Before this item it had no click
    # handling at all, tracked no per-row bounds, and its one row-drawing
    # method (`#draw_context_section`) served all three sections
    # identically because all three were the same thing: a label and some
    # strings. ATTACHMENTS has stopped being that. It now has a row grid
    # that has to be hit-testable, a trailing affordance that is not an
    # attachment, a per-row armed state that changes what a row says and
    # what colour it says it in, a file browser it opens, a subprocess it
    # launches and a delete it performs.
    #
    # None of that is "one more section". Putting it in the pane file
    # would have doubled that file while leaving the two link sections --
    # which really are still just strings -- reading as though they were
    # the same kind of thing. `app_find.cr` is the precedent followed
    # here and its split is the same shape: find-as-you-type's
    # interaction layer came out of `app_body.cr` the moment it stopped
    # being "the body pane, plus a bit", and this batch's own plan says
    # in as many words not to leave that split for later.
    #
    # What deliberately stays in `app_context_pane.cr`: the column's
    # frame (its rule, its header, its geometry constants), the two link
    # sections, and the two shared primitives this file calls into --
    # `#draw_context_row` (one truncated row of column text) and
    # `#content_h`'s bottom edge. Those are the column, not this section.
    #
    # What stays in `app.cr`: the ivars (Crystal rejects indirect
    # initialization, the constraint every reopened file works under),
    # the `@actions` entry `"add-attachment"`, the `#handle_click` /
    # `#handle_right_click` routers -- one router per gesture for the
    # whole app is the rule `#handle_click`'s own comment states, and
    # this file supplies an arm to each rather than a second entry point
    # -- and `#run_script`'s three new primitives.
    #
    # ## The interaction shape, and how much of it the mockup specified
    #
    # docs/design/mockups.html rev 2's CONTEXT frame shows exactly one of
    # the three verbs: a trailing `＋ add / drop file` row under the
    # attachment list, drawn in the disabled colour. That row is real
    # here (ASCII `+ add file`, and without "drop" -- there is no
    # drag-and-drop anywhere in this app, which the plan that scoped D5
    # lists as explicitly out of scope rather than missing).
    #
    # For open and remove the mockup shows nothing at all, so both are
    # decisions made here and stated as such:
    #
    #   - **Left-click a row opens it.** A list of files under a header,
    #     with no other affordance on the row, is a list you click. This
    #     is the only reading that does not require inventing a widget
    #     the mockup does not draw.
    #   - **Right-click arms, right-click again removes.** Not a small
    #     `x` per row: this column is 170px wide and already truncates
    #     real filenames (see `Settings::MIN_CONTEXT_PANE_W`), so a
    #     per-row target
    #     would cost every row several characters permanently to make a
    #     destructive 8px box that sits one pixel from "open this file".
    #     Not a raygui confirm button either -- raygui reads raylib's
    #     input from inside its own draw call, which makes it
    #     unscriptable (`app_find.cr#draw_find_field` gives the full
    #     reasoning), so a raygui confirm would be a destructive action
    #     no render scenario could ever reach. And not a modal dialog
    #     either: that is a heavy answer to a one-row question.
    #
    #     What is left needs no widget at all. The armed row redraws as
    #     `remove outline.md?` in red, which is a confirm step made of
    #     the column's own existing row primitive: it is visible, it
    #     names the file it is about, it is recorded in the render
    #     manifest (so a scenario can assert the armed state itself), and
    #     it is reachable by a real mouse and by `right-click:x:y` alike.
    #     A left-click while anything is armed only disarms, so the
    #     gesture that opens a file can never be the gesture that deletes
    #     one.
    @[Part("window")]
    class App
      # One attachment row as it was actually drawn: which attachment it
      # is, the text that reached the framebuffer (truncated), and the
      # rectangle it occupies.
      #
      # The same record-what-you-drew contract `DrawnRow` (app_draw.cr)
      # keeps for tree rows, and for the same purpose: `app_manifest.cr`
      # reports it as render-harness ground truth, so what the harness
      # asserts is the string that actually reached the framebuffer
      # (truncated, and `remove foo?` when armed) rather than one
      # recomputed afterwards from the model.
      #
      # Also like `DrawnRow`, it is *not* what the hit test reads --
      # `#attachment_row_at` resolves a click against the same pure
      # geometry the drawing positions rows with, which is what makes it
      # work on the frames before any draw has happened. See the geometry
      # block below.
      #
      # `index` is an index into `@attachments`, not an id: `#open_bytes`
      # and `#remove` both take a whole `Burl::Attachment`, and the list
      # is rebuilt from the database every frame, so the index is only
      # ever used to look one up in the same frame's array.
      record DrawnAttachment,
        index : Int32,
        text : String,
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32

      # Attachments get *no* marker, and that is a decision rather than
      # an omission.
      #
      # The two link markers in `app_context_pane.cr` encode a direction,
      # which is the one thing a backlink row and a link-out row cannot
      # say for themselves -- both are just a note title. An attachment
      # row is already unambiguous: it is a filename with a size after
      # it, under a header that says ATTACHMENTS. The mockup's own `📎`
      # would draw as `?` here (see the ASCII note in
      # `app_context_pane.cr`), and its ASCII stand-ins are worse than
      # nothing -- `@ ` reads as an email address or a todo.txt context,
      # `# ` as a heading, `- ` as a list bullet that the other two
      # sections would then visibly lack. Three characters of column
      # width, on a 170px column that already truncates real filenames,
      # spent on a decoration that says what the header above it already
      # said.
      CONTEXT_ATTACHMENT_MARKER = ""
      # What stands in for a size on a `Shortcut` row, whose bytes live
      # outside the `.burl` and whose `Attachment#size` is therefore nil
      # -- `Burl::Attachment`'s own comment names this as the label a
      # caller should print instead of pretending the file is 0 B. It is
      # also the one visible difference between the two storage shapes,
      # which is why it is a word and not a blank: `talk.pdf (link)` is
      # burl saying it kept a path, not a copy.
      CONTEXT_ATTACHMENT_LINK = "link"
      # What a row says when this `.burl` was exported without its
      # attachment bytes (#333, ADR-0037): `slides.pdf (2.4 MB absent)`.
      #
      # **After the size rather than instead of it**, which is the whole
      # decision this constant carries. The size is what the file still
      # knows, and it is what says how much fetching the bytes would
      # cost -- so a row that dropped it would say *less* about an absent
      # attachment than about a present one, which is exactly backwards.
      # It sits at the end of the detail, and the reason first given for
      # that was false (#343): `Footer.truncate` eats the tail of the
      # *whole string*, never only the filename, so `absent` was the
      # first thing off the end of any row whose name ran three
      # characters past `outline.md`'s. The position is still right --
      # the size is what says how much fetching would cost, so it has to
      # come before the state rather than be displaced by it -- but what
      # makes the word survive is `#attachment_label` fitting the row
      # with `Footer.truncate_keeping`, not where the word sits.
      #
      # `absent`, not `missing` and not `stripped`. git-annex and git-lfs
      # have both called this state absent for years, so the person who
      # has met either already knows what burl is claiming; `missing`
      # would say something went wrong, and nothing did.
      CONTEXT_ATTACHMENT_ABSENT = "absent"
      # The mockup's `＋ add / drop file` row, ASCII and without the half
      # of it that would be a lie (see this file's own header). Drawn in
      # the section colour rather than the row colour, which is the
      # mockup's own treatment: it is an affordance under the list, not
      # an item in it.
      CONTEXT_ATTACHMENT_ADD = "+ add file"

      # How far slice 1b's "+ copy" rows sit in from the list (frame 1b-3).
      SVG_REOFFER_INDENT = 12

      @drawn_svg_reoffers = [] of String
      # The armed row, and the whole of the confirm step. Red rather than
      # `context_text_color`, because the one thing this row has to say that
      # its words alone cannot is "this is not the state you were just
      # in".
      CONTEXT_ATTACHMENT_ARMED_COLOR = Raylib::RED

      # Which row (if any) is one right-click away from being removed,
      # and which note's list that index belongs to.
      #
      # Two ivars rather than one because an index alone is meaningless
      # the moment the list it indexes changes: selecting a different
      # note rebuilds `@attachments` from a different query, and an arm
      # left over from the previous note would point at whatever happened
      # to land in that slot. `#refresh_attachments` below checks both
      # and disarms rather than trusting either.
      #
      # Declared here with defaults rather than in `app.cr`'s
      # `initialize`: Crystal accepts a declaration-with-default from any
      # file reopening the class (`@browse_purpose` in
      # `app_file_menu.cr` is the standing precedent), and this state
      # belongs beside the gesture that sets it.
      @armed_attachment : Int32? = nil
      @armed_note_id : Int64? = nil

      # The attachments of whatever note is selected, as of this frame.
      #
      # Queried per frame in `#update`, immediately after
      # `#refresh_backlinks` and for the reasons stated there: a cache
      # would have to be invalidated from every place that can add or
      # remove one, which is precisely the "the one call site nobody
      # remembered" shape of bug this codebase keeps finding by hand.
      # It used to say here that this was "affordable for a reason of its
      # own too -- `Attachments#list`'s three-way `UNION ALL` selects
      # `sz`/`size_raw` and never `data`, so listing a note with a 60 MiB
      # attachment reads the same handful of bytes as listing one with
      # none." **That was false, and it is worth keeping the sentence that
      # was wrong** (ticket #65): not selecting a blob is not the same as
      # not paying for one. `sqlar.created_at` is declared *after* `data`,
      # SQLite lays a record's values out in declaration order, and it
      # reaches a column behind an oversized value by walking the blob's
      # whole overflow-page chain. Listing one 60 MB attachment cost 44 ms
      # -- 264% of a 60 fps frame -- against 5.87 us for a note with none.
      # Selecting such a note ran the real binary at 39-43 fps where it now
      # runs at 56-59, indistinguishable from the same file with the blob
      # present but not selected.
      #
      # **An earlier draft of this comment said "fell from 60 fps to ~30 on
      # a 16 MB one", and that was wrong** -- it was measured under a load
      # average of 28, and on a quiet box every 16 MB arm holds 60 fps. The
      # cost there is real (~4 ms a frame, and ~5.5 ms of kernel time per
      # frame removed) but it fits inside the 16.67 ms budget when nothing
      # else is competing. Frames drop once this plus the rest of the frame
      # exceeds that budget, which 60 MB does on any box and 16 MB does
      # only under load. The size at which it bites is a property of the
      # machine, not of the file alone.
      #
      # The knee is the page cache, not the file size: below
      # `PRAGMA cache_size`'s 2 MB the chain stays resident and the walk is
      # memory-only, above it every frame re-reads it. Since
      # `Settings::DEFAULT_ATTACHMENT_LINK_THRESHOLD_MB` is 50, `+ add file`
      # embeds anything up to 50 MB by default, so an ordinary 8 MB PDF sat
      # squarely in the pathological range. Attachment *count* -- the axis
      # #65 assumed -- is the minor one: one 4 MB file cost 7x what fifty
      # 1 KiB files did.
      #
      # It is affordable now because `sqlar_list_idx` covers that arm and
      # the row is never fetched (`db/schema.sql`), which is a property of
      # the index rather than of the query -- if the SELECT grows a column
      # the index does not carry, the walk comes back. Nothing here ever
      # touches a blob; that is `#open_bytes`, which only a click calls.
      #
      # **Its result is named in `App::StructuredKey`** (app_body.cr,
      # #344), which is the one thing about this method that is not
      # local to this file. `#append_image` resolves an inline
      # `![](x.png)` against `@attachments` and asks
      # `Attachment#absent?` before it asks the texture cache, so the
      # list this method replaces every frame is an input to the body
      # pane's memoised layout as well as to the CONTEXT column. Before
      # #344 it was named in neither the key nor a `forget!` call, and
      # a `burl-backend rehydrate` (#337) filling a stripped handle left
      # the two surfaces disagreeing about one file: this list had the
      # bytes and the thumbnail beside it went on drawing
      # `[image absent: x.png]`.
      #
      # It lives in this file rather than beside `#refresh_backlinks`
      # because it is now the front of this file's own pipeline (query,
      # label, draw, hit-test, act) rather than one of a pair of
      # symmetrical list queries -- and because the arm-state
      # invalidation below has to happen exactly here, on the one method
      # that learns the list has changed.
      def refresh_attachments : Nil
        id = @body_note_id
        # Re-listed only when the note or the file could have changed, on
        # `#refresh_queued_conflicts`' key; the list is SQL alone (plan
        # 1509 IDLEUPDATE). An in-memory notebook re-lists every pass.
        key = {@db, id, @db_data_version, @db.commits}
        unless db_on_disk? && key == @attachments_key
          @attachments_key = key
          @attachments = if id
                           @attachment_store.list(id)
                         else
                           [] of Attachment
                         end
        end
        # An arm is about one row of one note's list. Any change to
        # either fact retires it, rather than leaving a red `remove ...?`
        # pointing at a file the user never armed -- which, on a
        # right-click that is one pixel from confirming, is the one place
        # in this app where a stale index would actually destroy
        # something.
        if armed = @armed_attachment
          disarm_attachment! if id != @armed_note_id || armed >= @attachments.size
        end
        # Plan 418 slice 1b: the "+ copy its N pictures" rows follow the
        # list they are about.
        refresh_svg_reoffers!
      end

      # `#refresh_attachments`' key when it last listed.
      @attachments_key : {Database, Int64?, Int64, Int64}? = nil

      # --- geometry -----------------------------------------------------
      #
      # Pure functions, read by `#draw_attachments_section` below *and*
      # by the two hit tests under it, so that the rectangle a click is
      # resolved against and the rectangle the glyphs went into are one
      # computation rather than two that can drift. Same arrangement (and
      # same reason) as `app_find.cr`'s `#find_chip_bounds`, plus one
      # that is specific to this column: `#run_script` replays steps
      # *before the first frame*, so a hit test that read what a previous
      # draw had recorded would have nothing at all to read and every
      # scripted `click:x:y` into this column would silently miss.
      #
      # `app_context_pane.cr` owns the two either side of these
      # (`#context_backlinks_top`, `#context_links_out_top`) and, since
      # #493, the shape all three are built from -- `ContextSection`,
      # reached here as `#attachments_section`. The height arithmetic
      # that used to be in this file belongs to that struct now; what
      # stays is where this section sits and where its rows are.

      # Under BACKLINKS, whose height depends on how many there are.
      #
      # The `CONTEXT_SECTION_GAP` is explicit since #493. It used to be
      # folded inside `#context_section_height`, which made a section's
      # height include the air after it here while REFLOW, EXTENSION,
      # TODO and TASKS all excluded it -- see the note in
      # `app_context_pane.cr` where that method used to live.
      def context_attachments_top : Int32
        context_backlinks_top + backlinks_section.height(ROW_HEIGHT) +
          CONTEXT_SECTION_GAP
      end

      # One `ROW_HEIGHT` taller than a link section with the same number
      # of rows: the `+ add file` row is under the list whether the list
      # is empty or not. It is `ContextSection#trailing_rows` now rather
      # than an addition made here, so the drawing above and the hit
      # tests below cannot compute this section's height two ways.
      #
      # **Excludes the trailing gap**, unlike the method it replaced.
      def context_attachments_height : Int32
        attachments_section.height(ROW_HEIGHT)
      end

      # The top of attachment row `index` -- also, at `index == 0`, where
      # the `(none)` row goes when there are none.
      def attachment_row_y(index : Int32) : Int32
        context_attachments_top + ROW_HEIGHT + (index + svg_reoffers_above(index)) * ROW_HEIGHT
      end

      # Slice 1b's "+ copy its N pictures" rows sit under their SVG's row
      # (frame 1b-3, approved as drawn), so every attachment row below one
      # is a row lower: this counts them above attachment `index`.
      private def svg_reoffers_above(index : Int32) : Int32
        @svg_reoffers.count { |r| (@attachments.index(r.svg) || index) < index }
      end

      # `+ add file`, under everything else the section draws.
      #
      # Off `ContextSection#first_trailing_row` since #493 rather than
      # `{@attachments.size, 1}.max`, which was the same number only
      # while nothing could come between the rows and the offer. A bound
      # puts `... N more` there, and a chevron takes the whole lot away
      # -- so the offer's row is the section's arithmetic now, and the
      # `|| 0` is unreachable in practice because this is only called
      # from a draw that has already returned on a collapse.
      def add_attachment_row_y : Int32
        section = attachments_section
        context_attachments_top + (section.first_trailing_row || 0) * ROW_HEIGHT +
          svg_reoffer_rows_shown(section) * ROW_HEIGHT
      end

      # Slice 1b's "+ copy" rows (1b-3), between the list and `+ add file`:
      # trailing rows of the section, so its height and the offer below
      # them come from the same arithmetic. None while the section is
      # collapsed, which takes its trailing rows away.
      private def svg_reoffer_rows_shown(section : ContextSection) : Int32
        shown_svg_reoffers(section).size
      end

      # The "+ copy" rows whose SVG is among the rows shown, with the
      # index of that SVG's row.
      private def shown_svg_reoffers(section : ContextSection) : Array({Int32, Int32})
        rows = [] of {Int32, Int32}
        @svg_reoffers.each_with_index do |reoffer, k|
          at = @attachments.index(reoffer.svg)
          rows << {k, at} if at && at < section.shown_rows
        end
        rows
      end

      # Straight under its SVG's row (frame 1b-3).
      def svg_reoffer_row_y(svg_index : Int32) : Int32
        attachment_row_y(svg_index) + ROW_HEIGHT
      end

      # --- labels -------------------------------------------------------

      # One attachment as one row: `outline.md (1.2 KB)`, or
      # `talk.pdf (link)` for a shortcut.
      #
      # `Footer.human_size`, not a second size formatter. It is already
      # the answer to "how does burl write a byte count for a human" (it
      # is what the footer's own file zone prints), it is raylib-free and
      # specced, and -- the part that actually matters -- it is the same
      # units `Attachments#add_file`'s link threshold compares against,
      # so a file this column calls `3.0 MB` is the same 3.0 MB the
      # setting decides about.
      # ## Fitted here rather than by the column (#343)
      #
      # Both methods below take the row's width and hand it to
      # `Footer.truncate_keeping`, so what comes back already fits.
      # `#draw_context_row` still truncates whatever it is given and
      # still reports what it drew -- that is the belt this is the brace
      # to, and it is what the manifest reads -- but for these two rows
      # it now has nothing left to cut.
      #
      # It has to happen here because *which part is elastic* is a fact
      # about the sentence, and the column draws six kinds of row. A
      # backlink is a note title and is one thing; an attachment row is
      # a name plus a fact about the name, and only the code that built
      # it knows which is which. `#context_row_width` is asked for the
      # number so there is still exactly one copy of it.
      #
      # ADR-0037 SS6 believed this was already happening -- it put
      # `absent` at the end of the row *because* `Footer.truncate` "eats
      # the tail of the filename and never the parenthesis". It does
      # not; it eats the tail of the whole string. The layout decision
      # was right and the reason given for it was wrong, and the wrong
      # reason is what this restores.

      # One attachment as one row: `outline.md (1.2 KB)`,
      # `talk.pdf (link)` for a shortcut, or `slides.pdf (2.4 MB absent)`
      # for one whose bytes were left behind.
      #
      # `Footer.human_size`, not a second size formatter. It is already
      # the answer to "how does burl write a byte count for a human" (it
      # is what the footer's own file zone prints), it is raylib-free and
      # specced, and -- the part that actually matters -- it is the same
      # units `Attachments#add_file`'s link threshold compares against,
      # so a file this column calls `3.0 MB` is the same 3.0 MB the
      # setting decides about.
      #
      # **The parenthesis is the fixed part and the filename is the
      # elastic one**, which is #343. `test-card.png (3.1 KB absent)`
      # does not fit a 170px column and used to draw
      # `test-card.png (3.1 KB abse..` -- a light copy's stripped
      # attachment rendered indistinguishable from a whole one, three
      # characters of filename away from the demo fixture's own
      # `outline.md` that had made it look correct. It now draws
      # `test-c.. (3.1 KB absent)`.
      #
      # The name is what gets sacrificed, on which half is recoverable.
      # A reader who has lost characters off a filename can get them
      # back by clicking the row (the footer names the file in full) or
      # from `burl_attachment_list`; a reader who has lost `absent` has
      # no way to find out at all short of clicking a row that looks
      # like it does not need clicking. The same argument applies, less
      # sharply, to `(link)` and to a plain `(3.1 KB)`: a row that lost
      # its size still says the file is there, so those two were never
      # the bug -- but they are the same sentence and there is no reason
      # to fit them by a different rule.
      private def attachment_label(attachment : Attachment, max_w : Int32) : String
        Footer.truncate_keeping(
          CONTEXT_ATTACHMENT_MARKER, attachment.filename, " (#{App.attachment_detail(attachment)})", max_w
        ) { |s| measure_text(s, CONTEXT_FONT_SIZE) }
      end

      # The parenthesis of a row: its size, `link` for a shortcut made
      # here, or `on <machine>` for one a drain brought in (D2, ADR-0055
      # section 3), with `absent` after a size whose bytes were left behind.
      def self.attachment_detail(attachment : Attachment) : String
        if origin = attachment.origin
          return "on #{Burl::Identity::Link.display_name(origin)}"
        end
        size = attachment.size
        detail = size ? Footer.human_size(size) : CONTEXT_ATTACHMENT_LINK
        attachment.absent? ? "#{detail} #{CONTEXT_ATTACHMENT_ABSENT}" : detail
      end

      # The armed row's text. The verb goes *first* so that truncation --
      # which this column does constantly, at 170px -- eats the filename
      # rather than the question: `remove some-very-long-na..` still says
      # what the next right-click will do, where `some-very-long-na..`
      # with the verb cut off would not. The size is dropped for the same
      # reason: an armed row is a question, and how big the file is is
      # not part of it.
      #
      # #343 gave it the same treatment as the row it replaces, which
      # the ticket asks for by name: the `?` is now kept as well as the
      # verb, so a long name draws `remove some-very-long-n..?` rather
      # than `remove some-very-long-na..`. The question mark is small
      # and it is the punctuation that makes this a question rather than
      # a statement about what just happened, which is the one reading
      # an armed row must not invite. Nothing shipped changes: `remove
      # outline.md?` fits, and `attachment-arm-remove` still asserts it
      # unaltered.
      private def armed_attachment_label(attachment : Attachment, max_w : Int32) : String
        Footer.truncate_keeping("remove ", attachment.filename, "?", max_w) do |s|
          measure_text(s, CONTEXT_FONT_SIZE)
        end
      end

      # --- drawing ------------------------------------------------------

      # The ATTACHMENTS section: its label, a row per attachment, an
      # explicit `(none)` when there are none, and the `+ add file` row
      # under all of it.
      #
      # Its own method rather than a call into `#draw_context_section`,
      # which it deliberately still resembles line for line. The
      # differences are exactly the ones that made this a separate item:
      # every row's colour and text depend on whether it is armed, every
      # row has to be recorded for the manifest as a rectangle rather
      # than a string, and the section has a trailing row that is not one
      # of its items. Threading three more parameters through the shared
      # method to express that would have made the two link sections pay
      # -- in parameters they always pass nil for -- for a shape only
      # this section has.
      private def draw_attachments_section(x : Int32) : Nil
        # Before any early return, so a collapsed section reports none.
        @drawn_svg_reoffers.clear
        top = context_attachments_top
        # Clipped per row at both edges since #327, exactly as
        # `#draw_context_section` is and for the reason stated there: the
        # label can be scrolled off the top while its rows are on screen,
        # so a `return` on the label would delete a section the reader
        # had scrolled to. `#draw_context_pane`'s scissor holds the
        # half-rows at either edge.

        # The heading is `ContextSection#header_text` since #493 -- the
        # chevron, the label and the count in one place shared with every
        # other section, instead of the local `(n)` this file used to
        # build. The rule it kept is now that shape's: a count only where
        # there is something to count, because `(0)` beside a `(none)`
        # row would be the same fact twice.
        section = attachments_section
        if context_band_visible?(top, ROW_HEIGHT)
          draw_context_row(x, top, section.header_text, context_section_color,
            CONTEXT_SECTION_FONT_SIZE)
        end

        # A closed chevron takes the rows, the `(none)` placeholder and
        # `+ add file` with it. The offer goes too, deliberately: it is a
        # control belonging to a section that is not on screen, and
        # `#attachment_row_at` resolves clicks off this same section, so
        # leaving it drawn would leave it clickable at a row the reader
        # cannot see.
        return if section.collapsed?

        if @attachments.empty?
          # Kept even though `+ add file` follows it and would arguably
          # imply the same thing. `(none)` is the answer to "what is
          # attached", which the two sections above this one both give in
          # exactly these words; `+ add file` is an offer. Dropping the
          # first would make this the one section in the column with no
          # empty state, to save 22px.
          empty_y = attachment_row_y(0)
          draw_context_row(x, empty_y, CONTEXT_EMPTY, context_section_color) if context_band_visible?(empty_y, ROW_HEIGHT)
        else
          armed = @armed_attachment
          # `#shown_rows`, not `@attachments` -- the bound is applied
          # here and nowhere else, so the rows drawn and the rows
          # `#attachment_row_at` resolves a click against come from one
          # number in one place.
          @attachments.first(section.shown_rows).each_with_index do |attachment, i|
            # Off the bottom ends the loop; off the top skips one row.
            # The hit test below refuses exactly the rows this skips, on
            # the same `#context_band_visible?`, so a click can never
            # resolve to one that was not drawn.
            y = attachment_row_y(i)
            break if y >= content_h
            next unless context_band_visible?(y, ROW_HEIGHT)
            is_armed = armed == i
            # Both labels are fitted to the row before it is drawn (see
            # the block above `#attachment_label`), against the width
            # `#draw_context_row` would have truncated them at -- asked
            # for rather than restated, so there is one copy of it.
            row_w = context_row_width(x)
            text = is_armed ? armed_attachment_label(attachment, row_w) : attachment_label(attachment, row_w)
            color = is_armed ? CONTEXT_ATTACHMENT_ARMED_COLOR : context_text_color
            drawn = draw_context_row(x, y, text, color)
            # The row grid is a pure function of the layout (see the
            # geometry block above), so what this records is the *text*
            # ground truth `app_manifest.cr` reports -- after truncation,
            # exactly as the footer's three zones and `DrawnRow` do. The
            # rectangle rides along for the same reason `DrawnRow`'s
            # does: the manifest describes where things are, and a rule
            # that wants to know whether a row actually inked pixels
            # needs the box to look in.
            @drawn_attachments << DrawnAttachment.new(
              index: i, text: drawn,
              x: x, y: y, w: @window_w - x, h: ROW_HEIGHT)
          end
        end

        # `... N more` between the last attachment and the offer, which
        # is where `ContextSection#first_trailing_row` puts the offer:
        # the overflow belongs to the list, and `+ add file` is under
        # the whole section rather than under the rows on screen.
        overflow_y = top + ((section.overflow_row || 0) + svg_reoffer_rows_shown(section)) * ROW_HEIGHT
        draw_context_overflow_row(x, overflow_y, section)

        # Plan 418 slice 1b (frame 1b-3): "+ copy its N pictures", indented
        # under its SVG, for each SVG with pictures still to copy.
        shown_svg_reoffers(section).each do |(k, at)|
          row_y = svg_reoffer_row_y(at)
          next unless context_band_visible?(row_y, ROW_HEIGHT)
          @drawn_svg_reoffers << draw_context_row(x + SVG_REOFFER_INDENT, row_y,
            svg_reoffer_label(@svg_reoffers[k]), context_text_color)
        end

        add_y = add_attachment_row_y
        draw_context_row(x, add_y, CONTEXT_ATTACHMENT_ADD, context_section_color) if context_band_visible?(add_y, ROW_HEIGHT)
      end

      # --- hit testing --------------------------------------------------
      #
      # Full-width bands (`@panes.context.contains_x?(px)`) rather than
      # the measured text width, because a 170px column of short
      # filenames would otherwise be mostly dead space between clickable
      # words. The x test asks the pane Clay placed (#217) rather than
      # `@context_pane_x` directly, but the y bound below it stays
      # hand-rolled: each row's top depends on which index it is, which
      # a single `Rect#contains_y?` cannot express. Both refuse a row the
      # drawing refused, on the same `content_h` test, so a click can
      # never land on a row that is not on screen -- the same guard
      # `#handle_tree_click` carries against the footer, for the same
      # reason.

      private def attachment_row_at(px : Int32, py : Int32) : Int32?
        return nil if @attachments.empty?
        return nil unless @panes.context.contains_x?(px)
        # Walked rather than divided: a "+ copy" row (slice 1b) can sit
        # between two attachment rows, and a click on it is not either.
        attachments_section.shown_rows.times do |index|
          y = attachment_row_y(index)
          next unless py >= y && py < y + ROW_HEIGHT
          return context_band_visible?(y, ROW_HEIGHT) ? index : nil
        end
        nil
      end

      private def svg_reoffer_row_at(px : Int32, py : Int32) : Int32?
        return nil unless @panes.context.contains_x?(px)
        shown_svg_reoffers(attachments_section).each do |(k, at)|
          y = svg_reoffer_row_y(at)
          return k if context_band_visible?(y, ROW_HEIGHT) && py >= y && py < y + ROW_HEIGHT
        end
        nil
      end

      private def in_add_attachment_row?(px : Int32, py : Int32) : Bool
        return false unless @panes.context.contains_x?(px)
        y = add_attachment_row_y
        return false unless context_band_visible?(y, ROW_HEIGHT)
        py >= y && py < y + ROW_HEIGHT
      end

      # --- clicks -------------------------------------------------------

      # A left-click anywhere in the CONTEXT column, routed here by
      # `App#handle_click` -- the one router a real press, a click-away
      # out of `EditBody` and `#run_script`'s `click:x:y` all go through.
      #
      # Three outcomes and a deliberate fourth of nothing: the add row
      # opens the file browser, an attachment row opens that attachment,
      # a click anywhere else in the column (a BACKLINKS row, a section
      # header, the blank below the sections) does nothing at all. That
      # last one is not an oversight -- BACKLINKS and LINKS OUT rows are
      # deliberately not clickable yet (following a backlink is D7's
      # navigation work), and until this item a click in this column fell
      # through to `#handle_tree_click`, which cheerfully resolved its y
      # into a *tree* row and selected it. Clicking a backlink to select
      # an unrelated note was the behaviour that replaced.
      def handle_context_click(px : Int32, py : Int32) : Nil
        return if py >= content_h
        # #327: the header does not scroll, and its one control is the
        # `CONTEXT | HISTORY` switch (plan 285 HV2), asked first. A
        # control clipped *under* the header still has a rectangle up
        # there, and `Button#hit?` answers for rectangles, so one guard
        # at the column's one click entry point keeps the eight things
        # below from answering for it.
        return if handle_context_switch_click(px, py)
        return if py < context_view_top
        # The thumb takes its own press. Without this the drag would also
        # be routed as an ordinary click, and since `#context_list_row_at`
        # bands x through `@panes.context.contains_x?` -- which the track
        # is inside -- grabbing the thumb over a backlink row would
        # navigate away from the note before the drag began.
        return if on_context_scrollbar?(px, py)
        # A left-click while something is armed spends itself on
        # disarming. Opening the file under the pointer instead would
        # mean the row that says `remove outline.md?` in red does
        # something completely unrelated when clicked, and disarming
        # *and* opening would make the escape hatch a side effect of the
        # action it exists to be an alternative to.
        if @armed_attachment
          disarm_attachment!
          return
        end
        # The HISTORY side has its own rows, and none of the sections'.
        if history_side?
          handle_history_click(px, py)
          return
        end
        # #158's REFLOW buttons (`app_reflow.cr`), which are a fourth row
        # grid in this column and are disjoint from the other three -- so
        # the order between them is arbitrary, exactly as it is for the
        # link sections below.
        return if handle_guidance_context_click(px, py)
        return if handle_reflow_click(px, py)
        # #160's EXTENSION buttons (`app_code.cr`), which occupy the same
        # band REFLOW does and can never be visible at the same time --
        # so asking both in turn is one question, not an ordering.
        return if handle_extension_click(px, py)
        # #178's TODO controls (`app_todo_context.cr`), in the same band
        # again and mutually exclusive with both by format -- so asking
        # all three in turn is one question, not an ordering. This one
        # also swallows a click while its calendar or one of its
        # dropdowns is open, which is why it is asked before the row
        # grids below: an open list is over them.
        return if handle_todo_click(px, py)
        # #493's chevron, and it sits **below `#handle_todo_click` and
        # above the row grids**, which is an ordering rather than a
        # preference. Both neighbours were measured rather than reasoned
        # about, and the first arrangement had it at the top and was
        # wrong.
        #
        # Below the three control handlers, because TODO's calendar, tag
        # panel and pairs editor are *floating* -- they are anchored
        # under their own row and overhang downwards, across whatever
        # section is beneath them. `#handle_todo_click`'s own comment
        # already states the rule ("an open list is over them"), and a
        # header check above it broke `todo-tag-chip-clicked`: its
        # `click:650:360` lands on the open tag panel and on the TASKS
        # header at one and the same pixel, and the chevron stole it.
        # A section collapsed instead of a chip being removed, which is
        # the shape of every "an overlay is not in the z-order" bug.
        #
        # Above the row grids, because a *collapsed* section's header
        # sits exactly where the section below it used to start, so
        # asking the lists first would resolve the click against a
        # section that is no longer there.
        # Plan 185 slice 3: [expand all] sits ON the ANNOTATIONS header row,
        # so it is asked before the chevron, which claims the whole row.
        return if handle_annotations_toggle_click(px, py)
        if section = context_section_header_at(px, py)
          toggle_context_section!(section)
          return
        end
        # `... N more`, on the same terms: under the bound rather than
        # under the section, so only the list it belongs to can claim it.
        if section = context_overflow_row_at(px, py)
          expand_context_section!(section)
          return
        end
        # #497's reference rows, with the other section row grids and
        # after the chevron above -- a header is row 0 of its section and
        # a reference is row 1 or later, so the two bands are disjoint and
        # this is placement rather than precedence. After
        # `#handle_todo_click` for the reason the chevron is: TODO's
        # floating panels overhang downwards across whatever is beneath
        # them, and an open list is over everything.
        return if handle_searches_click(px, py)
        # #364's chips, with the reference rows above them: both are row
        # grids in this column and their bands are disjoint, so this is
        # placement beside its neighbour rather than precedence over it.
        return if handle_filters_click(px, py)
        # #296's show/hide-completed button (`app_context_pane.cr`),
        # which is *not* in that band: it is the last row of the TASKS
        # section, under whichever of the three above is drawn. Asked
        # here with them rather than with the row grids below because it
        # is a button and they are lists, and because the three link
        # sections cannot claim it -- each of those bands its clicks by
        # its own row count and stops.
        return if handle_tasks_filter_click(px, py)
        # TASKCARET: the counts row's `N open` goes to the first open task.
        return if handle_tasks_open_click(px, py)
        # #325's Matrix/List button: the row under it, the same kind of
        # control -- a lens over this note's tasks -- and asked here for
        # the same reason.
        return if handle_matrix_view_click(px, py)
        # The view-menu button beside it (#403, #441), same shape.
        return if handle_view_menu_button_click(px, py)
        if in_add_attachment_row?(px, py)
          @actions["add-attachment"].call
          return
        end
        if index = svg_reoffer_row_at(px, py)
          reopen_svg_offer!(index)
          return
        end
        if index = attachment_row_at(px, py)
          open_attachment(index)
          return
        end
        # D7: the two link sections navigate. Checked after the
        # attachment arms above and before nothing at all -- the three
        # row grids are disjoint bands of the same column, so the order
        # between them is arbitrary; what is not arbitrary is that a
        # click landing on none of them still does nothing, which is
        # what the bare `return` on each arm keeps true.
        if index = backlink_row_at(px, py)
          if note = @backlinks[index]?
            navigate_to!(note.id)
          end
          return
        end
        # Plan 185 slice 3: an ANNOTATIONS row scrolls to its line, and an
        # orphan's `[x]` dismisses it (its header button is asked above).
        return if handle_annotations_click(px, py)
        # Plan note 188, slice 6: a CITATIONS row scrolls to its card.
        if number = citation_row_at(px, py)
          scroll_to_citation!(number)
          return
        end
        # Plan 430, VERBLINKS: CALLS, USED BY and a fence's CALLS, under
        # TASKS. Disjoint from every band above, like the rest.
        return if handle_calls_click?(px, py)
        if index = links_out_row_at(px, py)
          # Only the resolved rows are notes to go to. A dangling row is
          # dimmed text naming something that does not exist yet, and it
          # is deliberately inert rather than being wired to "create it"
          # -- that is a real feature (with a parent to choose and a
          # title to confirm) and not a side effect a single click on a
          # list should have.
          if note = @links_out[index]?
            navigate_to!(note.id)
          end
        end
      end

      # A right-click in the CONTEXT column: arm the row under the
      # pointer, or -- if it is already armed -- remove it.
      #
      # One button, one gesture repeated, with a visible and differently
      # coloured question in between. See this file's header for why not
      # a per-row `x`, not raygui and not a modal dialog.
      def handle_context_right_click(px : Int32, py : Int32) : Nil
        return if py >= content_h
        # #494's `Show 5 / 10 / 20 / all`, asked before the arming below.
        #
        # It returns `false` over an unbounded section's header and over
        # everything that is not a header at all, so this is one question
        # rather than an ordering -- a header row and an attachment row
        # are disjoint bands, the way every other pair in this column is.
        #
        # **Before the disarm**, which is the one interaction worth
        # stating: an armed attachment plus a right-click on a header
        # would otherwise spend the gesture on disarming and never open
        # the menu. Opening it *and* disarming would make the escape
        # hatch a side effect of an unrelated action, which is the
        # argument `#handle_context_click` already makes about its own
        # armed branch. The menu wins, the arm survives, and the next
        # click anywhere disarms as it always did.
        return if open_section_menu_at(px, py)
        index = attachment_row_at(px, py)
        # A right-click on anything else in the column -- the add row, a
        # backlink, the empty space -- disarms rather than being ignored,
        # so "I did not mean that" is any click at all rather than a
        # gesture the user has to know about.
        unless index
          disarm_attachment!
          return
        end
        if @armed_attachment == index
          remove_attachment(index)
        else
          arm_attachment!(index)
        end
      end

      # --- the three verbs ----------------------------------------------
      #
      # Private, and reached from the click handlers above; `#remove` is
      # also reached from `App#run_script`'s `remove-attachment:n` step,
      # which is in the same (reopened) class and so can call a private
      # method with an implicit receiver. That step takes an argument, so
      # it cannot be an entry in the zero-argument `@actions` table --
      # the same constraint `click:x:y` and `type:text` work under. What
      # a script skips is the hit test, not the verb; `click:x:y` covers
      # the hit test itself, so between the two every step of the real
      # path is scripted and none of it is reimplemented.
      #
      # **`#open_attachment` is now reached a third way** (#87): through
      # `@actions["open-attachment:<i>"]`, which is what an inline
      # image's span carries and what the scripted step resolves since it
      # stopped being a special case. Its bound is
      # `App::MAX_ATTACHMENT_OPENS`, and `app_actions.cr` records why the
      # argument that kept it out of the table stopped applying.

      private def arm_attachment!(index : Int32) : Nil
        @armed_attachment = index
        @armed_note_id = @body_note_id
      end

      # Called from `#refresh_attachments`, from both click handlers,
      # from `App`'s one `"escape"` action, and from the two verbs
      # themselves. Public because `"escape"` (`app_actions_modes.cr`)
      # reaches it -- the same reason `#handle_context_click` is.
      def disarm_attachment! : Nil
        @armed_attachment = nil
        @armed_note_id = nil
      end

      # Hands an attachment to the OS's default handler.
      #
      # **Linux only, stated rather than detected.** `xdg-open` and
      # nothing else: burl is a Linux desktop app today (every nix/GL/X11
      # gotcha in HANDOFF.md is about that one platform), and building
      # `open`/`start` fallbacks for platforms nothing has ever run on
      # would be untested code claiming portability burl has not earned.
      # This is the first process burl has ever launched -- confirmed by
      # grepping the whole repo for `Process.` before writing it, not
      # assumed from the plan.
      #
      # A shortcut launches its own path directly, with no extraction: it
      # *is* a file on the user's filesystem, which is the entire point
      # of the tier, and copying it to /tmp first would hand the handler
      # a detached duplicate of a file the user expects to be able to
      # edit in place.
      # An absent attachment is answered here rather than by
      # `#extract_attachment`, and the two are not the same refusal
      # (#333, ADR-0037). `Attachments#open_bytes` raises `AbsentError`
      # and this could have caught it -- but then the app would be
      # learning what it already knows: the row this method is holding
      # was drawn a frame ago with `absent` in it, out of the same
      # `Attachment` that says so. Discovering it from an exception is
      # the "inferred from a failed read" shape ADR-0037 exists to
      # avoid, and it would put a `begin`/`rescue` around the write of a
      # temp file whose *other* failures are real ones.
      #
      # It says so out loud rather than doing nothing, on
      # `app_attachments.cr`'s own precedent -- `could not attach "x"`
      # was the first gesture in this app to fail with a sentence
      # instead of silence, and a click that appears to do nothing is
      # indistinguishable from a click that missed the row.
      # The CONTEXT column's half: a row index into the list it drew.
      #
      # Split from the value-addressed half below in #93, because a body
      # chip names an attachment by *destination* and has no index to
      # offer -- it resolves to an `Attachment` and opens that. One
      # method taking either would be a method whose argument means two
      # things; two methods sharing a body is the honest shape, and it
      # keeps this one's bounds check where it belongs, with the list
      # that can be out of date.
      private def open_attachment(index : Int32) : Nil
        return unless attachment = @attachments[index]?
        open_attachment!(attachment)
      end

      # The `shortcut-origin:<machine>` script step (D2): every shortcut in
      # the file, as a drain from `machine` leaves one (ADR-0055 section 3).
      def script_shortcut_origin!(machine : String) : Nil
        @db.db.exec("UPDATE shortcuts SET origin = ?", machine)
      end

      # The half that knows what opening *is*, addressed by value.
      #
      # Every failure here is an ordinary state rather than an error:
      # #93 says so and this method already behaved that way before it
      # had a second caller -- an absent attachment says so in the
      # footer, and so does an opener that will not start
      # (`#launch_with_default_handler`).
      private def open_attachment!(attachment : Burl::Attachment) : Nil
        if attachment.absent?
          @link_status = Footer.attachment_absent(attachment.filename)
          @link_status_frame = @frame
          return
        end
        # A shortcut a drain brought in records a path another machine
        # chose, so it is never launched, even when a file is there (D2,
        # ADR-0055 section 3: "does not open it").
        if origin = attachment.origin
          @link_status = Footer.attachment_from_elsewhere(attachment.filename,
            Burl::Identity::Link.display_name(origin), attachment.external_path.to_s)
          @link_status_frame = @frame
          return
        end

        path = if attachment.embedded?
                 begin
                   extract_attachment(attachment)
                 rescue Burl::Attachments::Refused
                   @link_status = Footer.attachment_name_not_allowed(attachment.filename)
                   @link_status_frame = @frame
                   return
                 end
               else
                 attachment.external_path
               end
        # A shortcut or a linked file points at this machine's disk, and
        # nothing stats it on list (ADR-0037's no-stat rule). So the click
        # looks, and a path that is not there launches nothing and says
        # so (#420, plan 285, lane-285b). Before, the OS opener was handed
        # the missing path and the footer said nothing.
        if path && !attachment.embedded? && !File.exists?(path)
          @link_status = Footer.attachment_not_there(attachment.filename, path)
          @link_status_frame = @frame
          return
        end
        launch_with_default_handler(path) if path
      end

      # An embedded attachment's bytes, written somewhere the OS handler
      # can open them, and the path they went to.
      #
      # A temp *directory* per open, with the attachment's real filename
      # inside it, rather than `File.tempfile`'s
      # `burl-attachment-2f9a1c.tmp`. Two reasons, both about the handler
      # rather than about burl: the extension is how `xdg-open` picks an
      # application at all (a `.tmp` opens in nothing, or in a text
      # editor), and the filename is what the application then shows in
      # its title bar -- "outline.md" rather than a hex string is the
      # difference between opening your file and opening some file.
      #
      # `0o700` on the directory because /tmp is world-readable and an
      # attachment is the user's private document; `PrivateTemp.dir` makes a
      # new folder with a random name, with a plain mkdir.
      #
      # Nothing ever cleans these up, and that is deliberate rather than
      # forgotten: the handler burl just launched is still holding the
      # file (often for as long as the user keeps it open), so deleting
      # on any schedule burl could enforce -- next open, app exit --
      # would be deleting a file out from under an editor the user is
      # typing into. They land under `Dir.tempdir`, which is what the
      # platform's own /tmp cleaning is for. Writes back into the
      # `.burl` are a separate feature nobody has asked for; this is
      # "open a copy", and the (link) tier is what burl offers for
      # "open the real thing".
      #
      # The name is checked first, by the same rule every add and rename
      # uses: it must be one file name inside the temp directory. Opening
      # a notebook does not check its attachment names, so this method
      # does, and a name that fails raises `Attachments::Refused` before
      # any directory is made or any byte is written.
      private def extract_attachment(attachment : Attachment) : String
        Burl::Attachments.check_filename!(attachment.filename)
        dir = Burl::PrivateTemp.dir(Dir.tempdir, "burl-attachment")
        path = File.join(dir, attachment.filename)
        File.write(path, @attachment_store.open_bytes(attachment))
        path
      end

      # Hands the path to the desktop's opener -- through
      # `Burl::UI::Platform` since ticket #94, which is the whole of what
      # changed here.
      #
      # Everything this method used to say -- `Process.new` rather than
      # `Process.run` so the frame loop is not held for the lifetime of
      # whatever the user opened, stdin/stdout closed, stderr inherited,
      # a rescue for the opener simply not being installed -- is still
      # true and now lives in `platform.cr`, stated once for both call
      # sites. The second call site is ticket #156's: an `http` URL in a
      # note body. The reason it went through here rather than growing
      # its own `Process.new` is the reason #94 exists.
      #
      # `.open_path`, not `.open_url`: the allowlist that method enforces
      # is about strings that came out of a *note body*, and this is a
      # file burl itself just wrote to a temp directory or one the user
      # picked in burl's own browser. Passing an attachment through a
      # URL-scheme check would refuse every one of them.
      private def launch_with_default_handler(path : String) : Nil
        return if Platform.open_path(path)
        @link_status = Footer.attachment_not_opened(File.basename(path))
        @link_status_frame = @frame
      end

      # Detaches an attachment and refreshes the list.
      #
      # `Burl::Attachments#remove` routes by kind for all three storage
      # shapes, including letting schema.sql's `note_files_gc_delete`
      # trigger decide whether a deduped tier-2 blob goes with it -- so
      # there is nothing for this side to decide, which is exactly the
      # layering `Attachments`' own comment asks callers to respect.
      #
      # The refresh is not redundant with `#update`'s per-frame call:
      # `#run_script` replays steps before the first frame, so a scripted
      # `remove-attachment:0, remove-attachment:0` would otherwise
      # index the *stale* array on its second step and remove a row that
      # is already gone. Making the state right at the point of change is
      # also what lets the arm below be cleared against a list that has
      # already shrunk.
      # Rescued since #347. `Attachments#remove` deletes rows -- and for a
      # chunked attachment, rows that `note_files_gc_delete` then follows
      # -- so it is refusable like every other write, and this was the
      # third UI call site that had no rescue at all. `ui.cr` has none
      # around its loop by design, so the refusal reached the top and the
      # window died with a crash report (#313's shape, on a path #313 did
      # not cover).
      #
      # **Nothing after the write runs when it is refused, and that is
      # the point of putting only the call inside the `begin`.**
      # `@tail_autosaver.edited` would claim an edit that did not happen,
      # `#disarm_attachment!` would throw away a confirmation the person
      # gave for a deletion that did not occur, and `#refresh_attachments`
      # would re-read a list that has not changed. The row is still there,
      # the arm is still set, and pressing again retries.
      private def remove_attachment(index : Int32) : Nil
        return unless attachment = @attachments[index]?
        begin
          @attachment_store.remove(attachment)
        rescue ex : SQLite3::Exception
          refuse_write!("remove attachment", cause: ex)
          return
        end
        retract_refusal!("remove attachment")
        # Removing rows is a change to the `.burl` like any other, so the
        # tail autosaver hears about it -- otherwise a session whose only
        # edit was deleting an attachment would never rebuild the lean
        # tail (ADR-0011) and the footer would keep claiming `saved`.
        @tail_autosaver.edited
        disarm_attachment!
        refresh_attachments
      end

      # Attaches the file at `path` to the selected note.
      #
      # `#add_file`, with the threshold straight off `Settings`: that
      # method is the settings-driven entry point (it stats the file and
      # links instead of embedding above the threshold, without ever
      # reading it), and passing the number down rather than letting the
      # backend read `Settings` is the layering `Burl::Attachments`'
      # own header insists on.
      #
      # Raises rather than swallowing: every caller is inside
      # `#activate_browser_selection`'s broad rescue, which puts the
      # message back in the file browser panel the user is still looking
      # at. A duplicate filename is the failure this actually catches in
      # practice, and it arrives from SQLite as a primary-key violation
      # because `Attachments#add` deliberately leaves that check to the
      # schema.
      #
      # **This flow can only ever produce tier 1 or a shortcut**, and
      # that falls out of two numbers that are deliberately equal rather
      # than from anything decided here: `Settings`' threshold is capped
      # at 64 (its own comment says why -- above that it would authorise
      # embedding something `sqlar`'s `CHECK (sz <= 67108864)` refuses),
      # and 64 MiB is exactly where `Attachments#add` switches from tier
      # 1 to tier 2. So a file at or under the threshold is always small
      # enough for tier 1, and a file over it never gets read at all. The
      # open and remove paths still handle tier 2 in full, and are right
      # to: `Attachments#add` reaches it directly, and a `.burl` written
      # by anything other than this one flow can contain such rows. What
      # would make tier 2 reachable from the UI is a "always embed"
      # option -- the mockup's unshipped "Default: embed in file"
      # dropdown -- not a change here.
      def attach_file!(path : String) : Burl::Attachment?
        return nil if attach_refused?(path)
        return nil unless id = @body_note_id
        attached = @attachment_store.add_file(id, path,
          link_threshold_mb: @settings.attachment_link_threshold_mb)
        @tail_autosaver.edited
        refresh_attachments
        # Plan 285's backlog, 660: a stored file says so, as a drop does
        # (`#drop_file!` says it again, the same line). Without it a
        # refusal shown just before stayed up for 150 frames over a file
        # that was stored.
        @notes.find(id).try { |note| drop_status!(Footer.attached_file(File.basename(path), note.title)) }
        attached
      end

      # The script step `attach-large:` (render scenarios only): `path`
      # stored as a large (tier-2) file on the open note whatever its size,
      # as `#attach_file!` would store a file over 64 MiB.
      def attach_large!(path : String) : Nil
        return unless id = @body_note_id
        @attachment_store.add_chunked(id, File.basename(path), File.read(path).to_slice)
        @tail_autosaver.edited
        refresh_attachments
      end

      # Refuses an attach or a drop on a note the editor refuses -- archived,
      # or in a file another program holds -- with the footer saying so,
      # and says whether it did (plan 285, burl-ff's R1: an archived note
      # took attachments through both, and a drop then wrote its tag into
      # the body).
      #
      # **`#editor_refused?`, and nothing new**: "read-only" stays one
      # question, asked by the tree, a follow and now these two. It asks
      # about the tree's selection while the write goes to
      # `@body_note_id`; the body follows the selection
      # (`#sync_body_to_selection!`), which is what makes them the same
      # note, as they already are for the editor's own refusal.
      #
      # It also refuses the open notebook itself, which
      # `Attachments#add_file` would raise on.
      private def attach_refused?(path : String) : Bool
        if Burl::Database.held_by_this_process?(path)
          say_refusal!(Footer.attach_open_notebook(File.basename(path)))
          return true
        end
        return say_held_record!("File not attached") if held_record_refused?
        return true if say_recipe_blocks!("add a file")
        return false unless editor_refused?
        title = @tree.selected_row.try(&.item.title) || ""
        say_refusal!(Footer.attach_refused(File.basename(path), title))
        true
      end

      # --- ticket #269: a file dropped onto the window --------------------

      # One dropped file: attach it, then put the tag that renders it at
      # the caret.
      #
      # **One method for the whole gesture, and the gesture's only
      # entry point.** Both halves or neither: an attachment with no tag
      # makes the drop invisible in the body (the failure #87's
      # resolution order was built to answer), and a tag with no
      # attachment makes a note that renders as "image not attached".
      # `#attach_file!` above is deliberately *not* reused for the
      # attach half, because it raises and its browser caller catches --
      # a drop has no panel to put an error into, so the same failure
      # (a duplicate filename, the one `Attachments#add` leaves to the
      # schema) is caught here and answered in the footer instead of
      # ending the process.
      #
      # **A drop in nav mode becomes an edit.** The first build only
      # tagged when the caret was already in the body, and that made the
      # gesture a coin toss: the same drop attached or attached-and-
      # tagged depending on where the user happened to be pointing.
      # So a drop with a note selected but no caret enters `EditBody`
      # (through `sync_body_to_selection!`, the same entrance the
      # `"edit-body"` action uses) and lands the caret at the **end of
      # the note** before inserting -- a drop is an append-shaped
      # gesture, and the bottom is the one place that means the same
      # thing in every note. An edit already in progress keeps its
      # caret, and a drop with no note selected is still ignored: no
      # answer to "attach to *what*", and inventing one would be a
      # data-loss-shaped surprise.
      #
      # The filename the tag carries is the basename `#add_file` chose,
      # gated through `InlineDrops.usable_name?` first: a name that
      # cannot become well-formed markdown still attaches (the CONTEXT
      # column lists it), but the tag is skipped and the footer says
      # why. Refusing the attachment instead would punish the note for
      # the filesystem's filename.
      # A drop's own line, unless the drop just kept guidance text and that
      # line says where (GUIDEHIDESTRAND residual J1): the keep's line is the
      # one with something to lose, so this one gives way for that frame.
      private def drop_status!(text : String) : Nil
        return if guidance_kept_this_frame?
        @link_status = text
        @link_status_frame = @frame
      end

      def drop_file!(path : String) : Nil
        # Before anything is written: a drop is two writes, the attachment
        # and the tag in the body, and both must be refused together.
        return if attach_refused?(path)
        return unless id = @body_note_id
        return unless note = @notes.find(id)
        # A drop lands in the body editor, so the guidance box is left
        # first, and a refused leave keeps it and drops nothing (plan 285,
        # GUIDEHIDESTRAND). It used to switch modes over the box's text.
        return unless guidance_editor_left?(arrival: true)

        filename = File.basename(path)
        unless InlineDrops.usable_name?(filename)
          drop_status!("could not embed \"#{filename}\" in the note")
          return
        end

        # Plan 418 slice 1b, burl-ff's F3: a drop is answered in every
        # mode, so one onto an open SVG offer used to take the keyboard
        # away from it mid-offer, and the "+ copy" row never came back.
        # It now closes the offer as a decline -- exactly Esc, so that row
        # is the way back -- and then the drop goes on as any drop does.
        # Not ignored: a drop the app swallowed in one mode would lose the
        # file without a word.
        svg_offer_skip! if @mode == Mode::SvgOffer

        attached = nil
        begin
          attached = attach_file!(path)
        rescue ex
          # A duplicate filename is the failure this actually catches in
          # practice (`sqlar`'s primary key, the same raise
          # `activate_browser_selection` catches for the browser). The
          # attachment is already there in that case, so the honest
          # answer is to tag the one the note already holds rather than
          # to say nothing: the drop "succeeds" with the existing bytes,
          # which is what re-dropping a file wants.
          last = ex.message.try(&.split('\n').last) || ""
          drop_status!("could not attach \"#{filename}\": #{last}")
          return
        end

        # Nav mode hands the caret over; an edit in progress keeps its
        # caret and its scroll.
        unless @mode == Mode::EditBody
          sync_body_to_selection!
          @mode = Mode::EditBody
          @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(
            @body_editor.line_count - 1,
            @body_editor.line(@body_editor.line_count - 1).size))
        end
        @body_scroll.follow!
        @body_editor.insert_text(InlineDrops.image_tag(filename))
        flush_body_or_defer!

        drop_status!(Footer.attached_file(filename, note.title))
        # Plan 418 slice 1b: last, so the offer opens over the edit the
        # drop just made, and its footer line follows this one.
        attached.try { |svg| offer_svg_pictures!(svg, path) }
      end

      # The whole drop queue for this frame: every file the OS handed
      # over, first one winning.
      #
      # **Read the list, drain it, then act on the copy.** raylib's
      # `FilePathList` is a pointer into GLFW's own buffers; keeping it
      # past this method, or acting on paths while the list is still
      # alive, would be reading memory with a lifetime nobody here
      # controls. Crystal strings copied out of it are the only thing
      # that survives, and `#unload_dropped_files!` gives the list back
      # before anything else runs.
      #
      # First-file-only is #269's stated scope, recorded rather than
      # chosen quietly: a multi-file drop attaches the first and drops
      # the rest on the floor this commit, and the message says which
      # file landed so "where did the others go" has an answer that is
      # not a mystery. Generalising later is a loop around
      # `#drop_file!`, not a redesign.
      #
      # Returns whether anything was dropped, so the caller knows the
      # frame held a gesture even when it was refused (no note
      # selected) -- a future affordance that wants to acknowledge a
      # refused drop reads that, not the footer.
      def handle_dropped_files! : Bool
        return false unless Raylib.file_dropped?

        files = Raylib.load_dropped_files
        paths = Array(String).new(files.count.to_i32) do |i|
          String.new(files.paths[i])
        end
        Raylib.unload_dropped_files(files)

        drop_file!(paths.first) if paths.first?
        !paths.empty?
      end
    end
  end
end
