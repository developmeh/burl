require "./app"
require "./thin_lines"
require "./app_shader_offer"
require "./app_icon_picker"
require "./app_icon_paint"
require "./app_note_ids"

module Burl
  module UI
    # Drawing, split from `app.cr`'s state/input into its own file --
    # reopens `App` rather than taking it as a parameter, since every
    # value here (`@tree`, `@mode`, `@tree_pane_width`, ...) is instance
    # state `#update` (in `app.cr`) just finished computing for this
    # exact frame.
    #
    # What is left here after the per-concern splits is the frame's
    # *composition*: `#draw`'s top-level dispatch (the tree pane, then
    # each overlay, then the body pane, the footer, and the file browser
    # last), the tree rows themselves and their `DrawnRow` ground truth,
    # the occlusion bookkeeping every overlay shares, and the `PopupMenu`
    # drawing all three menu consumers share. The per-concern drawing lives
    # with its concern: `app_body.cr` (the body pane),
    # `app_structured_view.cr` (the read-only views' layout engine, fed
    # by `app_markdown.cr` and `app_todotxt.cr`),
    # `app_settings.cr` (the settings panel), `app_footer.cr` (the
    # footer bar), `app_rich_text.cr` (the rich-text toolbar).
    class App
      # A 1px outline, built out of four filled rectangles rather than
      # out of `Raylib.draw_rectangle_lines` (#326).
      #
      # **Not a style preference: `draw_rectangle_lines` does not
      # rasterise the same way twice.** raylib 6.0 draws it as four
      # `RL_LINES` segments whose vertices sit on pixel *centres*
      # (`rshapes.c`'s `xOffset = 0.5f/mat.m0`), which is precisely the
      # case OpenGL's diamond-exit rule leaves ambiguous at the ends â
      # a segment lights its first pixel and drops its last, so which
      # corner of a box survives depends on which way each edge runs in
      # *device* space. raylib's own commented-out previous
      # implementation, four `DrawRectangle` calls, is the geometry
      # reproduced here, and its replacement is annotated "it has
      # issues".
      #
      # HANDOFF.md has recorded half of this for a long time: the same
      # primitive rasterised ~122 pixels differently between hardware
      # GL and llvmpipe, and `app_code.cr`, `app_context_pane.cr` and
      # `app_todo_context.cr` each say in their own words that a ring is
      # `draw_rectangle_lines` and therefore not available to a golden.
      # The half that was missing is that **the framebuffer is the other
      # axis**. Mesa gives a window's framebuffer and an off-screen FBO
      # opposite y orientations, so every edge runs the other way in one
      # of them, and #324's compositor â which draws the frame into an
      # FBO â moved the corner pixel of eleven of the 245 render
      # scenarios' boxes. Nothing about the frame had changed; the
      # rasteriser had been asked the ambiguous question from the other
      # side.
      #
      # Four filled rectangles have no ambiguous question in them. The
      # extent is identical to what the line path covers, so this is a
      # corner pixel per box and nothing else, and it is the same corner
      # pixel on every renderer and into every target.
      private def draw_thin_outline(x : Int32, y : Int32, w : Int32, h : Int32,
                                    color : Raylib::Color) : Nil
        # The rectangles come from `ThinLines` so `#record_thin_outline`
        # records exactly these (#250); the fills are the same four, in
        # the same order, as before that move.
        ThinLines.each_outline_rect(x, y, w, h) do |rx, ry, rw, rh|
          Raylib.draw_rectangle(rx, ry, rw, rh, color)
        end
      end

      # A panel's thin scroll bar: the track, the thumb, an outline. The
      # geometry is `RaylibWidgets::Scrollbar`'s (`#thumb`), which never
      # draws anything; the drawing is burl's because the colours are
      # `Chrome`'s. One copy for Settings, the context pane and Serve,
      # which each drew these three calls by hand.
      private def draw_panel_scrollbar(x : Int32, y : Int32, w : Int32, h : Int32,
                                       thumb : Tuple(Int32, Int32)) : Nil
        thumb_y, thumb_h = thumb
        Raylib.draw_rectangle(x, y, w, h, Chrome.control)
        Raylib.draw_rectangle(x, y + thumb_y, w, thumb_h, Chrome.thumb)
        draw_thin_outline(x, y, w, h, Chrome.border)
      end

      # The shadow under a lifted tree row (Open 365), approximating the
      # frame Paul approved on note 271 -- an SVG `feDropShadow` of dy 3,
      # blur 3, 35% black -- in the only primitive `gl-primitive-check.sh`
      # allows for it: axis-aligned rectangles on integer bounds. The
      # alphas are that Gaussian's edge sampled a pixel at a time, so
      # this is a close likeness of the frame, not a pixel match.
      #
      # The card is drawn over this afterwards and hides everything
      # inside its own rectangle, so only the band below it and the two
      # thin sides show. The sides stop at three pixels so the right one
      # cannot reach the tree/body divider.
      # The tree row `#draw_tree_column` drew raised this frame (Open
      # 365's lift), by row index, or nil -- drawn rather than meant, on
      # `@drag_target_line`'s argument: `#tree_lifted_id` could name a
      # row the draw loop never reached. Declared here because only this
      # file writes it.
      @drawn_lifted_row : Int32? = nil
      # True only while `#draw_drag_copy` redraws a row, so the copy
      # records no regions of its own.
      @drawing_drag_copy : Bool = false
      # Where `#draw_drag_copy` put the carried card this frame -- its
      # top-left, drawn -- beside the pointer it was drawn for, as
      # `{x, y, pointer_x, pointer_y}`, or nil when no copy was drawn.
      # The pointer minus the card is the grab point, which Paul's ruling
      # on note 271 says the copy keeps.
      @drawn_drag_copy : {Int32, Int32, Int32, Int32}? = nil
      # `#layout_regions` as it was when this frame was drawn, for
      # `#frame_regions` -- recorded rather than recomputed, on
      # `@footer_save_text`'s contract. The manifest is written after
      # `#shutdown!`, and since #579 a quit can write (a rename, guidance)
      # before it is: a guidance write un-accepts the note, the accept
      # strip takes 28 px, and a live `content_h` then described panes 28
      # px shorter than the frame that was photographed.
      @drawn_layout_regions : Array(Regions::Region)? = nil

      LIFT_SHADOW_BELOW = [74, 66, 56, 45, 33, 23, 14, 8, 4]
      LIFT_SHADOW_SIDES = [38, 27, 18]

      private def draw_lift_shadow(x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        LIFT_SHADOW_BELOW.each_with_index do |alpha, d|
          Raylib.draw_rectangle(x, y + h + d, w, 1, lift_shadow_color(alpha))
        end
        LIFT_SHADOW_SIDES.each_with_index do |alpha, d|
          Raylib.draw_rectangle(x - 1 - d, y + 3, 1, h, lift_shadow_color(alpha))
          Raylib.draw_rectangle(x + w + d, y + 3, 1, h, lift_shadow_color(alpha))
        end
      end

      private def lift_shadow_color(alpha : Int32) : Raylib::Color
        Raylib::Color.new(r: 0_u8, g: 0_u8, b: 0_u8, a: alpha.to_u8)
      end

      # The three 1px rules the UI draws that are not a box, in the
      # coordinates `Raylib.draw_line` took for them and landing on the
      # pixels it landed on (#329).
      #
      # `draw_line` is `RL_LINES`, one primitive over from the
      # `draw_rectangle_lines` the outline above replaced, and it has
      # the same defect for the same reason: the diamond-exit rule
      # resolves an edge by which way it runs in *device* space, and
      # Mesa gives a window framebuffer and an off-screen FBO opposite y
      # orientations. #324 hit the axis-aligned half of this by hand --
      # `app_footer.cr`'s and `app_context_pane.cr`'s horizontal rules
      # moved a row between the two paths and became `draw_rectangle`
      # calls for exactly this reason. These are the remaining nine
      # sites, behind three names so that the answer stops depending on
      # where the call is written.
      #
      # There is a second prize, and #324's message is the evidence for
      # it: those two rules "were landing at y-1 on iris and at y under
      # the harness's software GL, so the committed goldens and the
      # running app had quietly disagreed by a pixel". A filled
      # rectangle has no ambiguous question in it, so it also cannot
      # disagree between *drivers* -- which is a property no golden can
      # check, because a golden only ever sees one of them.
      #
      # Each of these reproduces, exactly, the pixels software GL
      # produced for the `draw_line` it replaces; the coordinates are
      # measured off the committed goldens rather than reasoned about,
      # and `#draw_vrule`'s offset is the whole reason they are measured.

      # A horizontal rule: `draw_line(x, y, x + w, y)`.
      #
      # Lands on row `y`, and the line did too -- so this substitution
      # moves nothing here. (It moved on iris; see above.) `w` is a
      # width rather than an end coordinate because GL drops a line's
      # final endpoint, so `draw_line(x, y, x2, y)` paints `x...x2` and
      # the width form is the one that says so.
      private def draw_hrule(x : Int32, y : Int32, w : Int32,
                             color : Raylib::Color) : Nil
        return unless r = ThinLines.hrule_rect(x, y, w)
        Raylib.draw_rectangle(r[0], r[1], r[2], r[3], color)
      end

      # A vertical rule at the boundary `x`, running `h` rows from `y`:
      # `draw_line(x, y, x, y + h)`.
      #
      # **It fills the column to the *left* of `x`, and that is not a
      # choice made here.** `draw_line(380, 0, 380, content_h)`
      # rasterises at x=379 under this harness's software GL: measured
      # in `app_regions.cr`, which declares the divider region two
      # pixels wide to span both possibilities, and readable straight
      # off `empty-state.png`, where `@tree_pane_width` is 380 and the
      # `LIGHTGRAY` column is 379. Every caller therefore keeps the
      # coordinate it already passed and no pixel moves; the one thing
      # that changes is that the side is now written down instead of
      # being a driver's opinion.
      private def draw_vrule(x : Int32, y : Int32, h : Int32,
                             color : Raylib::Color) : Nil
        return unless r = ThinLines.vrule_rect(x, y, h)
        Raylib.draw_rectangle(r[0], r[1], r[2], r[3], color)
      end

      # A 1px diagonal from the bottom-left of the `w`x`h` box up to its
      # top-right: `draw_line(x, y + h, x + w, y)`.
      #
      # The one site that no rectangle draws, and the reason it gets a
      # loop rather than a `draw_triangle`: a filled triangle is decided
      # by a fill rule that is *also* stated in device space, so a thin
      # diagonal sliver trades one orientation-sensitive primitive for
      # another and gains a ragged two-pixel band on the way. One
      # `draw_rectangle` per column has neither problem -- an
      # axis-aligned rect on integer bounds contains no pixel centre on
      # an edge, so its coverage is the same set under either y.
      #
      # The staircase is GL's own, written out. For column `i` the line
      # is at height `h * (2w - 2i - 1) / 2w` above `y + h` at that
      # column's centre, and the fragment is the row that height falls
      # in -- floor, except that an exact hit on a row boundary takes
      # the *upper* row. That last clause is one measured pixel, not a
      # theory: on the 29x20 theme swatch the middle column lands
      # exactly on the boundary between rows 9 and 10, and the goldens
      # have row 9. Copying the answer once, into arithmetic, is not the
      # same as depending on it -- it is picking the tie-break that
      # leaves the affordance unchanged rather than the one that churns
      # five swatches for nothing.
      private def draw_thin_diagonal(x : Int32, y : Int32, w : Int32, h : Int32,
                                     color : Raylib::Color) : Nil
        return if w <= 0 || h <= 0
        den = 2 * w
        w.times do |i|
          num = h * (den - 2 * i - 1)
          dy = num // den
          dy -= 1 if num % den == 0
          Raylib.draw_rectangle(x + i, y + dy, 1, 1, color)
        end
      end

      # The rectangle an icon is drawn into (ADR-0023 Â§4, tickets #120,
      # #132 and #134).
      #
      # The marker used to be *spelled*, not drawn: one `DrawTextEx` took
      # indent + marker + title and no part of that string had a
      # rectangle of its own. This is that rectangle, and it is the whole
      # contract the icon work rests on -- an icon that is a shader
      # rather than two characters of text needs somewhere to paint, and
      # a rule needs somewhere to point at.
      #
      # **It is the gutter's icon cell, not the marker's extent.** #120
      # ran it from the marker's first glyph to the title's first, which
      # made `x + w` the title's x -- and made its *width* the marker's
      # width, so `"v "` on a parent and `"  "` on a leaf gave the same
      # icon two different rectangles, two different `resolution`
      # uniforms and two visibly different sizes (#134). It also meant an
      # icon painted *over* the chevron, so a collapsed parent wearing a
      # built-in read as a leaf (#132). Since the gutter (see
      # `#icon_pen_x`) the chevron has a cell of its own beside this one,
      # this one is a constant square, and neither fact depends on
      # whether the note happens to have children.
      #
      # `Int32`, rounded, matching `DrawnRow`'s `text_*`/`band_*`
      # convention and the manifest's. The float the title is actually
      # drawn at lives in `#draw_tree_column` and stays there; a hit
      # region does not need a sub-pixel edge.
      record Slot,
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32

      # One drawn tree row's ground truth, recorded at the moment it's
      # actually drawn -- what `app_manifest.cr` reports as the render
      # harness's manifest (ADR-0013), not reconstructed afterwards from
      # tree state, so the manifest cannot disagree with the pixels
      # about *where* things are.
      record DrawnRow,
        index : Int32,
        depth : Int32,
        marker : String,
        title : String,
        text : String,
        selected : Bool,
        rendered_as : String,
        text_x : Int32,
        text_y : Int32,
        text_w : Int32,
        text_h : Int32,
        band_x : Int32,
        band_y : Int32,
        band_w : Int32,
        band_h : Int32,
        # Nilable, with no default, because two of the three ways a
        # `DrawnRow` gets built have no slot at all and must say so
        # rather than carry a meaningless rectangle: a find-panel result
        # (`app_find.cr`) has no marker, and a row being renamed has its
        # whole band replaced by the text box. A zero rect would be a
        # claim about the origin; `nil` is the truth, and `rules.cr`
        # fails a `slot_bbox` expectation on it by name.
        slot : Slot?,
        # What went into that rectangle (ADR-0023 Â§3, ticket #122):
        # `"marker"` for the chevron the tree has always spelled,
        # `"glyph"` for a built-in, `"shader"` for a quad, `"none"` for
        # a row that has no slot.
        #
        # The pair with `icon` below is the whole test story for
        # painting, and neither half implies the other: `icon` is what
        # the note *wears*, and this is what the frame *did with it*.
        # They disagree in exactly the cases worth asserting -- an
        # untrusted file, a shader this file has lost, a `marker:` id
        # this build does not ship, GLSL that would not compile -- all of
        # which wear an icon and paint the chevron. A rule can hold that
        # boundary without a golden having to photograph a GPU.
        slot_paint : String,
        # The note's `notes.icon`, exactly as stored (ADR-0023 Â§4,
        # ticket #123). Nil for the default, which is every note in
        # every render fixture and every note in existence before this
        # ticket shipped a writer.
        #
        # Recorded on the `DrawnRow` rather than read back off
        # `@tree.items` in `#write_manifest`, on that record's whole
        # contract: the manifest reports the frame that was *drawn*, and
        # `ui.cr` calls `#write_manifest` after `Raylib.close_window`
        # against state a later edit could already have moved.
        #
        # It is deliberately *not* `marker`: `marker` is the chevron
        # this row *spells* -- which is what decides where the title
        # starts, icon or no icon -- and this is what the note wears.
        # Since #122 the slot only actually paints that chevron when
        # `slot_paint` above says `"marker"`, so all three fields are
        # needed and none is derivable from the others: a rule can say
        # "this note carries the diamond" and "the frame drew a quad for
        # it" separately, without a golden having to assert anything
        # about what a GPU made of it.
        icon : String?,
        # How many notes a section row stands for, drawn after its title
        # (#538). `nil` for any row that is not the Archive section --
        # which is most of them, and a per-fixture fact rather than a
        # corpus-wide one: a scenario that seeds a section has exactly
        # one such row, and the scenarios that seed none have zero.
        # Stated without a count on purpose, because the number of
        # seeded scenarios grows.
        #
        # The nilability is the no-standing case rather than a
        # convenience: `rules.cr` fails a `count` expectation on `nil` by
        # name, so a rule asserting a count on an ordinary row says so
        # instead of quietly comparing against a zero.
        #
        # Nilable with no default on `slot`'s reasoning directly above:
        # the other two ways a `DrawnRow` is built -- a find result and a
        # dictionary row -- have no section behind them, and a field they
        # must each answer is a field the next row-builder has to think
        # about.
        #
        # **Direct children, not descendants** (#538, decided rather than
        # assumed). It is the number the collapsed row expands into, so
        # the row and its count cannot disagree; "how much is hidden
        # underneath" is a different number and needs a different name if
        # anybody ever wants it.
        section_count : Int32?,
        # The note id this row drew at the pane's right edge (#354), or
        # nil when ids are off, and always nil for a find result, a
        # dictionary row or a row being renamed.
        note_id : NoteIdLabel? = nil

      # How many notes the section on this row stands for, or `nil` if
      # the row is not the Archive section.
      #
      # **Direct children**, which is the number the collapsed row
      # expands into, so the row and its count cannot disagree. "How much
      # is hidden underneath" is a different number and deserves a
      # different name if anybody ever wants it.
      #
      # `Burl::Archive.section?` rather than a local predicate: the
      # section is named by its `stable_id`, and the app, the MCP's
      # archive transition and a drain all have to agree which row that
      # is. Matching on the title would make any note somebody called
      # "Archive" the section, and would stop being true the moment the
      # row is renamed -- which is a person's business and changes
      # nothing.
      private def section_count_for(note : Burl::Note) : Int32?
        return nil unless Burl::Archive.section?(note)
        @tree.child_count(note.id)
      end

      # Draws the tree pane, the divider, and -- whenever a note is
      # selected, in either mode -- the body pane, with a caret only when
      # `EditBody` says the body has it. Everything between
      # `Raylib.begin_drawing` and
      # `Raylib.end_drawing`, which `ui.cr` itself brackets this call
      # with. Populates `@drawn_rows`/`@body_lines` for `#write_manifest`
      # to report afterwards.
      def draw : Nil
        # Drawn regions are per-frame and cleared here rather than beside
        # each `record_region` call (ticket #140).
        #
        # Deliberately *not* on the `@drawn_rows` pattern, which clears
        # inside `#draw_tree_column` and again inside `#draw_find_panel`
        # because those two are alternatives filling the same column.
        # Regions are contributed by every pass in the frame -- the tree,
        # the body, the footer -- so a clear inside any one of them would
        # discard the others' work depending on draw order, which is the
        # kind of bug that shows as "the footer is only decoratable in
        # Find mode".
        clear_drawn_regions
        # The note bar's and the guidance box's tracks are this frame's
        # too (plan 285): a frame that does not draw the body pane must not
        # leave last frame's track for the next press to land on.
        forget_body_scrollbar!
        @guidance_bar.forget!
        # Same per-frame contract, same reason, one line over (#342):
        # any of the four popup consumers can contribute to it, so it is
        # cleared where the frame starts rather than where one of them
        # draws.
        @menu_overflow.clear

        # The outline column has exactly three possible contents, and
        # this is where that is decided: the tree; while `Mode::Find` is
        # up, the query field, the scope chips and the results
        # (`app_find.cr`, mockup rev 2 frame 4); and while
        # `Mode::Dictionary` is up, the word list. `Mode::Tasks` used to
        # be a fourth and is not since #495: the task list is a virtual
        # note in the *body* pane (`app_tasks.cr`, ADR-0041), and the
        # tree stays where it is beside it.
        # Both of the latter are a *replacement*, not an
        # overlay, which is why they are branches here rather than another
        # `draw_*_if_mode` line below beside the three panels that float
        # over the tree: the rows underneath are not drawn at all, so
        # there is nothing for the manifest to call `occluded`.
        #
        # Everything after it is unconditional and unchanged -- the
        # divider, the overlays, the body pane, the footer -- because
        # find takes the column, not the window. That is also why the
        # tree's own drawing moved into a method of its own rather than
        # this becoming an early `return` with a copy of the tail after
        # it: two copies of the composition is exactly the kind of drift
        # that leaves one mode missing the footer.
        draw_host_surface(HostSurface::Id::TreePane)

        # Stops at the footer's top edge, not the window's: the footer is
        # one bar across the whole width (mockup rev 2), so a divider
        # running through it would cut it in three.
        draw_host_surface(HostSurface::Id::Divider)

        # Clipped to its own pane, which it never was before there was
        # anything to its right: the wrap column count is an *average*
        # glyph width (see `#update`), so a line of unusually wide
        # characters can measure a little past `@body_pane_width`. That
        # overshoot used to run off the right edge of the window, where
        # nothing could see it; with the CONTEXT column there it would
        # paint over a backlink instead. One scissor rectangle is the
        # cheap, exact fix -- and it is what makes the "body" region in
        # `app_manifest.cr` a true statement about where the body pane's
        # pixels can be rather than an approximate one.
        draw_host_surface(HostSurface::Id::BodyPane)

        # The third column, after the body pane it now bounds and before
        # the footer that bounds them both.
        draw_host_surface(HostSurface::Id::ContextPane)
        # Above all three panes, since a carried row may leave the tree
        # (Open 365); see `#draw_drag_copy`.
        draw_drag_copy
        # Above all three panes as well: a long title's box runs over the
        # body and, in a narrow window, the CONTEXT pane (note 813).
        draw_tooltip_and_frame_view # the tree tooltip, then the frame view (app_frame_view.cr)

        # **These overlays draw after both panes, and the comment that
        # used to sit here explains why they must (#474).** It read:
        #
        #     All three overlays draw here, before the body pane, which
        #     costs nothing in z-order: all live inside the tree pane,
        #     and the body pane starts on the far side of the divider.
        #
        # That was a real argument rather than a copy, and it is false.
        # It was true of the geometry its author had in front of them and
        # was never re-derived when the tree width became draggable: at a
        # narrow tree or a small window `panel.settings` crosses into the
        # body on 4 recorded frames, `panel.theme_editor` on 1, and
        # `panel.conflicts` -- the third of the "all three" -- on 3. Seven
        # more overlays were then added citing it, each saying "same
        # gating" or "the same reason as everything above it". The comment
        # was written for three overlays; ten sit on it today.
        #
        # Paul met it as the Help panel drawing its man page through a
        # note's text (#474). Help is 562px wide and crosses both panes,
        # which is why it surfaced there first -- **the defect is
        # invisible until something is drawn underneath it**, so "nobody
        # reported the others" is an argument about a panel's width and
        # about what happened to be under it, not about correctness.
        #
        # The file already contained the right answer: `draw_file_browser`
        # is an overlay of exactly this kind and has always been drawn
        # after both panes, occluding them properly. This moves the group
        # to where that one already was.
        #
        # Three positions exist in this method, not two, and the
        # distinction is kept: `draw_link_picker` and `draw_spell_menu`
        # stay *inside* the body's scissor because they are anchored to
        # the text and are meant to be clipped to it. Nothing moved here
        # is clipped by anything -- the tree's scissor closes at the rows
        # above, the body's opens below -- so this changes z-order only.
        #
        # It changes drawing and not hit-testing. `App#update` dispatches
        # on `@mode` through a `case`, one `update_*` per mode; it never
        # consults draw order, so click routing is byte-identical either
        # side of this move.
        # Every floating panel, through its kit declaration (#571 slice
        # 3): one call where ten `draw_x if @mode == Mode::X` lines stood.
        # Each was gated on its own mode and the modes are mutually
        # exclusive, so at most one ever drew; the order the list kept
        # ("the order the modes were added") was arbitrary by its own
        # account. Since slice 4 the context and File menus, which were
        # the two lines drawn between them (other modes again), come
        # through the same call. A run that never opens a panel still draws
        # not one pixel of it -- `#open_kit_panel` is nil -- which is what
        # keeps the goldens still.
        #
        # Two facts the old lines carried and the call cannot: the theme
        # editor sits inside the tree pane on purpose, because the note
        # beside it is the live preview (#166); and the icon picker
        # (ADR-0023 Â§4, #123) is unreached in every scenario, since none
        # dispatches `"icon"`.
        # Decorate mode's outline sits UNDER its bind panel (frame DM5).
        draw_decorate_overlay if @mode == Mode::DecorateBind
        draw_open_kit_panel(KitLayer::Floating)

        # #494's section-header menu, **after the column rather than with
        # the other menus above**, and this is the one line of it that a
        # rule could not have found.
        #
        # Every other overlay in this method is drawn before
        # `#draw_context_pane`, and the view menu gets away with it only
        # because it opens under TASKS -- the last section -- where there
        # is nothing left to paint over it. This menu opens under whatever
        # header was right-clicked, so drawn up there it came out with
        # BACKLINKS' own rows showing through its background. The golden
        # is what caught it: the manifest, the mode and every region rule
        # were correct on that frame, because they describe what was
        # *asked for* rather than what survived to the framebuffer.
        #
        # The view-menu button's own popup (#403, #441), moved down here
        # with the section menu by #497 -- it used to be drawn with the
        # tree's context menu, above `#draw_context_pane`.
        #
        # It was safe there by accident and not by design. The menu is
        # anchored under a button in the TASKS lens row, TASKS is the
        # last section in the column, and on a tall window there is
        # nothing below it to repaint the menu. On a short one there is:
        # `#open_view_menu_at` clamps `y` to
        # `content_h - entries * CONTEXT_MENU_ROW_H`, so at 500x300 the
        # menu is pushed *up* onto the TASKS section it belongs to, and
        # TASKS' own rows then painted straight through it.
        # `view-menu-clamped` is that frame.
        #
        # #494 met the same thing one section up and its comment has the
        # general form: every rule on such a frame passes, because the
        # manifest describes what was asked for rather than what survived
        # to the framebuffer.
        #
        # Both through one call since #571 slice 4's kit declarations: the
        # two modes are mutually exclusive and nothing was drawn between
        # their two lines, so the order is unchanged.
        draw_open_kit_panel(KitLayer::AboveContext)

        # The shader-trust offer (ADR-0023 Â§5, ticket #124), in the strip
        # `#content_h` reserved for it directly above the footer.
        #
        # Position in this list barely matters and that is the point: it
        # is not an overlay. Nothing is drawn underneath it, because
        # every pane above stopped at `#content_h` and `#content_h` is
        # short by exactly this strip. It draws nothing at all -- and the
        # strip does not exist -- for any file with no shaders in it, and
        # **also for any file that has them**, because
        # `ShaderFeature::ENABLED` is `false` and `ShaderInventory.by_name`
        # answers empty whatever the database holds. This used to cite
        # the fixtures instead, which is true of them and is not what
        # holds the strip at zero.
        # The search drawer (#496), in the strip `#content_h` reserved
        # between the panes and the shader offer. Not an overlay, for the
        # offer's reason: every pane above stopped at `#content_h`.
        draw_search_drawer
        draw_host_surface(HostSurface::Id::ShaderOffer)
        # #525's accept strip, stacked above both and reserved out of
        # `#content_h` the same way. Drawn after them so the chain reads
        # bottom-up in the same order the geometry stacks.
        draw_host_surface(HostSurface::Id::GuidanceOffer)

        # After both panes and all three overlays, and before the file
        # browser: the footer owns pixels no other surface is allowed
        # into (every region above it now stops at `content_h`), so
        # z-order against them is moot -- but it contains a live
        # `Raygui.button`, and drawing that last is what keeps a menu
        # opened from it from being painted over on the frame it opens.
        draw_footer

        # The file browser last, on top of everything above -- it is the
        # one modal that crosses both panes, and it is the reason the body
        # pane moved into its own method: this used to end with an early
        # `return`, which would have left the browser drawing *underneath*
        # the body text it overlaps. Since ticket #71 the panel is burl's
        # own drawing, so the ordering here is plain z-order and nothing
        # else.
        draw_open_kit_panel(KitLayer::AboveFooter)
        # While picking, the outline and its tag go over everything, footer
        # included: the footer's own rule is a region to point at (plan 186
        # slice 9). After the browser since slice 9b, because a browser
        # frozen from "panels >" is the one thing this layer draws in the
        # mode, and its outline and tag go over it (F-b).
        draw_decorate_overlay if @mode == Mode::Decorate
        # The "panels >" list (DM10), over the outline and the footer it sits on.
        draw_decorate_panels_list
        # The pane layout this frame was drawn with, recorded now for the
        # manifest -- see `@drawn_layout_regions`.
        @drawn_layout_regions = layout_regions
      end

      # The tree pane's own drawing, moved unchanged out of `#draw` when the
      # pane became a kit surface (#571 slice 5): the find and dictionary
      # panels replace the column, and otherwise the tree column draws inside
      # its own scissor. `#draw`'s comment above its call still says why it
      # is a branch rather than an overlay.
      private def draw_tree_pane : Nil
        # `#draw_tree_column` lays the tree tooltip out; a frame that does
        # not draw the column has none.
        forget_tree_tooltip_layout!
        if @mode == Mode::Find
          draw_find_panel
        elsif @mode == Mode::Dictionary
          # #252's word list, the column's third possible occupant and
          # a second arm of this one branch on exactly the terms above.
          # It was the fourth while #180's task list took this column;
          # #495 moved that into the body pane and the count above is
          # three again.
          draw_dictionary_panel
        else
          # Clipped to the outline column, for the same reason the body
          # pane below is clipped to its own -- and it is the same bug,
          # found from the other side of the divider. A row's title is
          # drawn at its full length, with nothing anywhere measuring it
          # against the column it has to fit in, so a note named longer
          # than the pane is wide ran straight over the divider and into
          # the body pane's text. Whoever drew last won, which for a
          # title is the body: the overshoot did not even reliably
          # paint, it interleaved.
          #
          # A scissor rather than a truncation with an ellipsis, because
          # those are different features: this one is about ink staying
          # inside its pane and costs nothing to be sure of, and the
          # ellipsis is a decision about *what the user reads* on a row
          # too narrow for its title -- which also has to answer the
          # rename field, the hit test, and what `#measure_text` means
          # afterwards. The splitter makes the column wider, which is
          # the affordance that already exists for reading the rest.
          #
          # The rectangle is exactly the one `app_manifest.cr` emits as
          # the `"tree"` region, so that region stays a true statement
          # about where this pass's ink can be rather than an
          # approximate one.
          Raylib.begin_scissor_mode(0, 0, @tree_pane_width, content_h)
          draw_tree_column_and_bar
          Raylib.end_scissor_mode
          # With no rows at all, the loop above drew nothing and the body
          # pane below will draw nothing either (there is no selection to
          # show a body for) -- so both panes get their placeholder
          # instead. See `app_empty_state.cr`; `app_manifest.cr` declares
          # the region the right-hand half draws into on the same
          # condition.
          #
          # Gated on the same `@mode != Mode::Find` the manifest's own
          # region declaration uses, not just on `empty_tree?`: a
          # database with zero notes can still have Find open (nothing
          # stops Ctrl+F), and that column is the find panel's, already
          # showing its own "no results yet" state -- drawing the
          # outline's placeholder text underneath/instead would be
          # asserting two different things occupy the same pixels.
          #
          # Outside the scissor above, and it has to be: this is the one
          # thing in this branch that is *not* the outline column's ink.
          # `#draw_empty_state` is two halves -- `#draw_empty_outline` in
          # the tree pane and `#draw_empty_body` in the body pane -- so
          # clipping it to the tree throws the right-hand half away
          # entirely. Caught by the harness rather than by reading: with
          # it inside, `empty-state` failed its own `ink ratio` rule at
          # 0.0 and 393 pixels differed from the golden.
          #
          # `@mode != Mode::Tasks` matches `app_manifest.cr`'s own guard on
          # the `empty_state` region: since #495 the task list draws in
          # the *body* pane, and a zero-note database can have it open
          # (nothing stops Ctrl+T), so the placeholder would sit under a
          # virtual note in a region the manifest does not declare.
          draw_empty_state if empty_tree? && @mode != Mode::Tasks
        end
      end

      # The body pane's own drawing, moved unchanged out of `#draw` when the
      # pane became a kit surface (#571 slice 5): the pane inside its
      # scissor, and the in-body cards and panels inside the same scissor,
      # in the order they always had.
      private def draw_body_surface : Nil
        @body_scroll.laid_out = false
        Raylib.begin_scissor_mode(@body_pane_x, 0, @body_pane_width, content_h)
        draw_body_pane
        # Over everything the pane drew, a recipe's RUN bar included: the
        # "+ stamp" button, the sticker panel and a sticker being dragged
        # (plan 1857, app_stamp_panel.cr).
        draw_stamp_overlay
        # Ctrl+F's bar spans the whole middle column, wider than this
        # scissor (plan 410 slice 2, F1).
        if note_find_open?
          Raylib.end_scissor_mode
          draw_note_find_bar
          Raylib.begin_scissor_mode(@body_pane_x, 0, @body_pane_width, content_h)
        end
        # Inside the same scissor, and after the text it floats over
        # (ticket #41). The scissor rectangle *is* the "body" region
        # `app_manifest.cr` declares, so a dropdown anchored near the
        # pane's edge is clipped rather than becoming ink outside a
        # declared region -- which fails every render scenario at once.
        draw_host_surface(HostSurface::Id::LinkPicker)
        # Plan 369 slice 3's '← Updates', over the note's first line on a
        # note a row of the Updates view opened (U11).
        draw_updates_back
        # The spell menu (#115), inside the same scissor and for the
        # identical reason the link picker is: it is anchored under a
        # pointer that may be near the pane's right edge, and the scissor
        # rectangle is what makes the "body" region a true statement
        # about where these pixels can land.
        draw_open_kit_panel(KitLayer::BodyMenu)
        # #338's line conflicts draw no overlay here: the conflict card is
        # drawn inline with the body text (app_conflict_card.cr, plan 2052
        # S2), so it is inside the "body" region by construction.
        #
        # The changes view's author card (`app_author_card.cr`), inside the
        # scissor for the same reason: it floats under a row, near any edge.
        draw_host_surface(HostSurface::Id::AuthorCard)
        draw_open_kit_panel(KitLayer::BodyPanel)
        Raylib.end_scissor_mode
        # Outside the scissor: both bars are in the gutter beside the pane.
        draw_body_scrollbar
        draw_guidance_scrollbar
      end

      # The outline column's ordinary contents: the tree's virtualised
      # rows, their selection band, and the drag-to-reparent visual.
      # Split out of `#draw` when find-as-you-type gave that column a
      # second thing it can be -- see the branch above.
      private def draw_tree_column : Nil
        rows = @tree.visible_rows
        selected = @tree.selected
        # A modal panel drawn on top of the tree (currently only the file
        # browser -- the settings panel paints itself in `Palette.background` and
        # so hides nothing the render rules can see). Rows underneath it
        # are still *drawn*, they are simply invisible afterwards, and the
        # manifest has to say so or the rules will fail them for having no
        # ink of their own. See `rendered_as` below.
        overlay = modal_overlay_bounds
        # Keep the selected row inside the visible window -- the
        # "virtualised" half of D2, delegated to `Scrollbar#follow`
        # rather than hand-rolled. `update` first so a resize or an edit
        # that changed the row count re-clamps `tree_scroll.offset`
        # before anything reads it this frame.
        #
        # `follow` rather than `ensure_visible` since ticket #75: this
        # runs in the *draw* pass, after `#handle_tree_mouse` has already
        # turned the wheel in the update pass, so pinning the offset to
        # the selection unconditionally undid the wheel on the same frame
        # and the tree's mouse read as dead. `Scrollbar` owns that
        # arbitration now (see `follow`), which is why nothing else here
        # changed.
        @tree_scroll.update(rows.size, @visible_rows)
        @tree_scroll.follow(selected)
        scroll_offset = @tree_scroll.offset

        @drawn_rows.clear
        # Plan 409 slice 4: the titles this frame drew bold, on the same idiom.
        @drawn_unseen_titles.clear
        # Cleared on the `@drawn_rows` idiom above and for its reason:
        # they report what this frame *drew*, so a frame with no drag in
        # progress must not inherit the last one's drop target. #508.
        @drag_target_parent = nil
        @drag_target_line = nil
        @drawn_lifted_row = nil
        @drawn_drag_copy = nil
        # #507's saved views, above the divider and above everything the
        # tree draws. First, because every row below is placed relative
        # to it -- `#views_band_h` is the one number that crosses, and
        # `#recompute_layout!` has already taken the same number out of
        # `@visible_rows`, so the two cannot disagree about how many rows
        # fit.
        draw_views_band
        draw_tree_filter
        band_h = views_band_h
        # Before the rows, so each row the box will cover can say so below.
        tip = lay_out_tree_tooltip!(rows, scroll_offset, band_h)
        rows.each_with_index do |row, i|
          next if i < scroll_offset || i >= scroll_offset + @visible_rows
          y = (i - scroll_offset) * ROW_HEIGHT + TEXT_TOP + band_h
          indent = "  " * row.depth
          marker = row.has_children ? (row.expanded ? MARKER_EXPANDED : MARKER_COLLAPSED) : MARKER_LEAF
          # Still assembled, because the manifest reports it and the
          # goldens photograph the glyphs it describes -- but no longer
          # what gets drawn. See the `[slot][title]` split below.
          text = "#{indent}#{marker}#{row.item.title}"
          # #538: when this row is asking whether to archive, the string
          # that reached the framebuffer is the question and not the
          # title -- and `DrawnRow` records what was drawn. That is the
          # contract `app_attachments.cr` already keeps for `remove
          # foo?`, and it is what stops a golden photographing
          # `Archive "Foo"?` while the manifest reports a row that looks
          # completely ordinary. The title field keeps the real title
          # either way: it is an identity, not a rendering.
          #
          # Computed here, beside the ordinary `text`, and deliberately
          # through the *same* method and the *same* budget helper the draw
          # branch below uses, which is what `#armed_archive_budget` exists
          # for. Two
          # truncations of one sentence computed two ways would drift
          # the moment either changed.
          armed_archive = armed_archive?(row.item)
          if armed_archive
            text = "#{indent}#{marker}#{armed_archive_label(row.item.title, armed_archive_budget(row))}"
          end
          # The delete guard's question, on the same terms (app_delete_guard.cr).
          armed_delete = armed_delete?(row.item.id)
          if armed_delete
            text = "#{indent}#{marker}#{armed_delete_label(row.item.title, armed_archive_budget(row))}"
          end
          # A row being dragged stays `@tree`'s selection throughout (see
          # `App#handle_tree_mouse`), but the ordinary filled selection
          # band would read as "this is what's selected," not "this is
          # what's being moved" -- an outline instead, echoing
          # docs/design/mockups.html frame 3's dashed/dimmed treatment
          # within what raygui can actually draw (no dashed-line
          # primitive exists, so this is the closest faithful approximation).
          dragging_this_row = @drag_item_id == row.item.id
          # Open 365: a row a hold has lifted is drawn raised -- a page-
          # coloured card LIFT_PX above its slot, over a soft shadow, and
          # no selection band (frame 2 on note 271). Everything the row
          # draws after this reads `y`, so moving `y` moves all of it;
          # `DrawnRow` then records where it was really drawn.
          lifted_this_row = tree_lifted_id == row.item.id
          if lifted_this_row
            y -= LIFT_PX
            @drawn_lifted_row = i
            draw_lift_shadow(PANEL_X, y - 2, @panel_w, ROW_HEIGHT)
            Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, Palette.background)
          elsif i == selected
            if dragging_this_row
              draw_thin_outline(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, Chrome.border_quiet)
            else
              # #476: dimmed while the reading view has the keys, so it is
              # visible which pane the arrows go to (Paul's F5).
              Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT,
                read_focus? ? tree_dimmed_highlight_color : HIGHLIGHT)
            end
          end
          renaming = @mode == Mode::Rename && i == selected
          # The row draws as `[indent][chevron][icon][title]` (ADR-0023
          # Â§4, tickets #120, #132 and #134), where it used to draw as
          # one `DrawTextEx` over indent + marker + title.
          #
          # #120 made that split while changing **zero pixels**, which is
          # what let the 111 goldens that existed then, untouched, prove
          # it was sound.
          #
          # **This is the one place in the tree that still names that
          # number, and it is kept on purpose**: it is the size of the
          # corpus when #120 ran, and the claim is about that
          # verification rather than about today. Every other instance
          # was a claim about the *present* corpus, was stale, and now
          # names no count at all -- which is the repair, because a
          # count is a fact about the world and expires, where "the
          # render corpus" does not.
          #
          # That was a
          # constraint on that ticket and not a permanent one, and the
          # gutter is where it is deliberately spent: the chevron gets a
          # cell that no longer varies with which chevron it is, and
          # leaves stop starting 4px left of their sibling parents. See
          # `#icon_pen_x` for the widths and why.
          #
          # The icon cell was spent the same way and #328 took it back:
          # it is `font_size` wide on a row wearing an icon and zero on
          # a row that is not, so the default note -- which is every
          # note in every file until somebody opens the picker -- pays
          # the chevron cell and nothing else. `#icon_cell_w` carries
          # the argument, including why the question is asked per row
          # rather than per sibling group.
          #
          # What still holds, and is the reason the pen is walked rather
          # than measured: placing anything here with `#measure_text`
          # would be a rounded `Int32` computed by a different expression
          # than the one `DrawTextEx` walks, off by up to half a pixel,
          # against a harness that allows zero differing pixels. A
          # deliberate 26px shift is a re-record; half a pixel of
          # disagreement between the pen and the ruler is a bug that only
          # some rows have. `RaylibCompose.pen_advance` exists for that reason
          # alone and its comment has the full argument.
          slot = nil
          # What the slot actually painted (ADR-0023 Â§3, ticket #122):
          # the chevron, a built-in glyph, or a shader's quad. `"none"`
          # for a row that has no slot at all, which is the rename field
          # replacing the whole band -- the same three-way distinction
          # `slot` itself makes by being nilable, said in the vocabulary
          # a rule can assert.
          slot_paint = "none"
          note_id = nil
          if renaming
            # The rename text box replaces the whole row, marker
            # included, exactly as it did before the split -- so the slot
            # does not paint, and does not claim a rectangle either. A
            # shader icon under a rename field would be painting into
            # somebody else's control.
            draw_rename_field(y)
          else
            # One colour for both pieces: a dragged row is drawn GRAY
            # rather than BLACK (see the outline treatment above), and
            # the marker is part of the row being dragged.
            ink = dragging_this_row ? Chrome.hint : Chrome.ink
            slot, slot_paint, note_id = draw_tree_row_content(row, marker, y, ink,
              i == selected && !dragging_this_row)
          end

          # `rendered_as` distinguishes the ordinary text row from the
          # raygui text box that replaces it during a rename, and now
          # from a dragged row's outline treatment: all three occupy the
          # same band but look nothing alike, so a region rule that
          # assumed "text" (a highlight-filled band) for all of them
          # would assert the wrong thing about two thirds.
          #
          # (`renaming` is computed above, where the draw branch needs
          # it -- it used to be recomputed here.)
          rendered_as = if (overlay && covers_row?(overlay, y)) ||
                           (tip && covers_row?(tip.bounds, y))
                          # Drawn, then covered by a modal panel or the
                          # tree tooltip: the pixels in this band belong
                          # to what covers it now, so the row's own
                          # ink/selection-colour rules cannot hold and
                          # `rules.cr` skips them.
                          "occluded"
                        elsif dragging_this_row
                          "drag_outline"
                        elsif lifted_this_row
                          "lifted"
                        elsif renaming
                          "text_box"
                        elsif armed_archive
                          # #538: a row asking whether to archive. It is
                          # ordinary text in every geometric sense --
                          # `rules.cr`'s "looks like text, not a solid
                          # block" check applies to it unchanged, and it
                          # is deliberately listed beside `"text"` there
                          # rather than skipped.
                          #
                          # It gets its own name for what a *scenario*
                          # needs, which is the same thing
                          # `dictionary_armed` exists for one panel over:
                          # an armed row and an ordinary one differ in a
                          # colour and a question mark, which is exactly
                          # the kind of difference a pixel comparison
                          # notices and cannot name. A frame that
                          # photographed `Archive "Foo"?` while the model
                          # thought nothing was armed would mean the next
                          # press archives a note with no
                          # question having been asked.
                          "archive_armed"
                        elsif armed_delete
                          # The delete guard's question: text in every
                          # geometric sense, named for a scenario as
                          # `archive_armed` is.
                          "delete_armed"
                        else
                          "text"
                        end
          @drawn_rows << DrawnRow.new(
            index: i, depth: row.depth, marker: marker.strip, title: row.item.title,
            text: text, selected: i == selected,
            rendered_as: rendered_as,
            text_x: TEXT_X, text_y: y,
            text_w: renaming ? @tree_pane_width - 20 : measure_text(text, @settings.font_size),
            text_h: renaming ? ROW_HEIGHT : @settings.font_size,
            band_x: PANEL_X, band_y: y - 2, band_w: @panel_w, band_h: ROW_HEIGHT,
            slot: slot, slot_paint: slot_paint, icon: row.item.icon,
            section_count: section_count_for(row.item), note_id: note_id)
        end

        # Every shader icon this frame queued, in one pass grouped by
        # program (ADR-0023 Â§3, ticket #122). Here rather than inside the
        # loop for two reasons that happen to agree: #125 measured the
        # interleaved ordering at +14.5% of a 60fps budget at 46 rows,
        # and a quad drawn after every band and title lands *over* the
        # selection highlight, which is where an icon belongs.
        draw_queued_icons

        if (target = @drag_target) && @drag_item_id
          draw_drag_target(target, scroll_offset, band_h)
        end
      end

      # The three markers the tree can spell, and the set of them.
      #
      # Named rather than written inline in `#draw_tree_column` because
      # `#chevron_cell_w` sizes the chevron's cell from *all* of them:
      # the two have to be the same three strings or the cell is sized
      # for a chevron that is not the one drawn, which is a one-character
      # edit away from being the bug #134 reported. Referencing the same
      # constants is what makes that impossible rather than merely
      # unlikely.
      #
      # `MARKER_COLLAPSED` is the wide one at the default face (17px
      # against `MARKER_EXPANDED`'s 14 and a leaf's 9), but that is a
      # fact about a font and not about the design, so `#chevron_cell_w`
      # takes the max rather than hard-coding which.
      MARKER_EXPANDED  = "v "
      MARKER_COLLAPSED = "> "
      MARKER_LEAF      = "  "
      MARKER_SPELLINGS = {MARKER_EXPANDED, MARKER_COLLAPSED, MARKER_LEAF}

      # The tree's left gutter is `[indent][chevron cell][icon cell]`,
      # and the two cells are constants: **neither depends on the row**
      # (ADR-0023 Â§4, tickets #132 and #134).
      #
      # Before this, the gutter *was* the marker string, so it was
      # 13-14px on a parent and 9px on a leaf. Three things came out of
      # that, and they are one fact:
      #
      #   - an icon's rect, and so its `resolution` uniform, and so its
      #     size on screen, depended on whether the note happened to have
      #     children (#134);
      #   - an icon was drawn *instead of* the marker, so a collapsed
      #     parent wearing a static built-in had nowhere left to say it
      #     had children (#132). A shader escapes this -- `open` carries
      #     exactly what the chevron carried -- and a glyph cannot;
      #   - the titles were already misaligned by those same 4px, long
      #     before icons existed. Two spaces of indent look like
      #     alignment right up until something with an edge is drawn in
      #     them.
      #
      # Where the row's gutter starts: `TEXT_X` plus the pen walk over
      # the indent. The one part that is still measured rather than
      # constant, because the indent genuinely is a string.
      private def gutter_pen_x(row, font_size : Int32) : Float32
        depth_pen_x(row.depth, font_size)
      end

      # Where a gutter at `depth` starts, with no row needed: the drop
      # line asks this for a depth the dragged note is not at yet
      # (`#drop_line_x`).
      private def depth_pen_x(depth : Int32, font_size : Int32) : Float32
        TEXT_X.to_f32 + pen_advance("  " * depth, font_size)
      end

      # The chevron's cell: as wide as the widest marker the tree can
      # spell, so a parent, a collapsed parent and a leaf all hand the
      # icon cell the same x. Measured (the glyphs are still text and
      # still scale with the face) but **not from this row's marker**,
      # which is the whole difference.
      #
      # The trailing space each spelling carries is what separates the
      # chevron from the icon, so there is no third padding constant.
      private def chevron_cell_w(font_size : Int32) : Float32
        MARKER_SPELLINGS.max_of { |m| pen_advance(m, font_size) }
      end

      # The icon's cell: a square of the font's size on a row that wears
      # an icon, and **nothing at all on a row that does not** (ticket
      # #328).
      #
      # Square on purpose and not "as wide as a chevron": `resolution` is
      # a vec2 an icon divides by, so a square is the one rect an author
      # can write against without fitting code, and the shipped diamond's
      # bounding-box fit stops being a workaround for a rect that varied.
      # The font size rather than a fixed pixel count because everything
      # else in this column scales with the face and a gutter that did
      # not would break at the other end of the settings slider.
      #
      # ## Per row, and the reason the alternatives lose
      #
      # This used to be `font_size` unconditionally, and the argument for
      # that was written down here: collapsing the cell when absent would
      # give rows with icons a different title x from rows without, and
      # would make the column jump sideways the moment somebody set an
      # icon. Both consequences are real and both still happen. What the
      # argument got wrong is the price: **the reservation is paid by
      # every note in every file, and it is collected for a feature
      # almost nothing uses.** `notes.icon` is NULL on every note that has
      # ever existed until somebody opens the picker, so the default case
      # -- the overwhelmingly common one -- was buying alignment between
      # a set of rows with icons that is empty and a set without that is
      # everything.
      #
      # The third option, and the one #328 left open, was to ask the
      # question per *sibling group* or per *tree*: reserve on every row
      # as soon as any row has an icon. It was rejected on two grounds.
      #
      # The first is that the fear it answers does not exist. **The
      # disclosure chevron's x does not depend on this cell** -- the
      # gutter is `[indent][chevron][icon][title]` and the chevron is
      # left of the icon, so `#gutter_pen_x` is `TEXT_X` plus the indent
      # and nothing else. Markers cannot go ragged whatever this returns;
      # what varies is where each row's *title* starts, and a title that
      # starts further right because there is a glyph in front of it is
      # not a misalignment, it is the glyph.
      #
      # The second is that a group-scoped answer buys a smaller
      # alignment with a larger surprise. Setting one note's icon would
      # move its siblings' titles, or the whole tree's -- editing a row
      # you are not looking at, which is the one thing a layout rule
      # should not do. Scoped to the *visible* rows it is worse still:
      # the column would depend on scroll and expansion state, so
      # scrolling an icon into view would shift every row on screen.
      #
      # ## The predicate is "wears an icon", not "painted one"
      #
      # `Icon.default?` and not "did `#paint_slot` put anything there".
      # A note wearing a shader this file has lost, a `marker:` id this
      # build does not ship, or GLSL that will not compile keeps its
      # square and empties it -- which is exactly the fallback stability
      # `#paint_slot` argues for, a shader that stops compiling emptying
      # a square instead of moving a column. Keying on what was painted
      # would make the tree's indentation depend on GL, on the trust
      # gate, and on whether a file had been marked trusted yet.
      private def icon_cell_w(row, font_size : Int32) : Float32
        Icon.default?(row.item.icon) ? 0.0_f32 : font_size.to_f32
      end

      # Where a row's icon cell starts, which is where its chevron cell
      # ends.
      private def icon_pen_x(row, font_size : Int32) : Float32
        gutter_pen_x(row, font_size) + chevron_cell_w(font_size)
      end

      # Where a row's title starts, which is where the gutter ends.
      #
      # **Shared with `#handle_tree_click` on purpose, and that sharing is
      # a bug fix rather than tidiness** (ticket #126). The hit test used
      # to compute its own `(row.depth + 1) * 2 * 8` on an "~8px/char"
      # assumption, against a real indent of ~9px. At depth 0 that made
      # the live region `px < 16` while the marker drew at x 10-24 â so
      # clicking the chevron did not toggle it and clicking the empty
      # padding at x 2 did. Nothing noticed for as long as the marker was
      # two characters of grey text; painting an icon into the slot
      # (#122) made it obvious immediately, because a spinning diamond
      # invites the click that a `>` does not.
      #
      # The gutter makes that sharing cheaper rather than more expensive,
      # which is what ADR-0023 Â§4 predicted: the boundary is now one
      # measured term plus two constants, and it no longer depends on
      # `expanded` or `has_children` at all -- so toggling a row can no
      # longer move its own hit region out from under the pointer.
      #
      # **The icon cell toggles expansion too**, because this is the
      # whole gutter's boundary and not the chevron cell's. Three reasons
      # agreeing: it is what #126 landed (every pixel of the rect an icon
      # paints into is live, and a spinning diamond invites the click far
      # more than a `>` does); there is no competing action wanting those
      # pixels, since an icon is set from the context menu and never by
      # clicking one; and a dead stripe between two live ones is exactly
      # the kind of second boundary #126 was about not having.
      #
      # Since #328 the icon cell is zero-width on a row with no icon, so
      # on those rows this is the chevron cell's boundary after all --
      # which is the pre-icon hit region, restored, and still one
      # expression rather than two.

      # #525's guidance mark, a collapsing cell **after** the icon cell.
      #
      # Zero-wide when the row's note carries no guidance of its own,
      # copying `#icon_cell_w` exactly (#328): a row without the thing
      # pays no gutter for it, so an unguided tree is laid out to the
      # pixel as it was before this existed.
      #
      # **This makes guided rows a third right-anchored contributor
      # against #517's 500px title clamp**, after the icon and the
      # chevron â #134's standing warning about a gutter cell whose
      # width depends on the row. The shift is `font_size` on a guided
      # row and zero elsewhere, and `app_guidance_spec` measures
      # `title_pen_x` on one of each rather than asserting it is small.
      private def guidance_cell_w(row, font_size : Int32) : Float32
        @guided_notes.includes?(row.item.id) ? font_size.to_f32 : 0.0_f32
      end

      private def guidance_pen_x(row, font_size : Int32) : Float32
        icon_pen_x(row, font_size) + icon_cell_w(row, font_size)
      end

      # Filled dot accepted, hollow ring with a slash unaccepted.
      #
      # **Two shapes and not two colours**, which is Paul's ruling: the
      # alert has to survive a person who cannot separate the two
      # colours, and colour alone would make the unaccepted state
      # invisible to them on a feature about instructions a model will
      # follow.
      #
      # **And it must not read as a broken control.** #510 and #522 are
      # two days of exactly that: a glyph that looks like something not
      # working rather than something not yet done. So the unaccepted
      # mark is drawn in the ALERT colour at full strength, never
      # greyed or dimmed â dimming is this codebase's disabled
      # vocabulary, and borrowing it here would say "this does not
      # work" where the truth is "you have not agreed to this yet".
      #
      # **The colours, and the first choice here was wrong in a way
      # worth recording.** `Palette.link_dangling` was the obvious
      # reach -- it is what `app_write_conflicts.cr:340` already uses
      # for theirs' incoming text, which is close to "awaiting your
      # decision". But `build_link_dangling` is `base08.dimmed`, and
      # `.dimmed` is `desaturated(DIMMED)`: it says **less than fully
      # real**. Unaccepted guidance is fully real -- the words are
      # there and it is the AGREEMENT that is missing -- so
      # desaturating it states the opposite of the fact, in a comment
      # that claimed to avoid exactly that.
      #
      # `Palette.marker` (`base0F`) instead: undimmed, salient, derived
      # per theme, and its base16 slot is "Markup Lists" -- a small
      # glyph in a gutter position, which is literally what this is. It
      # shares no view with a list bullet, which is this file's own test
      # for when two roles may share a slot. A hand-built constant was
      # not an option: all eight accents carry a role already, and
      # #164/#172 are why a colour outside the scheme is not derived by
      # eye.
      #
      # The SALIENCE is the right way round now: accepted is quiet
      # (`muted`), unaccepted is loud. The earlier pairing had the
      # settled state plain and the unsettled one desaturated.
      #
      # It is deliberately **not** clickable, and today there is nowhere
      # in the app to accept from at all -- the verb is
      # `burl-backend guidance PATH NOTE accept` until the body pane's
      # guidance section lands. That gap was weighed rather than
      # inherited: a mark that alerts with no in-app remedy is #510's
      # shape, and the judgement was that a box in a gutter reads as
      # notation where a greyed word sitting inline reads as an
      # operator. A tree glyph that accepted on click would be a
      # one-pixel target for the most consequential action in the
      # feature, so the press belongs in the section's header when it
      # arrives, not here.
      #
      # Two shapes, and both are AXIS-ALIGNED FILLED RECTANGLES ON
      # INTEGER BOUNDS, which is not a style choice.
      #
      # The first draft used `draw_circle`, `draw_circle_lines` and
      # `draw_line`, and `checks.burl-gl-primitives` refused all three
      # by name. Its rule (#349, after #324/#326/#329): GL_LINES uses
      # the diamond-exit endpoint rule and filled triangles use the
      # top-left fill rule, both resolved in DEVICE space, so both flip
      # when Mesa hands a window framebuffer and an FBO opposite y
      # orientations. Compositing draws into an FBO, so such a mark
      # would render one way composited and another way not -- and the
      # goldens only ever see one of the two. A rectangle on integer
      # bounds has no tie to break.
      #
      # So the distinction is a SQUARE against a BAR rather than round
      # against round-with-a-slash:
      #
      #   accepted    a small filled square, quiet, `Palette.muted`
      #   unaccepted  a tall thin bar, loud, `Palette.marker`
      #
      # Three differences carrying one meaning -- shape, size and colour
      # -- because #522 says colour alone is not enough and a person
      # reading this gutter is scanning rather than studying. Neither
      # is dimmed: `.dimmed` is `desaturated` in this palette and says
      # "less than fully real", which is the wrong thing to say about
      # guidance that is entirely real and merely unagreed-to.
      private def draw_guidance_mark(row, x : Float32, y : Int32, font_size : Int32) : Nil
        return if guidance_cell_w(row, font_size).zero?
        # Centred in the cell, and the arithmetic is integer from here
        # down: a mark whose position came from rounding two floats
        # would wobble by a pixel against the indent underneath it,
        # which is #134's shape one cell over.
        cell = font_size
        left = x.to_i
        top = y - 2
        # The two shapes, from the one helper that draws them --
        # `#draw_guidance_state_mark`, which the CONTEXT column's
        # "from above" links also call, so one fact has one
        # vocabulary.
        draw_guidance_state_mark(left, top, !@unaccepted_notes.includes?(row.item.id))
        # The cell, not the glyph -- and it is recorded because this is
        # the only thing that PRICES `title_pen_x`.
        #
        # Every guided row's title starts at this rectangle's right edge
        # (`title_pen_x` is literally `guidance_pen_x + guidance_cell_w`),
        # so emitting the rectangle turns "the title moved by a
        # font-size" from a sentence somebody wrote into a number a
        # `.rules` file reads. A comment claiming the offset would be the
        # expired-premise shape this project keeps paying for: true when
        # typed, and silent the day the cell stops being square.
        #
        # **A `region` rule asserts the FIRST rectangle only**, and a tree
        # with two guided rows records two under this name. So the rule
        # pins the topmost guided row and says nothing about the second;
        # the second row's mark is held by its golden pixels instead.
        # That is a limit of the instrument rather than a gap in the
        # corpus, and it is written here so the next person does not read
        # a passing rule as a claim about every row.
        #
        # It also witnesses that this method RAN. That is not a
        # by-product: the first version of this cell was defined and
        # never called, and a typecheck, a recorded golden and 50 green
        # rules all passed over a gutter that painted nothing.
        record_region("tree.guidance_mark", left, top, cell, ROW_HEIGHT)
      end

      # **The one place #525's two acceptance shapes are drawn**, so the
      # tree gutter and the CONTEXT "from above" links cannot drift
      # into two vocabularies for one fact.
      #
      #   accepted    a small filled square, quiet, `Palette.muted`
      #   unaccepted  a tall thin bar, loud, `Palette.marker`
      #
      # Shape and size rather than colour (#522), and neither dimmed:
      # `.dimmed` is `desaturated`, which says "less than fully real"
      # about guidance that is entirely real and merely unagreed-to.
      #
      # Both are axis-aligned filled rectangles on integer bounds, and
      # that is a constraint rather than a style:
      # `checks.burl-gl-primitives` refuses anything whose coverage is
      # decided by a device-space tie-break (#349), because such a
      # primitive renders one way composited and another way not. An
      # earlier draft used a circle and a slash and was refused by name.
      #
      # The outlined square that replaced them was refused for a
      # different reason -- an empty box beside a title is the
      # strongest "tick me" convention there is, in an app that has
      # real checkboxes in note bodies.
      def draw_guidance_state_mark(x : Int32, y : Int32, accepted : Bool) : Nil
        cell = @settings.font_size
        if accepted
          side = (cell * 1 // 3).clamp(4, 7)
          Raylib.draw_rectangle(x + (cell - side) // 2, y + (ROW_HEIGHT - side) // 2,
            side, side, Palette.muted)
        else
          w = (cell // 5).clamp(2, 4)
          h = (ROW_HEIGHT * 5 // 9).clamp(8, 14)
          Raylib.draw_rectangle(x + (cell - w) // 2, y + (ROW_HEIGHT - h) // 2,
            w, h, Palette.marker)
        end
      end

      private def title_pen_x(row, font_size : Int32) : Float32
        guidance_pen_x(row, font_size) + guidance_cell_w(row, font_size)
      end

      # Whether a row band starting at `y` is behind `overlay`. Compared
      # against the band, not the text: a panel edge cutting through the
      # highlight band but missing the glyphs still breaks the
      # selected-row colour rule.
      private def covers_row?(overlay : Tuple(Int32, Int32, Int32, Int32), y : Int32) : Bool
        ox, oy, ow, oh = overlay
        band_top = y - 2
        band_bottom = band_top + ROW_HEIGHT
        ox < PANEL_X + @panel_w && ox + ow > PANEL_X && oy < band_bottom && oy + oh > band_top
      end

      # Whichever modal panel is currently covering the tree, or `nil`.
      #
      # Every covering panel counts, whatever its fill or width: "a panel
      # is drawn over this row, so the row's own ink rules don't apply to
      # it" holds for all of them, or the rule stops meaning anything.
      # Which mode covers what is `#mode_answer`'s exhaustive `case`
      # (`app_kit.cr`), read here through `#modal_overlay`. A covering
      # mode that answered no overlay would have its panel's ink asserted
      # as the row's own. The context menu is the panel most likely to
      # land on a row, since it opens under the pointer (#73).
      private def modal_overlay_bounds : Tuple(Int32, Int32, Int32, Int32)?
        modal_overlay.try &.last
      end

      # The same answer with the panel's name on it, for
      # `#write_manifest` (#191, #256).
      #
      # One `case` producing both -- `#mode_answer`'s (app_kit.cr), read
      # through `#open_kit_panel` -- rather than a second one producing
      # the name: the render suite now fails a frame whose overlay does not
      # fit above the footer, and an overlay the manifest forgot to name
      # is an overlay that rule cannot see. Two case statements is one
      # arm short of exactly that, which is the shape `ContextMenu`'s
      # missing arm above already took once.
      #
      # The names are the ones `#write_manifest` already declares its
      # regions under, so a `.rules` file naming `panel.settings` and a
      # failure naming `panel.settings` are talking about the same box.
      # `ui/region-drawn-check.sh` enforces it: a frame that draws a
      # panel must name that same panel as its overlay. That equality is
      # why these labels moved with the regions in the `panel.<mode>`
      # rename (ADR-0024 Â§10).
      private def modal_overlay : Tuple(String, Tuple(Int32, Int32, Int32, Int32))?
        # Since #571 slice 4 every overlay label -- the panels' and the
        # five popup menus' -- comes from its kit declaration, the same
        # object `#layout_regions` asks for its region, so the two cannot
        # disagree about membership (#514) as well as about where. One
        # exhaustive map, `#open_kit_panel`, as this method's comment
        # asks; the per-panel reasons each is listed moved beside its
        # bounds, in `app_kit.cr`'s `#host_panel_bounds`, and the #510
        # argument for naming the modes that cover nothing moved with the
        # map. The menus are overlay labels and NOT regions (`regions.cr`'s
        # note on the `overlay` key); their declarations say so.
        open_kit_panel.try { |panel| kit_panel_overlay(panel) }
      end

      private def popup_bounds(menu : RaylibWidgets::PopupMenu) : Tuple(Int32, Int32, Int32, Int32)
        b = menu.menu_bounds
        {b.x, b.y, b.w, b.h}
      end

      # The raised copy a tree drag carries (Open 365; frames 5 and 5b on
      # note 271, as Paul ruled them): the dragged row's own content on a
      # page-coloured card over the lift shadow, placed at the pointer less
      # the grab point `#tree_press!` recorded (`@drag_grab`), so the grab
      # point stays under the pointer in both x and y -- whatever the tree
      # scrolls under it. The row's slot keeps today's
      # grey drag outline underneath; this is drawn in addition to it.
      #
      # **Drawn after the three panes and clipped to the window, not the
      # tree column**, because the copy moves freely and may leave the
      # column -- Paul wants to be able to carry a note out of it later
      # (Open 373), though nothing here drops anywhere but the tree.
      #
      # **The drop visual is drawn again on top**, inside the tree's
      # scissor as the first time, so the line saying where the note lands
      # is never under the thing being carried. It records the same rows
      # and `y`s it recorded the first time.
      #
      # The row is drawn by `#draw_tree_row_content` under a translation
      # of whole pixels, which moves glyph quads and axis-aligned
      # rectangles without changing which pixels they cover. Regions are
      # not recorded while it draws: a copy is not a second guidance mark.
      private def draw_drag_copy : Nil
        return unless (dragging_id = @drag_item_id) && (pointer = @drag_pointer)
        rows = @tree.visible_rows
        return unless i = rows.index { |r| r.item.id == dragging_id }
        row = rows[i]
        band_h = views_band_h
        scroll_offset = @tree_scroll.offset
        y = (i - scroll_offset) * ROW_HEIGHT + TEXT_TOP + band_h
        marker = row.has_children ? (row.expanded ? MARKER_EXPANDED : MARKER_COLLAPSED) : MARKER_LEAF
        # The card's top-left is the pointer less the grab point, raised
        # LIFT_PX; the translation is from where the row's own slot is
        # drawn now, so a scroll under the drag moves the slot and not the
        # card.
        card_x = pointer[0] - @drag_grab[0]
        card_y = pointer[1] - @drag_grab[1] - LIFT_PX
        dx = card_x - PANEL_X
        dy = card_y - (y - 2)
        @drawn_drag_copy = {card_x, card_y, pointer[0], pointer[1]}
        RLGL.push_matrix
        RLGL.translate_f(dx.to_f32, dy.to_f32, 0_f32)
        @drawing_drag_copy = true
        @drag_copy_dx = dx
        begin
          draw_lift_shadow(PANEL_X, y - 2, @panel_w, ROW_HEIGHT)
          Raylib.draw_rectangle(PANEL_X, y - 2, @panel_w, ROW_HEIGHT, Palette.background)
          draw_tree_row_content(row, marker, y, Chrome.ink, false)
          # A shader icon is queued, not drawn; flush it under the same
          # translation, or it would land in the slot instead of the copy.
          draw_queued_icons
        ensure
          @drawing_drag_copy = false
          @drag_copy_dx = 0
          RLGL.pop_matrix
        end
        # The card and its shadow, as the one region it is. A copy may go
        # anywhere in the window (Paul's ruling on note 271) -- over the
        # divider, the gap beside it, the body -- so the rules' "nothing
        # is drawn outside the declared regions" needs it declared rather
        # than exempted. Three pixels of side shadow each way, nine below.
        record_region("tree.drag_copy", card_x - 3, card_y, @panel_w + 6, ROW_HEIGHT + 9)
        if target = @drag_target
          Raylib.begin_scissor_mode(0, 0, @tree_pane_width, content_h)
          draw_drag_target(target, scroll_offset, band_h)
          Raylib.end_scissor_mode
        end
      end

      # One tree row's `[chevron][icon][guidance mark][title]`, drawn at
      # the row's own `y` -- the body of `#draw_tree_column`'s row loop
      # for every row that is not being renamed, and, under a translation,
      # the raised copy a drag carries (`#draw_drag_copy`, Open 365).
      # Returns the icon cell and what painted it, which the loop records
      # in `DrawnRow`, and the note id it drew when ids are on (#354).
      # `selected_band` is whether the row sits on the selection band,
      # which `#paint_slot` and the id both ink for.
      private def draw_tree_row_content(row, marker : String, y : Int32,
                                        ink : Raylib::Color,
                                        selected_band : Bool) : {Slot, String, NoteIdLabel?}
        font_size = @settings.font_size
        # The four gutter cells, all derived from `#icon_pen_x` and
        # `#title_pen_x` so the picture and the hit test cannot
        # disagree about where any of them ends (see those two).
        chevron_x = gutter_pen_x(row, font_size)
        icon_x = icon_pen_x(row, font_size)
        title_x = title_pen_x(row, font_size)
        # Rounded to the pixel grid once, from the same floats the
        # glyphs are drawn at.
        #
        # Built *before* the slot is painted, because #122's icons
        # paint into it: an icon's quad is this rectangle, and an
        # icon's `resolution` uniform is this rectangle's size. Its
        # width is `#icon_cell_w` rounded rather than
        # `title_x - icon_x`, which is the same number said the way
        # that keeps every row's icon the same size: a difference of
        # two rounded floats would wobble by a pixel with the indent
        # underneath it, which is the shape of the bug #134 reported
        # one level up.
        #
        # Since #328 the width is `0` on a row wearing no icon, and
        # the rectangle is still built and still reported: `x` is
        # where an icon *would* go, `x + w` is the title's x either
        # way, and a rule can assert the collapse by name rather
        # than infer it from a pixel diff. `nil` stays reserved for
        # a row with no gutter at all -- the rename field -- because
        # "no icon" and "no gutter" are two different facts.
        slot = Slot.new(
          x: icon_x.round.to_i, y: y,
          w: icon_cell_w(row, font_size).round.to_i, h: font_size)
        # The chevron, in its own cell, on **every** row -- including
        # rows wearing an icon. That is #132: a `marker:` built-in is
        # a static glyph with nowhere to put the expansion state, so
        # drawing it *instead of* the chevron made a collapsed parent
        # indistinguishable from a leaf. Unconditional rather than
        # `if row.has_children`, because a childless row spells its
        # marker as two spaces and drawing those is exactly what this
        # line did before the gutter existed.
        draw_text_at(marker, chevron_x, y, font_size, ink)
        # A built-in glyph or a queued shader quad, into the icon
        # cell beside the chevron -- `app_icon_paint.cr` decides, and
        # for the default icon that every note has today it paints
        # nothing at all and says `"marker"`.
        slot_paint = paint_slot(row, slot, icon_x, y, font_size, ink,
          selected_band)
        # #525's guidance mark, in the cell between the icon and the
        # title. Drawn from `guidance_pen_x` rather than from
        # `icon_x + slot.w`, so the picture reads the same arithmetic
        # `title_pen_x` does and the two cannot drift.
        #
        # It is a no-op on an unguided row: `guidance_cell_w` is 0
        # there, the method returns before painting or recording, and
        # `title_x` is what it always was.
        draw_guidance_mark(row, guidance_pen_x(row, font_size), y, font_size)
        # #538's armed archive turns this row into its own question,
        # drawn in the band the title would have used. It **replaces**
        # the title and the count rather than sitting beside them: an
        # armed row is a question, and the note's name is already
        # inside the question.
        #
        # `CONTEXT_ATTACHMENT_ARMED_COLOR` by name as well as by
        # value, on `DICTIONARY_ARMED`'s argument -- this is the third
        # surface carrying the press-once-to-ask gesture, and three
        # reds for one idea would be three ideas.
        #
        # The budget is `PANEL_X + @panel_w - title_x`, the row's own
        # remaining width and the idiom `app_dictionary.cr` uses for
        # the same question. `#armed_archive_label` is what decides
        # which clause to sacrifice when it does not fit.
        #
        # A section row cannot arm -- `#archive_selected!` refuses
        # the section itself -- so the question and the count cannot
        # collide today. If that ever changes, the question wins:
        # it is the only thing on this row that is about to destroy
        # something.
        #
        # With ids on, everything in this cell is cut at `clip_x`, 8 px
        # left of the id: the title, a section's count and the armed
        # question alike (#354, frame 354-2b on note 892).
        id_x = note_id_pen_x(row, font_size)
        clip_x = id_x.try { |x| x - NOTE_ID_GAP }
        with_title_clip(clip_x) do
          if armed_archive?(row.item)
            draw_text_at(
              armed_archive_label(row.item.title, armed_archive_budget(row)),
              title_x, y, font_size, CONTEXT_ATTACHMENT_ARMED_COLOR)
          elsif armed_delete?(row.item.id)
            draw_text_at(
              armed_delete_label(row.item.title, armed_archive_budget(row)),
              title_x, y, font_size, CONTEXT_ATTACHMENT_ARMED_COLOR)
          else
            # Plan 409 slice 4 (F1 option b): a note with lines changed
            # since you looked has its title in bold, until you leave it
            # (F7). Weight only, no colour or glyph: Paul's pick.
            title_face = unseen_note?(row.item.id) ? Fonts::Face::Bold : Fonts::Face::Regular
            @drawn_unseen_titles << row.item.title if title_face.bold?
            draw_text_at(row.item.title, title_x, y, font_size, ink, title_face)
            # ...and the section's count after it (#538), which is the
            # half of "a collapsed section with a count" a `rows`
            # assertion cannot make: the row being present says nothing
            # about how much is behind it.
            #
            # Its own `draw_text_at` rather than appended to the title
            # string, for two reasons that happen to agree. The title is
            # `notes.title` and must stay exactly that -- it is what
            # `[[Wiki links]]` resolve against and what the manifest
            # reports -- so concatenating would put a rendering artefact
            # into an identity. And a separate call can ink it GRAY,
            # which is what says "this is about the row, not part of its
            # name".
            #
            # Placed by measuring the title rather than guessing: the
            # font is proportional, so nothing here is a round number.
            if section_count = section_count_for(row.item)
              count_x = title_x + measure_text(row.item.title, font_size, title_face)
              draw_text_at(" (#{section_count})", count_x, y, font_size,
                Chrome.hint)
            end
          end
        end
        note_id = if id_x && clip_x
                    draw_note_id(row, id_x, clip_x, y, font_size, ink, selected_band)
                  end
        {slot, slot_paint, note_id}
      end

      # The insertion-line-and-highlighted-parent visual
      # docs/design/mockups.html frame 3 calls for: "a 1px insertion line
      # at the target depth, and the drop parent highlighted." Drawn
      # after the row loop so it sits on top of the dashed dragged row,
      # not under it. Silently skips whichever half has scrolled out of
      # the visible window -- nothing here auto-scrolls toward the drag
      # edge the way some editors do, so a target off-screen just isn't
      # drawn rather than drawn somewhere wrong.
      #
      # ## `band_h` is passed, not asked for (#508)
      #
      # It is the caller's own local from `#draw_tree_column`, handed
      # over beside `scroll_offset` because the two are the same kind of
      # thing: the pair of numbers that turn a row *index* into a row
      # *position*, and this method was only ever given the first of
      # them.
      #
      # That omission is the whole of #508. #507 put the saved-views band
      # above the tree and moved every row down by its height, and the
      # row loop, the click hit test, the press hit test and the
      # insertion hit test all learned the new term. This method computed
      # its own `y` from `TEXT_TOP` and did not, so the outline and the
      # insertion line drew one band-height above the rows they described
      # while the drop itself landed exactly where the user aimed --
      # which is why it read as "the visual is missing an offset" rather
      # than as anything being broken.
      #
      # Taking the number rather than calling `#views_band_h` again is
      # the point. A third expression of the placement rule is a third
      # thing to remember; a parameter makes the next change to that rule
      # break this call site, where a forgotten `+ views_band_h` breaks
      # only the pixels.
      private def draw_drag_target(target : RaylibWidgets::TreeView::DropTarget(Note),
                                   scroll_offset : Int32, band_h : Int32) : Nil
        if parent_id = target.parent_id
          if idx = @tree.visible_rows.index { |r| r.item.id == parent_id }
            if idx >= scroll_offset && idx < scroll_offset + @visible_rows
              y = (idx - scroll_offset) * ROW_HEIGHT + TEXT_TOP + band_h - 2
              @drag_target_parent = {idx, y}
              draw_thin_outline(PANEL_X, y, @panel_w, ROW_HEIGHT, DRAG_LINE)
            end
          end
        end

        return unless target.line_row_index >= scroll_offset && target.line_row_index <= scroll_offset + @visible_rows
        line_y = (target.line_row_index - scroll_offset) * ROW_HEIGHT + TEXT_TOP + band_h - 2
        line_x = drop_line_x(target.depth)
        @drag_target_line = {target.line_row_index, line_y, line_x, target.depth}
        # `#draw_hrule` takes a width, and that is one deliberate
        # behaviour change (#329). `draw_line` drew a *reversed* segment
        # when the indent had run past the panel's right edge -- depth 23
        # at the default tree width, depth 7 in a narrow one -- which put
        # ink outside the tree region rather than showing a drop target,
        # and no scenario has ever exercised it. A negative width draws
        # nothing instead. The drop parent's outline above is still drawn
        # at any depth, so the gesture keeps its feedback.
        draw_hrule(line_x, line_y, PANEL_X + @panel_w - line_x, DRAG_LINE)
      end

      # Where the drop line for `depth` starts: where the title of a row
      # at that depth starts when the row wears no icon and no guidance
      # mark (Paul's ruling on #139, REVIEW note 892, item 1). A row
      # wearing either starts its title 18 or 36 px further right at the
      # 18 px default, so the line starts left of that title.
      #
      # `#desired_depth_for` reads a pointer's x back through this, so
      # the depth a drag asks for is the depth of the line drawn under
      # the pointer. Rounded once here, so both read the same pixel.
      private def drop_line_x(depth : Int32) : Int32
        font_size = @settings.font_size
        (depth_pen_x(depth, font_size) + chevron_cell_w(font_size)).round.to_i
      end

      # The tree drop target this frame drew, onto the manifest's JSON
      # builder: `{"line": {"row": 2, "y": 83}, "parent": null}`. #508.
      #
      # **An object with two always-present keys, each nullable, and the
      # shape is the load-bearing part.** The obvious alternative is a
      # positional string like `"line 2 83 parent none"`, which is fewer
      # characters here and pays for them at the other end: it has to be
      # split by word index in two places, and â worse â its "nothing
      # drawn" value is the empty string, which is what a reader also
      # sees for a manifest written before this field existed. An absence
      # meaning *not drawn* and an absence meaning *not measured* would be
      # the same absence. That is #205's shape one layer down, and #205
      # is why a `.rules` file that asserts nothing is a refusal here
      # rather than a warning.
      #
      # With an object, `rules.cr` fails on the missing key and reads
      # null as "drawn nothing", and nobody has to remember to emit a
      # sentinel. It is also the first manifest field for this surface,
      # so its shape is what the next one copies.
      #
      # The two halves are independently nullable because they go missing
      # for unrelated reasons: a drop at root outlines no parent, and
      # either half is skipped when its own row has scrolled out of the
      # visible window. One combined flag could not tell "no drag" from
      # "a drag whose parent is off-screen", so a rule asserting the
      # gesture would pass on a frame where half of it never reached the
      # framebuffer.
      #
      # The line also carries the `x` it starts at and the `depth` it
      # stands for, so a rule can check the line starts where a title at
      # that depth starts (#139). The outline spans the whole row, so the
      # parent half has no `x` to report.
      def build_drag_target(j : JSON::Builder) : Nil
        j.object do
          j.field "line" do
            if line = @drag_target_line
              j.object do
                j.field "row", line[0]
                j.field "y", line[1]
                j.field "x", line[2]
                j.field "depth", line[3]
              end
            else
              j.null
            end
          end
          j.field "parent" do
            if parent = @drag_target_parent
              j.object do
                j.field "row", parent[0]
                j.field "y", parent[1]
              end
            else
              j.null
            end
          end
        end
      end

      # Both `PopupMenu` consumers draw identically -- a `Palette.background` box,
      # a border, one label per entry -- so this is that drawing, once.
      # The `Palette.background` fill is load-bearing beyond looks: it means a
      # panel over the tree adds no ink of its own where a row's text
      # used to be, which is why the settings panel (and now the File
      # dropdown) need no occlusion handling the way the file browser
      # does.
      # The in-place rename editor over the selected row: a border, the
      # title, a selection block behind whatever part of it is selected,
      # and a caret. Since #188 that is a real range rather than
      # all-or-nothing, and the drawing of all three is
      # `#draw_line_edit` below.
      #
      # **No longer a `Raygui.text_box`.** It was one until double-click
      # rename needed the title to arrive selected, and raygui's box has
      # no way to express that -- it owns its own keyboard handling, does
      # its editing inside its own draw call, and exposes neither a
      # selection nor a caret position to set. `app_find.cr`'s
      # `#draw_find_field` had already made exactly this argument and
      # hand-rolled its own field for it; the comment there says "none of
      # that applies to the rename row, which is why raygui is still
      # right there," and that stopped being true the moment this row
      # needed a selection. So it is drawn the way find's field is,
      # sharing its constants rather than inventing a parallel set.
      #
      # Two things fall out that are worth more than the selection
      # itself. Typing here now goes through `#type_char` like every
      # other typed character in the app, so `"type:"` reaches this field
      # and a render scenario can photograph a rename *in progress* --
      # the old box could only ever be photographed pre-filled, which
      # `#draw_find_field` calls out by name. And it is one raygui call
      # site fewer (ticket #12).
      private def draw_rename_field(y : Int32) : Nil
        w = @tree_pane_width - TEXT_X - 10
        Raylib.draw_rectangle(TEXT_X, y - 2, w, ROW_HEIGHT, RENAME_FIELD_BG)
        draw_thin_outline(TEXT_X, y - 2, w, ROW_HEIGHT, find_border_color)
        # Ticket #140. The field's own box, which is the one it fills and
        # outlines above -- not the text inside it, and not the row it
        # replaces. A rename field is up for a few seconds at a time, so
        # this is a region that exists on very few frames; that is fine
        # and is the same conditional-declaration rule `empty_state` and
        # `panel.file_browser` already follow. A decoration bound to it simply
        # has nothing to paint on the frames where nobody is renaming.
        #
        # The band is taller than the glyphs and starts a pixel above
        # them, which is this row's own geometry rather than the default
        # `#draw_line_edit` uses -- the field is a whole tree row here,
        # not a box drawn around one line of text.
        #
        # Scrolled to its caret within the box (lane-lineedits), which
        # `#draw_boxed_line_edit` records as `tree.rename_field`.
        draw_boxed_line_edit(@rename_field, "tree.rename_field", {TEXT_X, y - 2, w, ROW_HEIGHT},
          TEXT_X + 4, y, @settings.font_size, band_y: y - 1, band_h: ROW_HEIGHT - 2)
      end

      # A `RaylibWidgets::LineEdit` on screen: the selection behind the
      # text, the text, and the caret over it (#188). The one place all
      # three hand-built fields are drawn, which is what stops them
      # looking like three different controls now that all three have
      # something to say about a caret and a selection.
      #
      # The selection is drawn *behind* the text and only as wide as the
      # characters it covers. A full-width band would read as "this row
      # is highlighted" -- which, in the rename row, every selected row
      # already is -- rather than "these characters are selected", and
      # the difference between those two is the entire message the field
      # has to get across before the next keystroke replaces them.
      #
      # Both ends of the band are measured as *prefixes of the drawn
      # string*, never as the width of the selected slice. Raylib rounds
      # every measurement to whole pixels, so a string's width is not
      # the sum of its pieces' widths (HANDOFF has the eleven goldens
      # that proved it), and a band measured from the slice would drift
      # away from the glyphs it is meant to sit under by a pixel per
      # rounding. Two prefix measurements subtract exactly.
      #
      # `caret: false` draws the field without its caret: the export
      # browser's Name field while the keyboard is on its Links choice
      # (frame E5, #583), where a caret would say two places have it.
      #
      # `width:` is the room the text has, in pixels from `x`. A field
      # given one scrolls to keep the caret in view and draws only the
      # characters that fit, so text and caret stay inside the box (plan
      # 285 backlog: a Serve address longer than its field drew past it).
      # Without one the whole text is drawn from `x`.
      private def draw_line_edit(field : RaylibWidgets::LineEdit, x : Int32, y : Int32,
                                 font_size : Int32,
                                 band_y : Int32? = nil, band_h : Int32? = nil,
                                 caret : Bool = true, width : Int32? = nil) : Nil
        shown = width ? line_edit_shown(field, width, font_size) : field.text
        if band = line_edit_selection_x(field, shown, x, font_size)
          Raylib.draw_rectangle(band[0], band_y || y, band[1] - band[0], band_h || font_size, HIGHLIGHT)
        end
        draw_text(shown, x, y, font_size, Chrome.ink)
        return unless caret
        Raylib.draw_rectangle(line_edit_caret_x(field, x, font_size), y,
          FIND_CARET_W, font_size, find_caret_color)
      end

      # A field inside its box, scrolled to its caret, as the Serve and
      # Tracing fields are (plan 285 backlog, lane-lineedits): the text has
      # the box's width less the inset `text_x` is in from its left, taken
      # off both sides. Records the box as `region`, the text drawn as
      # `<region>.text` and the caret as `<region>.caret`, so a rule can
      # hold the last two inside the first. `marks: false` draws a field
      # without the keyboard as plain text in `color`, still scrolled, with
      # no selection or caret; `caret: false` keeps the selection.
      private def draw_boxed_line_edit(field : RaylibWidgets::LineEdit, region : String,
                                       box : {Int32, Int32, Int32, Int32}, text_x : Int32, text_y : Int32,
                                       font_size : Int32, caret : Bool = true, marks : Bool = true,
                                       color : Raylib::Color = Chrome.ink,
                                       band_y : Int32? = nil, band_h : Int32? = nil) : Nil
        bx, by, bw, bh = box
        width = bw - 2 * (text_x - bx)
        record_region(region, bx, by, bw, bh)
        shown = line_edit_shown(field, width, font_size)
        shown_w = measure_text(shown, font_size)
        record_region("#{region}.text", text_x, text_y, shown_w, font_size) if shown_w > 0
        unless marks
          draw_text(shown, text_x, text_y, font_size, color)
          return
        end
        draw_line_edit(field, text_x, text_y, font_size, band_y: band_y, band_h: band_h,
          caret: caret, width: width)
        return unless caret
        record_region("#{region}.caret", line_edit_caret_x(field, text_x, font_size), text_y,
          FIND_CARET_W, font_size)
      end

      # The caret's own room inside `width`: the two-pixel gap
      # `#line_edit_caret_x` puts before it, and the caret itself.
      LINE_EDIT_CARET_ROOM = 2 + FIND_CARET_W

      # Scrolls `field` to its caret within `width` and answers the part
      # of its text in view, for `#draw_line_edit` and for a caller that
      # draws the field without its editing marks.
      private def line_edit_shown(field : RaylibWidgets::LineEdit, width : Int32,
                                  font_size : Int32) : String
        field.scroll_to_caret(width - LINE_EDIT_CARET_ROOM) { |s| measure_text(s, font_size) }
        field.shown_text(width) { |s| measure_text(s, font_size) }
      end

      # The selection's left and right x over `shown`, the text drawn
      # from `x`, or nil when no selected character is in view. A
      # selection that runs out of the view is cut at its edge.
      private def line_edit_selection_x(field : RaylibWidgets::LineEdit, shown : String,
                                        x : Int32, font_size : Int32) : {Int32, Int32}?
        r = field.selection_range
        return unless r
        from = (r[0] - field.view_start).clamp(0, shown.size)
        to = (r[1] - field.view_start).clamp(0, shown.size)
        return unless to > from
        {x + measure_prefix(shown, from, font_size), x + measure_prefix(shown, to, font_size)}
      end

      # Where the caret sits, for a caller that needs it for something
      # other than drawing the caret -- the find field pushes its
      # placeholder past it (`#draw_find_field`).
      #
      # The caret sits in the two-pixel gap beside the boundary it marks:
      # *after* the preceding glyph when there is one, and *before* the
      # following glyph when there is not. The second half is why index
      # 0 is its own branch -- `prefix + 2` there is two pixels into the
      # first character rather than in front of it, and the caret draws
      # a black bar down the middle of it. That is precisely the failure
      # `#draw_find_field`'s placeholder comment records ("a placeholder
      # starting there put a black bar through its first letter"),
      # reached from the only direction that field could reach it before
      # #188 gave it a Home key.
      #
      # Two pixels left of the text inset is still inside every one of
      # the three boxes: find's border is at `PANEL_X` (4) with text at
      # 10, the rename row's at `TEXT_X` (10) with text at 14, and the
      # hex field's at its panel inset with text four past it.
      #
      # Measured from the field's `view_start`, which is 0 for every field
      # that never scrolls, so the caret of a scrolled field sits at the
      # left inset when it is at the first character in view.
      private def line_edit_caret_x(field : RaylibWidgets::LineEdit, x : Int32,
                                    font_size : Int32) : Int32
        start = field.view_start
        return x - FIND_CARET_W if field.caret <= start
        x + measure_text(field.text[start...field.caret], font_size) + 2
      end

      # `measure_text` of a prefix of the drawn text, short-circuited at
      # zero characters. Not defensiveness: `MeasureTextEx` on an empty
      # string is one more thing that would have to be true for the caret
      # to stay put at the left inset of an empty field, and it costs one
      # comparison to not depend on it.
      private def measure_prefix(shown : String, n : Int32, font_size : Int32) : Int32
        return 0 if n <= 0
        measure_text(shown[0, n], font_size)
      end

      # The left inset a popup row draws its label at. Was the literal
      # `6` inside `#draw_popup_entries`; named because that method now
      # subtracts it as well as adding it, and a padding that is added
      # in one expression and subtracted in another is exactly the pair
      # that drifts.
      MENU_LABEL_PAD = 6

      # The labels this frame's popups could not draw in full, in the
      # order they were drawn, untruncated (#342).
      #
      # Empty on every healthy frame, which is what lets `rules.cr` make
      # it an unconditional invariant rather than an opt-in expectation:
      # there is no per-scenario string to keep up to date, and a rules
      # file that says nothing about menus still fails if one spills.
      #
      # The *untruncated* label, because the truncated one is not the
      # evidence. `Export without attachm..` says a label was cut and
      # not which one somebody has to shorten, and a manifest that
      # carried only what reached the framebuffer is the manifest #200
      # already found could not see its own bug.
      #
      # A frame-level list rather than one per menu: two popups are
      # never up at once (they are four different modes), and a list
      # that named its menu would have to be keyed by something the
      # widget does not have -- a `PopupMenu` has no name, deliberately.
      # Cleared in `#draw`, beside `clear_drawn_regions`, for that same
      # reason: it is contributed by whichever pass in the frame drew a
      # popup, so a clear inside any one of them would discard another's
      # depending on draw order.
      #
      # Declared here with a default rather than in `app.cr`'s
      # `initialize`, on `app_attachments.cr`'s standing precedent:
      # Crystal accepts a declaration-with-default from any file
      # reopening the class, and this state belongs beside the loop that
      # fills it.
      @menu_overflow = [] of String

      private def draw_popup_menu(menu : RaylibWidgets::PopupMenu) : Nil
        bounds = menu.menu_bounds
        Raylib.draw_rectangle(bounds.x, bounds.y, bounds.w, bounds.h, Palette.background)
        draw_thin_outline(bounds.x, bounds.y, bounds.w, bounds.h, Chrome.border)
        draw_popup_entries(menu)
      end

      # The labels alone, without the box around them -- split out
      # because the settings panel draws one box for the form block and
      # the menu together, and would otherwise paint a second border
      # through the middle of itself.
      #
      # A non-clickable entry (`PopupMenu::Entry.heading` -- the spell
      # menu's `(no suggestions)`) is drawn in the border's grey rather than
      # black. That is the only thing distinguishing it from the rows
      # around it, because this menu gives an entry no chrome of its own
      # to withhold: every row is text on the panel's one background.
      # Without it a header would be indistinguishable from a verb that
      # happens to do nothing when clicked.
      #
      # ## Labels are truncated here, and the ones that had to be are
      # reported (#342)
      #
      # This method used to draw `entry.label` whole at a fixed inset,
      # with nothing anywhere asking whether it fitted. A label wider
      # than the menu drew the rest of itself onto whatever was behind
      # the menu, *outside its own bordered box* -- and the render suite
      # could not see it, because all three popups are drawn inside
      # regions that were already licensed to hold ink (the File menu
      # declared none, so its ink counted as `tree`'s; it now declares
      # `menu`, but a spill into the tree pane beside it still passes),
      # so "nothing is drawn outside the declared regions"
      # was satisfied just as well by the spill as by a label that fits.
      # ADR-0037's own spelling of a menu row, "Export without
      # attachments...", measured 196px against a 160px menu and put
      # 36px of itself on the tree pane; the golden recorded it and 267
      # scenarios passed.
      #
      # Both halves below are the fix, and neither is sufficient alone:
      #
      #   * **`Footer.truncate` against `menu.width`** is what makes the
      #     failure visible instead of invisible. A shortened
      #     `Export without attachm..` is a bad row; a row painted over
      #     the pane behind it is a bug nobody can localise. It is one
      #     place for all four consumers -- File menu, context menu,
      #     spell menu, settings strip -- each of which built its
      #     `PopupMenu` with a different width, so the widget is asked
      #     rather than a constant restated. Nothing shipped today is
      #     shortened by it.
      #
      #   * **`@menu_overflow`** is what makes it *fail*. Truncating and
      #     saying nothing is #200's bug exactly -- a string whose whole
      #     job is to be read, silently shortened, with the golden of it
      #     looking perfectly plausible -- and #200's answer is the one
      #     taken here: record what was drawn *and* the fact that it
      #     could not be drawn in full, so something structural can see
      #     the difference. `rules.cr` fails any frame with a non-empty
      #     `menu_overflow`, unconditionally and with no rules file
      #     opting in, on #205's argument: a scenario that has to
      #     remember to ask is a scenario the next one inherits not
      #     asking from.
      #
      # The inset is 6px on the left and the box's own 1px border on the
      # right, which is the measured constraint rather than a symmetric
      # one: the thing that went wrong was ink *past the border*, and a
      # 6px right margin would shorten the label that ships today for a
      # reason nobody has. 22 characters is what 160px holds; the number
      # is not written down anywhere here on purpose, because it is a
      # property of the font and the width and this measures both.
      private def draw_popup_entries(menu : RaylibWidgets::PopupMenu) : Nil
        menu.entries.each_with_index do |entry, i|
          b = menu.bounds_for(i)
          # The keyboard highlight, in the fill every keyboard-driven list
          # here uses for its selected row, inset 1px so it never paints
          # over the box's border on the first or last row.
          Raylib.draw_rectangle(b.x + 1, b.y + 1, b.w - 2, b.h - 2, HIGHLIGHT) if i == menu.highlighted
          colour = entry.clickable ? Chrome.ink : Chrome.text
          draw_popup_label(menu, b, entry, colour)
        end
      end
    end
  end
end
