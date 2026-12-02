require "./regions"
require "./thin_lines"

module Burl
  module UI
    # **Where the frame's named rectangles come from** (ADR-0024 §1,
    # ticket #140).
    #
    # This used to live inside `#write_manifest` as a closure that wrote
    # JSON as it went, and that was the right shape while regions were
    # only ever read by the render harness. They are not any more:
    # ADR-0024 binds decoration to these names, so the list is needed on
    # every frame of an ordinary run, and `app_manifest.cr` says of itself
    # that it is "purely render-harness plumbing, not app behaviour".
    # Regions stopped being that. Hence a file of their own.
    #
    # **The one thing to keep straight is *when* a rectangle is known**,
    # because the two halves below answer it differently:
    #
    #   - **Layout regions** are derived from retained state
    #     (`@tree_pane_width`, `@body_pane_x`, the current mode) and can
    #     be recomputed at any time, including after `Raylib.close_window`
    #     -- which is exactly what `ui.cr:317` does.
    #   - **Drawn regions** are locals inside a draw routine and exist
    #     only while it runs. The caret's rectangle is computed from
    #     caret arithmetic in the body's row loop; the footer's zones are
    #     computed from `MeasureText` on strings that were themselves
    #     truncated to fit. Neither can be recovered afterwards, so they
    #     are *recorded* as they are drawn.
    #
    # The second half is not a new contract, it is an existing one
    # extended. `draw_footer` already records `@footer_file_text` -- the
    # truncated string it actually drew, not the one it was asked for --
    # so that the manifest cannot disagree with the pixels about what the
    # footer *says*. `@drawn_regions` is the same promise about where
    # things *are*.
    class App
      # Rectangles recorded by the draw pass for the current frame.
      #
      # Cleared at the top of `#draw` and appended to as things are
      # painted, on the `@drawn_rows` idiom. Survives the last frame the
      # way `@drawn_rows` does, which is what lets `#write_manifest` run
      # after the window has closed.
      @drawn_regions : Array(Regions::Region) = [] of Regions::Region

      # Record a rectangle under a promised name.
      #
      # Takes the name as a plain `String` rather than an enum because
      # the namespace has to tolerate a name this build does not know
      # (ADR-0024 §1) on the *reading* side; making the writing side an
      # enum and the reading side a string would be two vocabularies
      # again, which is the thing §1 is against.
      def record_region(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        return if @drawing_drag_copy
        @drawn_regions << Regions::Region.new(name, x, y, w, h)
        # An edge the file binds a shader to is painted here, where its
        # rule was just filled (`app_edge_band.cr`), and the band it
        # painted is declared beside the rule it covers.
        if band = paint_edge(name, x, y, w, h)
          @drawn_regions << Regions::Region.new(name, band[0], band[1], band[2], band[3])
        end
      end

      # Record a `#draw_thin_outline` ring under one name, as the four
      # rectangles it actually fills.
      #
      # A ring is not one rectangle. Its bounding box is the whole panel
      # inset by a pixel, which is smaller than the `panel.<mode>` region
      # around it, so recording that box would make `Regions.innermost`
      # answer the border for every point inside the panel and Decorate
      # mode could never reach the panel itself (#250, ADR-0024 §10).
      # So a border is a set-valued name, one rectangle per edge, and the
      # rectangles come from `ThinLines.each_outline_rect`, the one copy
      # `#draw_thin_outline` fills from too -- so what is recorded is what
      # is drawn, by construction rather than by keeping two copies alike.
      #
      # A floating panel's ground is painted here first, inside the ring
      # (`app_ground.cr`). Every panel has filled itself and drawn its
      # border by now and draws its text after, so this is the one point
      # each passes between the two. It goes before the records because a
      # record paints the border's band, which sits over the ground.
      def record_thin_outline(name : String, x : Int32, y : Int32, w : Int32, h : Int32) : Nil
        paint_panel_ground(name, x, y, w, h)
        ThinLines.each_outline_rect(x, y, w, h) do |rx, ry, rw, rh|
          record_region(name, rx, ry, rw, rh)
        end
      end

      # A `#draw_hrule` as a region: the same rectangle, and nothing when
      # the rule has no width, because then nothing was drawn.
      def record_hrule(name : String, x : Int32, y : Int32, w : Int32) : Nil
        return unless r = ThinLines.hrule_rect(x, y, w)
        record_region(name, r[0], r[1], r[2], r[3])
      end

      # A `#draw_vrule` as a region: the column at `x - 1` it fills, and
      # nothing when the rule has no height.
      def record_vrule(name : String, x : Int32, y : Int32, h : Int32) : Nil
        return unless r = ThinLines.vrule_rect(x, y, h)
        record_region(name, r[0], r[1], r[2], r[3])
      end

      def clear_drawn_regions : Nil
        snapshot_composition_regions! # RV4's outlines, before this frame's go
        @drawn_regions.clear
        @drawn_grounds.clear
        @drawn_bind_paints = nil
      end

      # Every named rectangle this frame is allowed to have drawn into.
      #
      # The "no ink outside" rule in `rules.cr` tests against the union of
      # these rather than one panel, because D4 made the window genuinely
      # multi-pane. A new pane that forgets to declare itself here fails
      # that rule, which is the intended pressure: regions are a claim
      # about the layout, and the pixels are what audits the claim.
      #
      # **Promoting a sub-region does not weaken that rule**, which is
      # worth stating because it is the obvious worry about #140. Every
      # name added here sits *inside* a pane that was already declared --
      # a caret inside `body`, a zone inside `footer` -- so the union is
      # unchanged and the stray-ink check is exactly as tight as it was.
      # A region that genuinely enlarged the union would be a different
      # matter, and there is not one.
      def frame_regions : Array(Regions::Region)
        (@drawn_layout_regions || layout_regions) + @drawn_regions
      end

      # How many of `#frame_regions`' leading entries are layout regions.
      # The rest are recorded where they paint, so only they can say
      # whether a covering panel painted after them; `rules.cr`'s
      # `#coverings` reads this to tell the two apart.
      def frame_layout_region_count : Int32
        (@drawn_layout_regions || layout_regions).size
      end

      # The eight ADR-0013 declared, moved here verbatim from
      # `#write_manifest` and deliberately not renamed or reordered:
      # they are asserted by the render corpus's rules, and they are the
      # names ticket #140 promises hardest, having been public in all but
      # name for a year.
      private def layout_regions : Array(Regions::Region)
        out = [] of Regions::Region
        emit = ->(name : String, x : Int32, y : Int32, w : Int32, h : Int32) do
          out << Regions::Region.new(name, x, y, w, h)
          nil
        end

        # `content_h`, not `@window_h`, for all three of these: the footer
        # took the bottom `FOOTER_H` pixels, and a region still claiming
        # them would let a pane draw over the footer with the "no ink
        # outside" rule none the wiser -- which is the one rule that would
        # otherwise have caught it.
        each_host_surface_region(HostSurface::Id::TreePane) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        # Two pixels wide for a one-pixel line: `draw_line(380, ...)`
        # actually rasterises at x=379 here, and which side of the
        # coordinate a thin line lands on is a GL/driver detail rather
        # than something raylib pins down. Spanning both keeps the
        # "divider is drawn" rule meaningful (it still fails outright if
        # the line disappears) without asserting a rasterisation
        # convention we do not control. Measured, not assumed.
        #
        # #329 pinned the convention: the divider is `App#draw_vrule`
        # now, which is a filled rectangle at x-1 on every driver, so
        # the column is no longer anybody's opinion. This stays two wide
        # anyway. The measurement above is what `#draw_vrule` chose its
        # offset *from*, so narrowing this to match it would turn the
        # one independent record of where the line actually lands into a
        # restatement of the code it is meant to check.
        each_host_surface_region(HostSurface::Id::Divider) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        # The footer bar, declared unconditionally -- it is drawn on every
        # frame in every mode, which is exactly what makes it assertable
        # (see the ink rule in rules.cr).
        # Since #571 slice 2 the surface declares it, over the same
        # `#footer_rect` its draw is handed.
        each_kit_surface_region(footer_surface, footer_rect) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        # Declared whenever a note is selected, not only while the body
        # has the caret -- `app_draw.cr` draws the body pane on exactly
        # the same condition, and these two are one decision written
        # twice: ink outside a declared region fails every scenario at
        # once.
        #
        # ...and the pane's third state (#495, ADR-0041 §2): a held
        # reference draws in the same rectangle and is declared as
        # `body.results`, *instead of* `body`, on the predicate that gates
        # the draw. Not `body` as well, because the rules keyed to that
        # name assert an editor (`body_lines` off a buffer, `EditBody`
        # declares one) and there is none on these frames; the tree
        # still holds a selection underneath, and its buffer is loaded,
        # but nothing draws it while the reference is shown.
        each_host_surface_region(HostSurface::Id::BodyPane) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        # The CONTEXT column, declared unconditionally for the same reason
        # the footer above is: it is chrome, drawn in every mode and with
        # or without a selected note (`App#draw_context_pane` degrades to
        # a header and an empty row, it does not disappear), which is
        # exactly what makes it assertable. One pixel wider than the
        # column on its left edge, for the vertical rule the same way the
        # divider's own region allows for it: which side of the coordinate
        # a thin line rasterises on is a GL/driver detail, not something
        # raylib pins down.
        each_host_surface_region(HostSurface::Id::ContextPane) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        # The tree tooltip's box, only while one is showing (plan 285, BUG
        # TOOLTIP). A long title's box crosses the strip between the tree
        # and the body, which no pane's region covers.
        each_host_surface_region(HostSurface::Id::TreeTooltip) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        if frame_view_drawn?
          fx, fy, fw, fh = frame_view_rect
          emit.call("frame_view", fx, fy, fw, fh)
        end
        # The empty state's right-hand placeholder
        # (`app_empty_state.cr`), which occupies the rectangle the body
        # pane would have if there were a note to select.
        #
        # A region of its own rather than "body" declared more often: the
        # rules keyed to that name are about a text editor (they assert
        # `body_lines > 0`), and there is no editor here to report a line
        # from. Its presence is also what tells `rules.cr` that a frame
        # with zero rows is a deliberate empty state rather than a tree
        # that failed to draw -- see the invariant it gates there.
        #
        # `@mode != Mode::Find`, matching `#draw`'s own guard on
        # `#draw_empty_state`: a zero-note database can still have Find
        # open, and that frame's outline column belongs to the find panel,
        # not this placeholder -- declaring the region without drawing
        # into it (or the reverse) is exactly the "manifest disagrees with
        # the pixels" case this whole idea exists to prevent.
        #
        # `Mode::Tasks` (#180) joins that guard rather than getting one of
        # its own: it replaces the same column on the same terms, and a
        # zero-note database can have the task list open (nothing stops
        # Ctrl+T) exactly as it can have Find open. `#draw`'s own
        # `if/elsif/else` already makes this true on the pixel side; this
        # is the same one decision written on the manifest side.
        #
        # `Mode::Dictionary` (#252) joins it on the same terms again, and
        # its version of "can happen" is the least contrived of the
        # three: nothing ties `notes` to `dictionary`, `Notes#delete`
        # does not touch a word, so a file emptied of notes keeps every
        # word it learned.
        if empty_tree? && @mode != Mode::Find && @mode != Mode::Tasks &&
           @mode != Mode::Dictionary
          ex, ey, ew, eh = empty_state_bounds
          emit.call("empty_state", ex, ey, ew, eh)
        end
        # The "Open database" browser is the first thing burl draws that
        # is neither the tree pane nor the body pane: a modal panel
        # centred over both, crossing the divider and the gap beside it,
        # which belongs to no region. It gets its own, computed from the
        # same `file_browser_bounds` `#draw_file_browser` paints, plus a
        # pixel of slack on each side for the panel's own 1px border --
        # which side of a coordinate a thin line lands on is a
        # rasterisation detail, the same one the divider region above
        # already allows for.
        # **Order is load-bearing in every panel block below**: each emits
        # `panel.<mode>` and then `panel`, the same rectangle twice. Decorate
        # mode resolves a point with `Regions.innermost`, which replaces its
        # best only on a strictly smaller area (`r.area < best.area`), so on
        # an equal-area tie the EARLIER region wins. Emitting `panel` first
        # would hand every point in every panel to the general name, silently:
        # nothing here or in the render rules would change colour.
        # Since #571 slice 3 every floating panel declares its own two
        # regions through the kit (`#open_kit_panel`, `app_kit.cr`), from
        # the same rectangle its overlay label reads, so a panel cannot
        # have one without the other (ADR-0048, #514). One call where the
        # eleven `if @mode == ...` blocks stood: the modes are mutually
        # exclusive and those blocks were contiguous, so at most one ever
        # fired and the emit order is unchanged. The order inside a panel
        # -- `panel.<name>` first, then `panel` -- is still load-bearing,
        # for the `Regions.innermost` tie-break above, and it is
        # `RaylibCompose::Panel#each_region`'s. The per-panel history that
        # stood here -- why the file browser crosses both panes, why the
        # line-conflict resolver is anchored under its mark (#338), why
        # the merge preview's region existed while its overlay did not
        # (#514) -- moved beside each panel's bounds in `app_kit.cr`
        # (`#host_panel_bounds`), which is what these blocks were reading.
        if panel = open_kit_panel
          each_kit_panel_region(panel) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        end
        # The shader-trust offer's strip (ADR-0023 §5, ticket #124),
        # declared on exactly the condition `#draw_shader_offer` paints on
        # -- the same "declaring the region without drawing into it (or
        # the reverse) is the manifest disagreeing with the pixels" rule
        # the empty state's region above follows.
        #
        # Unlike every other conditional region here, this one is not
        # conditional on a *mode*: the offer is a property of the file
        # that is open, and it is up in whichever mode the user happens to
        # be in. It is also the one region that no pane overlaps, because
        # the panes' own regions stop at `#content_h` and this begins
        # there.
        #
        # Since #571 slice 3 the strip is a kit Surface and declares its
        # own two regions (`HostSurface#each_region`) over the rectangle its
        # draw is handed; the condition is unchanged.
        if shader_offer_visible?
          each_host_surface_region(HostSurface::Id::ShaderOffer) { |name, x, y, w, h| emit.call(name, x, y, w, h) }
        end
        # The search drawer (#496), declared on the predicate
        # `#draw_search_drawer` paints on and `#content_h` subtracts on.
        # Two rectangles: `drawer` is the strip the reflow reserves, and
        # `drawer.search` is the `Find` field inside it -- the one control
        # that takes keystrokes. The kind toggles and the `in:` row are
        # rows of the strip and get no name of their own, on note 81
        # §11.10's rule that rows are not bindable.
        if search_drawer_open?
          dx, dy, dw, dh = search_drawer_bounds
          emit.call("drawer", dx, dy, dw, dh)
          fx, fy, fw, fh = search_field_bounds
          emit.call("drawer.search", fx, fy, fw, fh)
          # The filter controls that take keystrokes (#507): each
          # group's `+ filter` button, or the field standing where one
          # of them was. The chips, `Save as view...` and the `x`es are
          # rows of the strip on the same rule as the toggles.
          #
          # **One name, N rectangles -- because a region name is a set.**
          # AC 3 gives every group row its own `+ filter`, and they are
          # N instances of one control rather than N controls, so a
          # shader bound to `drawer.filter` should decorate every one of
          # them, once per rectangle with that rectangle's own
          # `resolution`. This module's own docs make that generalisation
          # for `body.caret` (multi-cursor), `notes.icon` (tree rows) and
          # #147's wrapped text runs, and say a pane is simply the case
          # where the set has one member. This is the fourth case, and
          # the generalisation was made once so it would not be met again.
          #
          # An earlier draft of this emitted exactly one rectangle,
          # chosen by the retained group index, and that was **reasoning
          # from the test back to the design**: the `.rules` `region`
          # directive then matched only a name's first rectangle, which was a
          # limitation of that directive and said nothing about what the
          # region system permits. (#250 fixed the directive: it now
          # asserts every rectangle, in emission order.) The cost of getting it backwards was
          # not a failed assertion -- it was a shader decorating
          # whichever row happened to be last used, moving as retained
          # state moved. Group 0 is emitted first, so the emission order is
          # stable and the directive's Nth line always means group N.
          if @search_query.groups.empty?
            bx, by, bw, bh = search_filter_bounds
            emit.call("drawer.filter", bx, by, bw, bh)
          else
            @search_query.groups.each_index do |index|
              bx, by, bw, bh = search_group_filter_bounds(index)
              emit.call("drawer.filter", bx, by, bw, bh)
            end
          end
          # The completion floats over the panes, so its ink needs a
          # rectangle of its own; declared only while it is drawn.
          if picker = search_picker_bounds
            px, py, pw, ph = picker
            emit.call("drawer.picker", px, py, pw, ph)
          end
        end
        # The CONTEXT column's sections (#492), computed in
        # `app_context_pane.cr` where the column's geometry lives rather
        # than restated here -- a rectangle in this file would be a
        # second guess at `#context_backlinks_top`'s chain, and the two
        # would disagree the first time a section changed height.
        #
        # They are layout regions in this file's sense: pure functions of
        # retained state, recomputable after `Raylib.close_window`, which
        # is why they belong on this side of the split rather than in
        # `@drawn_regions`.
        #
        # They also need no edit in `app_manifest.cr`, which is what #140
        # bought: `#frame_regions` is what the manifest writes and it
        # reads this method, so a section named here is in the manifest
        # and assertable from a `.rules` file without a second edit.
        out.concat(context_section_regions)

        out
      end
    end
  end
end
