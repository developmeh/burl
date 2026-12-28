module Burl
  module UI
    # **The target-id namespace** (ADR-0024 §1, ticket #140).
    #
    # ADR-0013 gave the render manifest a list of named rectangles so the
    # render rules could assert "nothing was drawn outside these". ADR-0024
    # makes those same names the thing a *decoration* binds to, which turns
    # them from test vocabulary into a compatibility surface: renaming one
    # was a two-file edit yesterday and breaks every decorated notebook
    # from here on.
    #
    # Its own raylib-free module on the `icon_picker.cr` / `link_picker.cr`
    # precedent, and for the reason those state: `checks.burl-ui-spec` runs
    # `crystal spec` with no raylib-cr vendored, no GPU and no display, so
    # everything here is covered by ordinary specs. That matters more than
    # usual for this file, because ADR-0024 §9 records that the *pixel*
    # side of the shader path ships with no golden coverage by explicit
    # decision. The model side is what there is.
    #
    # ## Why a region can be several rectangles
    #
    # Every region ADR-0013 declared was one name and one rectangle: eight
    # panes, eight rects. The caret is not, and it is the reason this is a
    # `Set`-shaped idea rather than a `Hash(String, Region)`.
    #
    # burl has multi-cursor -- Ctrl+click drops an additional caret, and
    # each draws its own rectangle (`app_body.cr:1511`). So `body.caret`
    # names N rectangles, and a shader bound to it draws once per
    # rectangle, with identical uniforms but for `resolution`, which is
    # always the rectangle's own.
    #
    # That generalisation is worth making once rather than meeting three
    # times, because two other cases are already here:
    #
    #   - **the tree's rows.** One binding in `notes.icon`, N rows on
    #     screen. `#draw_queued_icons` already groups and flushes exactly
    #     this way -- the shipped feature is a set-of-rectangles binding
    #     that nobody had called one.
    #   - **#147's text runs**, where a decorated run that wraps across
    #     lines is one span and several rectangles.
    #
    # A pane is simply the case where the set has one member.
    module Regions
      # One named rectangle from one frame.
      #
      # `name` is not unique within a frame -- see the module docs. Code
      # that wants "the region called x" almost always wants *all* of
      # them, which is why there is no `find_by_name` here returning one.
      record Region,
        name : String,
        x : Int32,
        y : Int32,
        w : Int32,
        h : Int32 do
        def contains?(px : Int32, py : Int32) : Bool
          px >= x && px < x + w && py >= y && py < y + h
        end

        # Used to resolve overlaps -- see `.innermost`. `Int64` because a
        # full-window region on a large display overflows `Int32` when
        # multiplied out, which is exactly the region that would win every
        # comparison if it silently went negative.
        def area : Int64
          w.to_i64 * h.to_i64
        end
      end

      # **The names this build promises**, which ticket #140 exists to
      # state out loud.
      #
      # Grouped by the surface they belong to and spelled with a dot for
      # containment: `footer` is the bar, `footer.file` is the zone inside
      # it. The dot is not decoration -- it is the structure the layout
      # genuinely has, it makes `.innermost` readable, and it leaves room
      # for a later feature to address `footer.*` as a group without a
      # second convention being invented for it.
      #
      # The first eight are ADR-0013's, unchanged and un-renamed. That is
      # deliberate: they are already asserted by the render corpus's own
      # rules, and a rename here would be the exact compatibility break
      # this list is written to prevent. (Deliberately no count -- the
      # corpus grows, and "the rules assert them" is what makes a rename
      # a break at any size.)
      # **A name is only promised if something draws into it.** Three
      # candidates were dropped on exactly that rule while #140 was being
      # built, and they are recorded here because the next person to ask
      # "why is there no `tree.scrollbar`?" deserves the answer without
      # having to re-derive it:
      #
      #   - **`tree.scrollbar`.** The tree drew no scrollbar, and so the name
      #     was held back, until plan 285 SLICE TREEBAR drew one (2026-11-18)
      #     and added it in that edit, as the last paragraph below says.
      #     (`body.scrollbar` was the other half of this bullet until plan
      #     285 drew the note's bar, 2026-10-15; it is promised above.)
      #   - **`divider.grab`.** The splitter's 4px `hit_tolerance` is a
      #     hit test, not a drawing; only the 1px line is painted, and
      #     `divider` already names that. Worse, the grab area reaches
      #     past the tree pane's right edge into the gap between panes,
      #     which belongs to no region -- so declaring it would widen the
      #     "no ink outside" union into territory nothing is allowed to
      #     draw in, weakening the one rule that catches a pane escaping
      #     its bounds.
      #
      # None of the three is unpromisable forever. If burl grows a
      # visible scrollbar, the name is added in the edit that draws it,
      # which is §1's additive path working as intended.
      #
      # ## The CONTEXT column's sections (#492, note 81 §11 item 10)
      #
      # Note 81 names eleven region ids for the sectioned CONTEXT pane
      # and the search surfaces beside it. **Seven of them are here and
      # the rest are in `RESERVED` below**, and the rule above is the
      # whole reason: nothing in this build draws a search reference, a
      # filter surface, a query drawer or a results body, so promising
      # those would be promising a target that can never have pixels --
      # the same "manifest disagrees with the pixels" failure
      # `divider.grab` was dropped to avoid, and the one thing this list
      # exists to prevent.
      #
      # **Rows are not bindable.** A section's row area is one rectangle,
      # deliberately: N backlinks are N rows of one region, not N
      # regions, so a binding survives the list changing length. That is
      # the same call `notes.icon` already ships -- one binding, N rows
      # on screen -- and the module docs above argue it at length.
      #
      # The seven below are ordered as the column draws them, top to
      # bottom, which is also the order `#context_section_regions`
      # emits them in.
      #
      # ## The overlays, promoted by a measurement (#507 AC 13)
      #
      # The eight names from `settings_panel` down (`panel.settings` and its
      # siblings since the rename below) are panels this build
      # draws, with positions, on real frames -- which is the rule above
      # satisfied all along rather than a relaxation of it. They sat in
      # `ui/region-promise-check.sh`'s exemption table instead, found
      # once by the person who wrote that script, and #502 was going to
      # get to them. `ui/region-drawn-check.sh` is what forced the issue:
      # once "is this drawn" is answered off the render manifests, an
      # exemption for a rectangle that is demonstrably on the screen is
      # not a to-do, it is the check declining to do its job.
      #
      # Decided here rather than escalated because `ShaderFeature` is
      # dormant -- promoting a name removes a latent silent no-op (an
      # unknown target id draws the default, ADR-0024 §1) and adds no
      # behaviour anybody can see today.
      #
      # **`help_panel` (now `panel.help`) was the ninth and is promoted here
      # (#474).** This
      # file used to say it stayed in the grep's exemption table "until a
      # scenario draws it", which was the right rule and named the right
      # condition; `help-over-markdown-note` is that scenario, so the
      # condition is met and the line is gone. With it the grep's table
      # is **empty** -- it could only ever shrink, and it has.
      #
      # It was a coverage gap rather than a naming one, and the coverage
      # is what closed it: the panel had no frame, so Paul met #474's
      # draw-order defect before any check did.
      #
      # One name was still not among them, and it was the same shape one
      # ticket over. **Closed 2026-11-25** (plan 186 slice 9):
      # `dm5c-preview-untrusted` opens the run-time paths with
      # `shader-feature-untrusted`, the offer strip draws, and
      # `region-drawn-check.sh`'s table is empty. What follows is the
      # reasoning as it stood:
      #
      #   - `panel.shader_offer` was promised and drawn by no scenario, and the
      #     reason is **`ShaderFeature::ENABLED` being `false`** -- so
      #     `ShaderInventory.by_name` answers empty for any database at
      #     all, an empty source set digests to nil, and
      #     `#shader_offer_visible?` cannot be true in a built binary
      #     whatever is opened. This file used to say "no fixture carries
      #     a `.burl` with a shader in it", which is true, is not the
      #     binding constraint, and is exactly #516: a ticket scoped,
      #     assigned and worked to add a fixture that could not have
      #     helped. It is the single entry in `region-drawn-check.sh`'s
      #     table, and the eventual fix is flipping `ENABLED` and then a
      #     scenario -- never a longer table.
      #
      # ## The panels are `panel.<mode>`, and `panel` is every panel at once
      #
      # Renamed from their bare names (`settings_panel`, `help_panel`,
      # `shader_offer` ...) by ADR-0024 §10 while no binding existed,
      # because after the first binding a rename breaks every notebook
      # decorated against the old name. `panel` itself is a real region
      # with the same rectangle as whichever panel is up, emitted *after*
      # `panel.<mode>` so the specific name wins `.innermost`'s area tie:
      # binding `panel` decorates every panel, and it is also what the
      # parent rule in `regions_spec.cr` asks of a dotted name. The two
      # offer strips have no mode and take the prefix anyway -- they are
      # decoratable panels like the rest (Paul, 2026-09-25).
      #
      # ## Naming a region is a commitment to photograph it
      #
      # Worth stating where a name is added rather than where a check
      # refuses, because the cost is taken here and collected two
      # recordings later.
      #
      # `PROMISED` is not bookkeeping. A promised region no frame draws
      # is **a region no golden asserts**, so `region-drawn-check` fails
      # it -- and the escape routes are narrower than they look.
      # `RESERVED` is for a name nothing *emits*; the moment a
      # `filter_row("context.filters.case", ...)` exists, the name is
      # emitted and `region-promise-check` refuses to see it reserved.
      # The table above is for a name no scenario *can* draw.
      #
      # So a per-row id, which #492's naming depth asks for, is also a
      # per-row scenario. #560 met this: two fields whose frames had been
      # ruled not worth their goldens got them anyway, because the rows
      # had already been given ids. Decide the id and the frame together.
      #
      # And a correction worth keeping, because it was very nearly
      # written into this file as fact: `file_menu`, `context_menu`,
      # `view_menu`, `section_menu` and `spell_menu` are **not** regions
      # and do not belong here. They are `App#modal_overlay`'s labels for
      # what covers the frame, reported under the manifest's `overlay`
      # key so the rules can reason about occlusion. A first pass that
      # grepped every `"name"` in a manifest read them as drawn regions
      # -- along with an image called `nowhere.png`. Scope the read to
      # the `regions` array; a key name is not a schema.
      #
      # `menu` is the one region a menu does declare: the File menu's own
      # box, so the chord column it widens to while Alt is held (plan 285)
      # is declared rather than borrowed from `tree`. It is flat because a
      # dotted name needs a promised parent, and `file_menu` stays the
      # overlay label above.
      #
      # **The overlap the other way is deliberate.** The five menus above
      # are overlay labels and never regions, but every *panel* is both:
      # each `panel.<mode>` that `App#modal_overlay` reports is also a
      # region under the identical string, so a `.rules` line and a
      # failure naming `panel.settings` mean one box. That equality is
      # enforced, not hoped for: `ui/region-drawn-check.sh` fails a frame
      # whose overlay label differs from the panel region it draws ("names
      # its overlay ... Two covering panels in one frame, or the wrong one
      # named"). So a name under the `overlay` key is not *necessarily* a
      # non-region; it is one exactly when it is a menu.
      PROMISED = %w[
        tree
        tree.views
        tree.rename_field
        tree.rename_field.text
        tree.rename_field.caret
        tree.find_field
        tree.find_field.text
        tree.find_field.caret
        tree.guidance_mark
        tree.drag_copy
        tree.tooltip
        tree.scrollbar
        body
        body.caret
        body.conflict_card
        body.conflict_choice
        body.author_card
        body.author_card.border
        body.line_hover
        body.remark_mark
        body.remark_triangle
        body.remark_count
        body.conflict_notice
        body.conflict_notice_arrow
        body.line_merge
        body.history_band
        body.remark_plus
        body.remark_line
        body.remark_card
        body.remark_add
        body.remark_editor
        body.remark_caret
        body.remark_add_button
        body.remark_cancel_button
        body.remark_hint
        body.remark_remove
        body.remark_undo
        body.seen_tint
        body.seen_removed
        body.seen_change
        body.asked_tint
        body.question_link
        body.recipe_run
        body.recipe_fix
        body.results
        body.updates
        body.updates.tab
        body.updates.filter
        body.updates.remarks_filter
        body.updates.row
        body.updates.further
        body.updates.turn_on
        body.updates.count
        body.updates.clear_all
        body.updates.undo
        body.updates.menu
        body.updates.picker
        body.updates.convert_strip
        body.updates.convert_open
        body.updates.sort_time
        body.updates.sort_who
        body.updates_back
        body.to_accept
        body.to_accept.row
        body.to_accept.not_now
        body.to_accept.show
        body.to_accept.accept
        body.to_accept.band
        body.path
        body.note_find
        body.note_find.field
        body.note_find.field.text
        body.note_find.field.caret
        body.guidance
        body.guidance.below
        body.guidance.error
        body.guidance.scrollbar
        body.scrollbar
        body.empty_recent
        body.empty_recent.tip
        body.get_button
        body.get_type
        body.get_disc
        body.get_disc.list
        body.get_disc.row
        body.get_disc.tag
        body.get_disc.get
        body.get_disc.look_again
        body.get_disc.status
        body.get_disc.status_room
        body.get_disc.bar
        get_offer
        get_offer.button
        context
        context.rule
        context.header_rule
        context.switch
        context.history
        context.history.under
        context.searches
        context.filters
        context.filters.query
        context.filters.query.field
        context.filters.query.field.text
        context.filters.query.field.caret
        context.filters.kinds
        context.filters.chips
        context.filters.scope
        context.filters.case
        context.filters.lines
        context.filters.archived
        context.guidance
        context.backlinks
        context.attachments
        context.links_out
        context.annotations
        context.annotations.toggle
        context.annotations.remove
        context.annotations.undo
        context.citations
        context.reflow
        context.extension
        context.todo
        context.todo.priority
        context.todo.field
        context.todo.pairs_field
        context.todo.pairs_field.text
        context.todo.pairs_field.caret
        context.tasks
        context.calls
        context.used_by
        context.fence_calls
        divider
        footer
        footer.rule
        footer.menu
        footer.file
        footer.save
        footer.chips
        footer.changes
        footer.bell
        footer.conflicts
        footer.sync
        footer.proposals
        footer.kept-open
        footer.kept-not-now
        footer.mode
        menu
        drawer
        drawer.search
        drawer.search.field
        drawer.search.field.text
        drawer.search.field.caret
        drawer.filter
        drawer.picker
        empty_state
        frame_view
        panel
        panel.help
        panel.help.border
        panel.file_browser
        panel.file_browser.border
        panel.file_browser.base_field
        panel.file_browser.base_field.text
        panel.file_browser.base_field.caret
        panel.file_browser.name_field
        panel.file_browser.name_field.text
        panel.file_browser.name_field.caret
        panel.shader_offer
        panel.guidance_offer
        panel.leave
        panel.settings
        panel.settings.border
        panel.settings.changes_row
        panel.settings.identity_row
        panel.settings.identity_pin_row
        panel.settings.identity_bang_this
        panel.settings.identity_bang_others
        panel.settings.identity_bang_popup
        panel.key_bindings
        panel.key_bindings.border
        panel.key_bindings.filter
        panel.settings.machines_row
        panel.theme_editor
        panel.theme_editor.border
        panel.theme_editor.hex_field
        panel.theme_editor.hex_field.text
        panel.theme_editor.hex_field.caret
        panel.conflicts
        panel.conflicts.border
        panel.proposals
        panel.proposals.border
        panel.proposals.name_field
        panel.proposals.name_field.text
        panel.proposals.name_field.caret
        panel.merge_editor
        panel.merge_editor.border
        panel.merge_preview
        panel.merge_preview.border
        panel.merge_preview.buttons
        panel.merge_preview.line
        panel.merge_preview.more
        panel.merge_preview.outside
        panel.merge_preview.trusted
        panel.serve
        panel.serve.border
        panel.serve.field
        panel.serve.caret
        panel.serve.selection
        panel.serve.field_text
        panel.serve.web-server
        panel.serve.send_line
        panel.serve.disc
        panel.serve.disc.list
        panel.serve.disc.row
        panel.serve.disc.tag
        panel.serve.disc.look_again
        panel.serve.disc.status
        panel.serve.disc.status_room
        panel.serve.disc.bar
        panel.serve.disc.get
        panel.serve.get_type
        panel.serve.get_address
        panel.serve.pair-request
        panel.serve.pair-request.rows
        panel.serve.pair-request.passphrase
        panel.serve.pair-word
        panel.serve.pair-word.text
        panel.serve.pair-word.caret
        panel.serve.pair-continue
        panel.serve.pair-stopped
        panel.serve.paired
        panel.import_pick
        panel.import_pick.border
        panel.svg_offer
        panel.svg_offer.border
        panel.puml_view
        panel.puml_view.border
        panel.held_forks
        panel.held_forks.border
        panel.held_forks.question
        panel.tracing
        panel.tracing.border
        panel.tracing.field
        panel.tracing.caret
        panel.tracing.field_text
        panel.identity
        panel.identity.border
        panel.identity.field
        panel.identity.caret
        panel.identity.home_words
        panel.identity.machine
        panel.identity.alias
        panel.identity.alias_none
        panel.identity.chip
        panel.identity.candidate
        panel.identity.more
        panel.identity.revoke_box
        panel.identity.revoke_button
        panel.identity.home_ended
        panel.identity.link_off
        panel.identity.copy_key
        panel.identity.alias_tick
        panel.identity.person
        panel.identity.person_button
        panel.identity.people_none
        panel.identity.since
        panel.identity.add_person
        panel.identity.trust_box
        panel.identity.trust_paste
        panel.identity.trust_name
        panel.identity.trust_words
        panel.identity.pair_code
        panel.identity.pair_no_code
        panel.identity.pair_card
        panel.identity.pair_words
        panel.identity.pair_row
        panel.identity.pair_code_field
        panel.identity.pair_addr_field
        panel.identity.pair_web_server
        panel.identity.pair_status
        panel.identity.pair_go
        panel.identity.pair_allow
        panel.identity.pair_level
        panel.bind
        panel.bind.border
        panel.shader_editor
        panel.shader_editor.border
        panel.shader_editor.source
        panel.shader_editor.log
        panel.bell
        panel.bell.border
        panel.bell.row
        panel.bell.open_updates
        panel.bell.turn_on
        panel.bell.tab
        panel.bell.clear_all
        panel.bell.not_now
        panel.bell.show_put_off
        panel.bell.open_to_accept
        panel.bell.undo
        panel.composition
        panel.composition.border
        panel.composition.outline
        panel.composition.tag
        panel.notices
        panel.notices.border
        panel.notices.rule
        decorate
        decorate.outline
        decorate.tag
        decorate.panels
      ]

      # **Names that are decided but have no pixels yet** (#492).
      #
      # The rest of note 81 §11 item 10. Every one of these is a region
      # the design has settled the *name* of and that nothing in this
      # build draws, so `PROMISED` may not hold it -- see the rule above,
      # which is why `divider.grab` is absent too.
      #
      # A list rather than a paragraph of prose, and that is the whole
      # point of it. A comment naming these would go stale in silence:
      # the lane that finally draws `drawer.search` has no mechanical
      # reason to read it, and nothing fails when it does not. A checked
      # constant gives the promotion a *shape* -- the drawing lane moves
      # one string from this list to `PROMISED`, in the same commit that
      # draws the rectangle, and that move is a line in a diff. The spec
      # asserting the two lists are disjoint is what makes the move
      # mandatory rather than polite.
      #
      # **Promotion is one string moving between two lists**, in the same
      # commit that draws the rectangle and adds the `.rules` line
      # asserting it. `body.results` is the first one due -- #495's
      # `Mode::Tasks` re-base renders the aggregate in the main pane and
      # promotes it on the predicate that gates that render -- and it is
      # the case that shows why this is a constant. The promotion is a
      # handoff between two people who never share a working tree, and a
      # line in a diff is a handoff either of them can see.
      #
      # This is not a second namespace. `.promised?` answers `false`
      # about every name here, which is exactly right: under ADR-0024 §1
      # an unknown target id is ignored and draws the default, so a
      # `.burl` decorated against a future burl that binds
      # `context.searches` opens on this one and draws nothing. The list
      # records what those names *will* mean, so that nobody spends them
      # on something else in the meantime.
      #
      # `drawer` joins `drawer.search`, which note 81 does not name. It
      # has to: the parent rule `regions_spec.cr` asserts would reject a
      # `drawer.search` with no `drawer` over it, and the drawer strip
      # §14 Q2 reflows the window for is a real rectangle that will want
      # its own name. Which of the two ends up carrying the query field
      # is #496's to settle with the strip drawn, not a wireframe's.
      # Empty, and #492 closes here.
      #
      # Every name note 81 §11 item 10 decided is drawn and promised.
      # The list stays rather than being deleted: it is where the next
      # decided-but-undrawn name goes, and `regions_spec.cr` asserts it
      # is disjoint from `PROMISED` whether or not it holds anything.
      RESERVED = [] of String

      # Is this a name this build knows?
      #
      # The caller that matters is decoration, and its rule is ADR-0024
      # §1's: **an unknown target id is ignored and draws the default.** A
      # `.burl` decorated by a newer burl, naming a region this build has
      # never heard of, still opens -- the same non-fatal fallback every
      # path in ADR-0023 §2 lands on. So this answers a question; it does
      # not authorise raising anything.
      def self.promised?(name : String) : Bool
        PROMISED.includes?(name)
      end

      # The last segments of a region recorded only so a render rule can
      # assert it: a field's caret, its selection, its text, the room a
      # status line may use. A person sees the field, not these boxes.
      INSTRUMENTATION_LEAVES = %w[caret selection text field_text status_room]

      # Whether `name` is instrumentation: drawn and asserted, but not an
      # element a person would pick (plan 186 backlog, burl-fb's ruling of
      # 2026-10-16). Decorate leaves these out of its candidates; the
      # boxes are still recorded, for the specs. A naming rule rather than
      # a list, so the next field's `.caret` is covered when it is drawn.
      def self.instrumentation?(name : String) : Bool
        INSTRUMENTATION_LEAVES.includes?(name.rpartition('.')[2])
      end

      # The most specific region containing the point, or nil.
      #
      # ADR-0024 §1 asks for innermost-wins and this is it, resolved by
      # **area** rather than by counting dots in the name. Two reasons,
      # and the second is the one that would have bitten:
      #
      #   - a name is a claim and a rectangle is a fact. `divider.grab` is
      #     wider than the `divider` it is named under, because a 2px line
      #     needs a grabbable margin -- so dot-depth and containment
      #     genuinely disagree, and the pixels are what a click lands in.
      #   - regions that overlap without either containing the other
      #     (a modal crossing two panes) have no innermost by nesting, and
      #     smallest-area at least answers deterministically.
      #
      # Ties go to the earlier region, which makes the result stable
      # rather than dependent on `sort_by`'s behaviour on equal keys.
      def self.innermost(regions : Array(Region), px : Int32, py : Int32) : Region?
        best = nil
        regions.each do |r|
          next unless r.contains?(px, py)
          best = r if best.nil? || r.area < best.area
        end
        best
      end

      # Every region carrying this name, in the order they were declared.
      #
      # The plural is the point -- see the module docs on `body.caret`.
      def self.all_named(regions : Array(Region), name : String) : Array(Region)
        regions.select { |r| r.name == name }
      end

      # --- Decorate mode's pick (plan 186 slice 9, ADR-0024 §10) ---------
      #
      # `.innermost` is the rule the render rules and the manifest use, on
      # the DRAWN rectangles. Decorate mode picks by a wider rule, and only
      # Decorate mode does -- "what is *recorded* and *asserted* stays the
      # drawn rectangle" (§10):
      #
      #   1. **An 8 px minimum target.** A region thinner than PICK_MIN in
      #      either dimension is hit on a strip padded out to PICK_MIN about
      #      its centre, so the 2 px divider and the 1 px rules can be
      #      pointed at.
      #   2. **You pick what you see.** A region is not hit where a region
      #      emitted AFTER it, larger than it and not its ancestor by name,
      #      also contains the point: that later region was drawn over it.
      #      §10's case is `drawer.picker` (23040 px) drawn over
      #      `drawer.filter` (1254 px) -- area alone would pick the button
      #      nobody can see. A later, larger region that IS an ancestor
      #      (`footer` after `footer.rule`) contains it rather than covers
      #      it, which is what the name's dot already says.
      #   3. **Smallest padded area wins**, measured on the padded
      #      rectangle, which is what the pointer hit; the first on a tie,
      #      `.innermost`'s own tie rule, so `panel.<mode>` wins over
      #      `panel` (§10).
      #
      # The order a region list arrives in is therefore load-bearing for
      # rule 2 -- see `#frame_regions`, which is layout regions and then
      # drawn regions in draw order.
      PICK_MIN = 8

      # The rectangle Decorate mode hit-tests: the region itself, or for a
      # thin one, a strip PICK_MIN wide about its centre.
      def self.pick_rect(r : Region) : Region
        x, w = r.w < PICK_MIN ? {r.x + r.w // 2 - PICK_MIN // 2, PICK_MIN} : {r.x, r.w}
        y, h = r.h < PICK_MIN ? {r.y + r.h // 2 - PICK_MIN // 2, PICK_MIN} : {r.y, r.h}
        Region.new(r.name, x, y, w, h)
      end

      # Is `name` an ancestor of `other` by the dotted names: `footer` of
      # `footer.rule`, `panel` of `panel.settings.border`.
      def self.ancestor_name?(name : String, other : String) : Bool
        other.size > name.size && other.starts_with?(name) && other[name.size] == '.'
      end

      # The regions a pick at (px, py) can reach, innermost first: the
      # chain `]` climbs and `[` comes back down. One entry per name (a
      # set-valued name such as a border answers once), in the order of
      # rule 3.
      def self.pick_chain(regions : Array(Region), px : Int32, py : Int32) : Array(Region)
        hits = [] of {Int32, Region}
        regions.each_with_index do |r, i|
          next unless pick_rect(r).contains?(px, py)
          covered = (i + 1...regions.size).any? do |j|
            later = regions[j]
            later.contains?(px, py) && later.area > r.area && !ancestor_name?(later.name, r.name)
          end
          hits << {i, r} unless covered
        end
        seen = Set(String).new
        hits.sort_by { |(i, r)| {pick_rect(r).area, i} }
          .map(&.[1])
          .select { |r| seen.add?(r.name) }
      end

      # The region a press at (px, py) picks in Decorate mode, or nil.
      def self.pick(regions : Array(Region), px : Int32, py : Int32) : Region?
        pick_chain(regions, px, py).first?
      end
    end
  end
end
