require "./app"
require "./regions"
require "./app_shader_editor"
require "./app_edge_band"
require "./app_ground"
require "./app_text_adapt"
require "./shader_pragmas"
require "./app_bind_starters"
require "./app_bind_preview"
require "./app_bind_reach"

module Burl
  module UI
    # Decorate mode (plan 186 slice 9, ADR-0024 §10, frames DM0-DM9).
    #
    # Point at any region to name it, click to pick it, bind a shader the
    # file carries to it. Built **before the flip**: `ShaderFeature::ENABLED`
    # stays false, so nothing here runs a shader, and the mode is reachable
    # only by the `decorate` action -- no menu row, no key (Paul,
    # 2026-09-26: "hidden until the ENABLED flip"). The "panels >" list and
    # frozen panels are slice 9b (coordinator, 2026-10-06).
    #
    # ## Two modes
    #
    # `Mode::Decorate` covers nothing and only picks, so it is a `HostMode`.
    # `Mode::DecorateBind` is the bind panel, a floating `HostPanel`
    # (`panel.bind`), so the registry, the overlay and the region all come
    # from its declaration (#571). Esc in the panel goes back to picking;
    # Esc while picking leaves (DM9).
    #
    # ## What a press is, in this mode
    #
    # Always a pick. `#drive_splitters!`, the CONTEXT scrollbar drag and
    # the two offer strips all act on a press before the mode dispatch,
    # so each is gated on `#decorating?`: "the mode repurposes every
    # click" (§10) has to be true of every click.
    #
    # ## Picking
    #
    # `Regions.pick_chain` (regions.cr, specced there): padded thin
    # regions, what is covered is not hit, smallest padded area, first on
    # a tie. It reads `#frame_regions` as the last frame drew them --
    # what you pick is what you saw -- less Decorate's own outline and
    # tag, which are chrome about the pick and never its target.
    @[Part("window")]
    class App
      # The shader editor's way in and out of its mode (plan 186 slice 10),
      # here with the rest of Decorate's mode changes, so `@mode` keeps the
      # writers it has (`burl-seams`).
      def enter_shader_edit_mode! : Nil
        @mode = Mode::ShaderEdit
      end

      def leave_shader_edit_mode! : Nil
        @mode = Mode::DecorateBind
      end

      # `#decorating?`: any part of the mode -- picking, the bind panel, or
      # the shader editor opened from it (plan 186 slice 10).
      def decorating? : Bool
        @mode == Mode::Decorate || @mode == Mode::DecorateBind || @mode == Mode::ShaderEdit
      end

      # The pointer a script pins (`decorate-pointer:x:y`); nil means the
      # real mouse. A script cannot move the pointer, on
      # `@body_line_hover_pinned`'s pattern.
      @decorate_pointer_pinned : {Int32, Int32}? = nil
      # The regions under the pointer, innermost first, and which of them
      # `]` / `[` have climbed to. Re-derived whenever the pointer moves to
      # a different innermost region, which resets the climb (§10).
      @decorate_chain = [] of Regions::Region
      @decorate_level = 0
      # The region a click picked: what the bind panel binds, and the
      # subject of the mode line after it.
      @decorate_picked : String? = nil
      # The mode line's message after a bind or an unbind, until the
      # pointer goes to another region.
      @decorate_message : String? = nil
      # The bind panel's list -- `nil` is "none (undecorated)" -- and the
      # selected row.
      @bind_rows = [] of String?
      @bind_selected = 0

      DECORATE_TAG_SIZE =  12
      DECORATE_OUTLINE  =   2
      BIND_PANEL_W      = 360
      BIND_ROW_H        = ROW_HEIGHT
      BIND_BUTTON_W     = 64
      BIND_BUTTON_H     = 20
      BIND_NONE         = "none (undecorated)"
      BIND_NEW_SHADER   = "+ new shader"
      BIND_EMPTY_LINES  = ["This file carries no shaders yet. One arrives through",
                           "burl-mcp or a theme."]
      # Plan 1857 DECOR-STARTERS (Paul, 2026-11-26: starter shaders in the
      # bind panel, drift first): burl's own shaders the file does not carry
      # yet, listed under this label and copied in when one is bound.
      BIND_STARTERS_LABEL = "STARTERS - burl's own, copied into this file when you bind"

      # --- entering and leaving -------------------------------------------

      # Accepted from `Tree`, `EditBody` and `Search`, ignored from every mode
      # holding an unsaved draft -- a rename, a guidance draft, a remark
      # being typed (coordinator, 2026-10-07: "never strand a draft").
      # `Search` has none: its query and filters are session state, and its
      # drawer is ADR-0024 §10's own pick-what-you-see example. From the body
      # editor it leaves the ordinary way first.
      #
      # **Esc goes back where it came from** (mechanics; no frame says):
      # `Search` with its drawer still open, `Tree` otherwise.
      def enter_decorate! : Nil
        return unless @mode == Mode::Tree || @mode == Mode::EditBody || @mode == Mode::Search
        @decorate_return = @mode == Mode::Search ? Mode::Search : Mode::Tree
        # A leave refused under a held lock (note 400) stays in the editor.
        return if @mode == Mode::EditBody && !leave_body_editor!
        @mode = Mode::Decorate
        @decorate_chain = [] of Regions::Region
        @decorate_level = 0
        @decorate_picked = nil
        @decorate_message = nil
      end

      # Where Esc lands: the mode Decorate was entered from (see above).
      @decorate_return : Mode = Mode::Tree

      # Esc while picking. Nothing else changes: DM9 is DM0's pixels.
      def leave_decorate! : Nil
        @mode = @decorate_return
        @decorate_pointer_pinned = nil
        reset_decorate_pick!
        reset_decorate_panels!
      end

      # The pick starts over: no chain, no climb, nothing picked, no message.
      # The one writer of these four outside the pick itself, so a frozen
      # panel (`app_decorate_panels.cr`) resets them through here.
      def reset_decorate_pick! : Nil
        @decorate_chain = [] of Regions::Region
        @decorate_level = 0
        @decorate_picked = nil
        @decorate_message = nil
      end

      # --- the pointer and the chain --------------------------------------

      private def decorate_pointer : {Int32, Int32}
        @decorate_pointer_pinned || {Raylib.get_mouse_x, Raylib.get_mouse_y}
      end

      # What can be picked this frame: the frame's regions less Decorate's
      # own chrome (the outline, the tag and the panels list), and, while a
      # panel is frozen, only that panel's (`app_decorate_panels.cr`).
      private def decorate_candidates : Array(Regions::Region)
        frame_regions.reject do |r|
          r.name == "decorate" || r.name.starts_with?("decorate.") || !decorate_frozen_candidate?(r.name) ||
            Regions.instrumentation?(r.name) # rule:noinstrument
        end
      end

      # Re-derives the chain under the pointer. A chain whose innermost
      # region differs from the last one resets the climb (§10: "moving the
      # pointer resets to the innermost region") and clears the message.
      private def refresh_decorate_chain! : Nil
        px, py = decorate_pointer
        chain = Regions.pick_chain(decorate_candidates, px, py)
        if chain.first?.try(&.name) != @decorate_chain.first?.try(&.name)
          @decorate_level = 0
          @decorate_message = nil unless chain.first?.try(&.name) == @decorate_picked
        end
        @decorate_chain = chain
        @decorate_level = @decorate_level.clamp(0, {chain.size - 1, 0}.max)
      end

      # The region `]` / `[` have reached, or nil over nothing pickable.
      def decorate_current : String?
        @decorate_chain[@decorate_level]?.try(&.name)
      end

      def decorate_climb! : Nil
        @decorate_level += 1 if @decorate_level < @decorate_chain.size - 1
      end

      def decorate_descend! : Nil
        @decorate_level -= 1 if @decorate_level > 0
      end

      # --- the update -------------------------------------------------------

      def update_decorate : Nil
        refresh_decorate_chain!
        return if dispatch_keys(Keys::Chain::DecorateCommit) { |row| fire!(row); true }
        # The open panels list owns the keys a list has, as the bind panel's
        # does (DM10); nothing is picked or climbed under it.
        if decorate_panels_open?
          dispatch_keys(Keys::Chain::DecoratePanelsKeys) { |row| fire!(row); true }
          decorate_panels_press(Raylib.get_mouse_x, Raylib.get_mouse_y) if Raylib::MouseButton::Left.pressed?
          return
        end
        dispatch_keys(Keys::Chain::DecorateKeys) { |row| fire!(row); true }
        return unless Raylib::MouseButton::Left.pressed?
        return if decorate_panels_press(Raylib.get_mouse_x, Raylib.get_mouse_y)
        @actions["decorate-pick"].call
      end

      # A click at (px, py), real or scripted: picks while picking, answers
      # the panel while it is up. The scripted `click:` step routes here in this
      # mode, so `click:x:y` and a press reach the same outcome.
      def decorate_click(px : Int32, py : Int32) : Nil
        if @mode == Mode::ShaderEdit
          shader_editor_press!(px, py)
          return
        end
        if @mode == Mode::DecorateBind
          handle_bind_click(px, py)
          return
        end
        # Only a scripted click arrives here (a real press is
        # `#update_decorate`'s), and a script's pointer is where it clicked.
        return if decorate_panels_press(px, py)
        @decorate_pointer_pinned = {px, py}
        refresh_decorate_chain!
        decorate_pick!
      end

      # Straight to the bind panel for a region named rather than pointed
      # at: `panel`, chosen from the panels list (coordinator, 2026-10-07).
      def decorate_pick_named!(region : String) : Nil
        return unless @mode == Mode::Decorate
        @decorate_picked = region
        @decorate_message = nil
        rebuild_bind_rows!
        bound = bound_shader(region)
        @bind_selected = bound ? (@bind_rows.index(bound) || 0) : 0
        # A fresh file's panel opens on its first starter, as the approved
        # frame draws it: "none" binds nothing there, so Enter adds the
        # starter and binds it (Paul, 2026-11-26).
        @bind_selected = @bind_rows.size if !bound && !bind_has_shaders? && !@bind_starters.empty?
        @mode = Mode::DecorateBind
      end

      # A click: open the bind panel on the current region.
      def decorate_pick! : Nil
        refresh_decorate_chain!
        region = decorate_current || return
        decorate_pick_named!(region)
      end

      # The `data_version` the list was read at: a different one means
      # another connection wrote the file since (burl-ff's D2).
      @bind_rows_version = 0_i64

      # Re-reads the list, keeping the selection on the same name when it
      # is still there and falling back to "none" when it is not.
      private def rebuild_bind_rows! : Nil
        selected = @bind_rows[@bind_selected]?
        names = bind_shader_names
        @bind_file_has_shaders = !names.empty? || bind_file_shader_count > 0
        @bind_rows = [nil.as(String?)] + names.map(&.as(String?))
        load_bind_starters!(names)
        @bind_selected = selected.try { |s| @bind_rows.index(s) } || 0
        @bind_rows_version = @db_data_version
      end

      # The file's shaders by NAME, from the table, without compiling any
      # of them: `ShaderInventory.inventory` is the reader behind
      # `.by_name`'s `ShaderFeature::ENABLED` gate, and the gate is the
      # point -- pre-flip, `.by_name` is empty, and the bind panel would
      # offer only "none" in a file that has shaders.
      #
      # An edge is offered the shaders made for edges and the ones that say
      # nothing about what they are for (review 2045 item 3 B, Paul,
      # 2026-12-01: "whatever stamps i have can also be used as borders
      # whihc is odd"; `ShaderPragmas`). So burl's stickers, which declare
      # `for stickers`, are not offered as borders, and a file whose only
      # shaders are stickers is offered the starters and "+ new shader"
      # (`#bind_has_shaders?`).
      # The shader the edge is bound to now stays listed whatever it
      # declares, so a binding made before this is shown and not silently
      # read as "none".
      #
      # A pane (the tree, body, CONTEXT or footer) is offered the shaders
      # made for `ground`, and a floating panel those made for `edges` or
      # `ground`, since a panel binding paints its border and its
      # background (plan 1857 G2, REVIEW 2047 items 1 A and 4 B). Any other
      # region has no use word yet and is offered every shader, as before.
      private def bind_shader_names : Array(String)
        inventory = ShaderInventory.inventory(@db)
        region = @decorate_picked
        uses = region.try { |r| bind_uses(r) }
        return inventory.keys.sort! unless region && uses
        bound = bound_shader(region)
        inventory.select { |name, source| name == bound || bind_offers?(uses, source) }
          .keys.sort!
      rescue SQLite3::Exception
        [] of String
      end

      # The uses a picker for `region` offers, or nil for every shader.
      private def bind_uses(region : String) : Array(String)?
        if EdgeBand.edge?(region)
          [ShaderPragmas::EDGES]
        elsif Ground.panel?(region)
          [ShaderPragmas::EDGES, ShaderPragmas::GROUND]
        elsif Ground.region?(region)
          [ShaderPragmas::GROUND]
        end
      end

      private def bind_offers?(uses : Array(String), source : String?) : Bool
        uses.any? { |use| ShaderPragmas.offered?(source, use) }
      end

      private def bound_shader(region : String) : String?
        Burl::Bindings.new(@db.db).find(region).try(&.shader)
      rescue SQLite3::Exception
        nil
      end

      # Whether the FILE has shaders, which is not the same as whether this
      # panel lists any since review 2045 item 3 B: an edge in a file whose
      # only shaders are stickers lists none of them, and is drawn as the
      # review's frame drew it -- "none" chosen, the starter drift, then
      # "+ new shader", with "E edits it" -- not as a fresh file's panel.
      @bind_file_has_shaders = false

      # A panel listing a shader row is one in a file with shaders, so that
      # half needs no reading; the flag adds the case it cannot see.
      def bind_has_shaders? : Bool
        @bind_rows.size > 1 || @bind_file_has_shaders
      end

      private def bind_file_shader_count : Int32
        ShaderInventory.inventory(@db).size
      rescue SQLite3::Exception
        0
      end

      def update_decorate_bind : Nil
        # Another writer changed the file while the panel was open (a
        # shader deleted over the MCP, say): the list follows it.
        rebuild_bind_rows! if @db_data_version != @bind_rows_version
        return if dispatch_keys(Keys::Chain::DecorateBindCommit) { |row| fire!(row); true }
        dispatch_keys(Keys::Chain::DecorateBindKeys) { |row| fire!(row); true }
        update_bind_reach_drag
        return unless Raylib::MouseButton::Left.pressed?
        mx, my = Raylib.get_mouse_x, Raylib.get_mouse_y
        handle_bind_click(mx, my)
      end

      # A press in or around the panel. Rows select, Bind binds, Cancel and
      # a press outside go back to picking.
      def handle_bind_click(mx : Int32, my : Int32) : Nil
        x, y, w, h = bind_panel_bounds
        unless mx >= x && mx < x + w && my >= y && my < y + h
          @actions["escape"].call
          return
        end
        if inside?(bind_button_rect, mx, my)
          @actions["bind-commit"].call
          return
        end
        if bind_has_shaders? && inside?(bind_edit_rect, mx, my)
          @actions["shader-edit"].call
          return
        end
        if inside?(bind_cancel_rect, mx, my)
          @actions["escape"].call
          return
        end
        return if bind_reach_press!(mx, my)
        row = (my - (y + 56)) // BIND_ROW_H
        bind_selection_at_slot(row).try { |selection| @bind_selected = selection }
      end

      private def inside?(rect : Tuple(Int32, Int32, Int32, Int32), px : Int32, py : Int32) : Bool
        x, y, w, h = rect
        px >= x && px < x + w && py >= y && py < y + h
      end

      # The shaders, "none", and "+ new shader" after them (SE1). An
      # empty file keeps DM8's two lines and no "+ new shader": no frame
      # draws one there.
      private def bind_selectable_rows : Int32
        (bind_has_shaders? ? @bind_rows.size + 1 : 1) + @bind_starters.size
      end

      # Is the selection on "+ new shader"?
      def bind_new_row_selected? : Bool
        bind_has_shaders? && @bind_selected == @bind_rows.size + @bind_starters.size
      end

      # The shader Edit and E would open: nil on "none" and on
      # "+ new shader".
      def bind_selected_shader : String?
        @bind_rows[@bind_selected]? unless bind_new_row_selected?
      end

      def bind_move!(delta : Int32) : Nil
        @bind_selected = (@bind_selected + delta).clamp(0, bind_selectable_rows - 1)
      end

      # Bind (or unbind, for "none"), and stay in the mode (Paul,
      # 2026-10-06: "Stay up; Esc leaves"). A binding grants no trust
      # (ruling h): nothing here touches the trust store, and nothing
      # runs before the flip. A refusal keeps the panel open and says why.
      def bind_commit! : Nil
        return unless @mode == Mode::DecorateBind
        # With no shaders in the file, only a starter can be bound: "none"
        # stays the no-op it was (Bind greyed, DM8).
        return unless bind_has_shaders? || bind_selected_starter
        # Enter on "+ new shader" opens the editor on it: there is nothing
        # yet to bind.
        if bind_new_row_selected?
          open_new_shader!
          return
        end
        region = @decorate_picked || return
        # A starter is copied into the file first (a write of its own, which
        # grants no trust: the banner shows once it is in), and is then bound
        # as the ordinary shader it has become. A refused copy says why and
        # keeps the panel.
        # The slider's reach, read before a starter's install moves the
        # selection; nil when it is the shader's own (plan 1857 G5).
        reach_row = bind_reach_row?
        reach = reach_row ? bind_reach.chosen : nil
        if starter = bind_selected_starter
          return unless install_starter!(starter)
          rebuild_bind_rows!
          @bind_selected = @bind_rows.index(starter) || 0
        end
        shader = @bind_rows[@bind_selected]?
        begin
          # Refuses at once on a held lock rather than waiting out the
          # connection's 5 s busy_timeout inside the frame, so the window
          # keeps drawing and the refusal shows on the next frame (burl-ff,
          # note 390; the remark writes' fix, plan 185 note 379).
          return unless Burl::WriteTransaction.with_busy_timeout(0) { bind_write(region, shader, reach_row, reach) }
        rescue ex : Burl::NewerFileRefused | Burl::UnknownSchemaRefused | Burl::HeldElsewhereRefused
          if held_record_refused?
            say_held_record!("Shader not bound")
            return
          end
          say_refusal!("binding not saved: #{ex.message}")
          return
        rescue SQLite3::Exception
          say_refusal!("binding not saved: the file is busy")
          return
        end
        # A binding is a write the file's tail has to take in, as every
        # other write here arms it; without this the footer said "saved"
        # over it.
        @tail_autosaver.edited
        @mode = Mode::Decorate
      end

      # The write itself; false when it was refused and said so. Where the
      # panel shows the reach row, the reach is written with the binding.
      private def bind_write(region : String, shader : String?, reach_row : Bool, reach : Int32?) : Bool
        if shader
          # Checked inside the write (burl-ff's D2): the list was read
          # when the panel opened, and the shader may be gone since.
          bindings = Burl::Bindings.new(@db.db)
          bound = reach_row ? bindings.bind_at_reach(region, shader, reach) : bindings.set_if_shader_exists(region, shader)
          unless bound
            say_refusal!("binding not saved: #{shader} no longer exists")
            rebuild_bind_rows!
            return false
          end
          @decorate_message = "bound to #{shader}"
        else
          Burl::Bindings.new(@db.db).delete(region)
          @decorate_message = "none (undecorated)"
        end
        true
      end

      # The Esc arms the `escape` action takes first: the bind panel, then
      # the panels list, then a frozen panel, then the mode (coordinator,
      # 2026-10-07: "Esc closes the frozen panel first, then the mode").
      # True when Esc was Decorate's.
      def decorate_escape! : Bool
        case @mode
        when Mode::DecorateBind
          @mode = Mode::Decorate
          true
        when Mode::Decorate
          leave_decorate! unless decorate_panels_escape!
          true
        else
          false
        end
      end

      # --- geometry ---------------------------------------------------------

      # The bind panel's rows: the list, then the "current" line when the
      # file has shaders, or the two lines saying how one arrives.
      private def bind_panel_line_count : Int32
        starters = @bind_starters.empty? ? 0 : @bind_starters.size + 1
        reach = bind_reach_row? ? 1 : 0
        if bind_has_shaders?
          @bind_rows.size + starters + reach + 2
        elsif starters > 0
          @bind_rows.size + starters + reach + 1
        else
          1 + BIND_EMPTY_LINES.size
        end
      end

      # DM5/DM8: 360 wide, its left edge 40 past the tree's divider and its
      # top at 250 -- where the frames put it at 1280x800 -- pulled back
      # inside a smaller window.
      def bind_panel_bounds : Tuple(Int32, Int32, Int32, Int32)
        h = 70 + BIND_ROW_H * bind_panel_line_count + 44
        x = (@tree_pane_width + 40).clamp(8, {@window_w - BIND_PANEL_W - 8, 8}.max)
        y = 250.clamp(8, {content_h - h - 8, 8}.max)
        {x, y, BIND_PANEL_W, h}
      end

      private def bind_buttons_y : Int32
        _, y, _, h = bind_panel_bounds
        y + h - 32
      end

      private def bind_button_rect : Tuple(Int32, Int32, Int32, Int32)
        x, _, w, _ = bind_panel_bounds
        {x + w - 150, bind_buttons_y, BIND_BUTTON_W, BIND_BUTTON_H}
      end

      # SE1: Edit, left of Bind.
      private def bind_edit_rect : Tuple(Int32, Int32, Int32, Int32)
        x, _, w, _ = bind_panel_bounds
        {x + w - 222, bind_buttons_y, BIND_BUTTON_W, BIND_BUTTON_H}
      end

      private def bind_cancel_rect : Tuple(Int32, Int32, Int32, Int32)
        x, _, w, _ = bind_panel_bounds
        {x + w - 78, bind_buttons_y, BIND_BUTTON_W, BIND_BUTTON_H}
      end

      # --- drawing ----------------------------------------------------------

      # The region the mode is pointing at: the hovered one while picking,
      # the picked one while the panel is up (DM5 keeps it outlined).
      private def decorate_outlined : String?
        @mode == Mode::DecorateBind ? @decorate_picked : decorate_current
      end

      # The outline (2 px of link ink around every rectangle of the name)
      # and its tag. Drawn after everything but the footer, and recorded
      # as `decorate.outline` / `decorate.tag` so the "no ink outside" rule
      # knows where they are, under a `decorate` parent round both (PROMISED
      # names a parent for every dotted name). Called from `#draw`
      # (app_draw.cr).
      def draw_decorate_overlay : Nil
        return unless decorating?
        name = decorate_outlined || return
        # Never the bind panel's own rectangles: it declares `panel` like
        # every panel, and it never decorates itself (slice 9's ruling (a);
        # the coordinator, 2026-10-14), so `panel` picked outlines nothing
        # while no other panel is open.
        rects = frame_regions.select { |r| r.name == name && !bind_panel_rect?(r) }
        return if rects.empty?
        drawn = [] of {Int32, Int32, Int32, Int32}
        rects.each do |r|
          # Clamped to the window: a pane runs edge to edge, and an outline
          # 2 px outside it would be ink (and regions) off the screen.
          x0 = {r.x - DECORATE_OUTLINE, 0}.max
          y0 = {r.y - DECORATE_OUTLINE, 0}.max
          x1 = {r.x + r.w + DECORATE_OUTLINE, @window_w}.min
          y1 = {r.y + r.h + DECORATE_OUTLINE, @window_h}.min
          x, y, w, h = x0, y0, x1 - x0, y1 - y0
          next if w < 3 || h < 3
          draw_thin_outline(x, y, w, h, Palette.link)
          draw_thin_outline(x + 1, y + 1, w - 2, h - 2, Palette.link)
          record_thin_outline("decorate.outline", x, y, w, h)
          record_thin_outline("decorate.outline", x + 1, y + 1, w - 2, h - 2)
          drawn << {x, y, w, h}
        end
        drawn << draw_decorate_tag(name, rects.first) if @mode == Mode::Decorate
        record_decorate_parent(drawn)
      end

      # Whether `r` is one of the bind panel's own declared rectangles: its
      # bounds grown by one, as the kit declares every panel's.
      private def bind_panel_rect?(r : Regions::Region) : Bool
        return false unless @mode == Mode::DecorateBind
        x, y, w, h = bind_panel_bounds
        r.x == x - 1 && r.y == y - 1 && r.w == w + 2 && r.h == h + 2
      end

      # `decorate`: the box round everything the overlay drew this frame.
      private def record_decorate_parent(drawn : Array({Int32, Int32, Int32, Int32})) : Nil
        return if drawn.empty?
        x0 = drawn.min_of(&.[0])
        y0 = drawn.min_of(&.[1])
        x1 = drawn.max_of { |(x, _, w, _)| x + w }
        y1 = drawn.max_of { |(_, y, _, h)| y + h }
        record_region("decorate", x0, y0, x1 - x0, y1 - y0)
      end

      # The name tag; answers the rectangle it drew.
      private def draw_decorate_tag(name : String, first : Regions::Region) : {Int32, Int32, Int32, Int32}
        px, py = decorate_pointer
        tw = measure_text(name, DECORATE_TAG_SIZE) + 10
        th = DECORATE_TAG_SIZE + 4
        # Where the frames put it: inside the region's top-right corner when
        # the region is wide enough (DM4: the CONTEXT column's, beside its
        # header), else beside the region at the pointer's height (DM3: left
        # of the 2 px divider). Never on the pointer's own row of text.
        tx, ty = if first.w >= tw + 8 && first.h >= th + 4
                   {first.x + first.w - tw - 2, first.y + 2}
                 else
                   {px - tw - 8 >= 0 ? px - tw - 8 : px + 12, py - 8}
                 end
        tx = tx.clamp(0, {@window_w - tw, 0}.max)
        ty = ty.clamp(0, {content_h - th, 0}.max)
        Raylib.draw_rectangle(tx, ty, tw, th, Palette.link)
        draw_text(name, tx + 5, ty + 2, DECORATE_TAG_SIZE, Palette.background)
        record_region("decorate.tag", tx, ty, tw, th)
        {tx, ty, tw, th}
      end

      # The bind panel, as DM5 and DM8 draw it.
      def draw_bind_panel : Nil
        x, y, w, h = bind_panel_bounds
        Raylib.draw_rectangle(x, y, w, h, Palette.background)
        note_bind_preview_drawn!
        draw_thin_outline(x, y, w, h, Chrome.border)
        record_thin_outline("panel.bind.border", x, y, w, h)
        draw_text("BIND A SHADER TO", x + 12, y + 10, 12, Palette.muted)
        draw_text(@decorate_picked || "", x + 12, y + 28, 16, Palette.text)
        draw_bind_rows(x, y, w)
        draw_bind_buttons(x)
      end

      # The mode line's words, or nil when the footer shows the file.
      def decorate_mode_line : String?
        return nil unless decorating?
        return shader_edit_mode_line if @mode == Mode::ShaderEdit
        if @mode == Mode::DecorateBind
          region = @decorate_picked || ""
          if preview = bind_preview_shader
            return "#{region} - previewing #{preview} - Enter binds it - Esc puts it back as it was"
          end
          return "#{region} - choose a shader - E edits it - Enter binds - Esc cancels" if bind_has_shaders?
          # With "none" chosen the panel's own hint is "Enter binds - Esc
          # cancels" (Bind greyed), and the mode line says the same: it must
          # not promise an add that Enter will not do.
          unless @bind_starters.empty?
            return "#{region} - choose a starter - Enter adds it to this file and binds - Esc cancels" if bind_selected_starter
            return "#{region} - choose a starter - Enter binds - Esc cancels"
          end
          return "#{region} - this file has no shaders - Esc leaves"
        end
        return DECORATE_PANELS_LINE if decorate_panels_open?
        current = decorate_current
        # With a panel frozen, Esc closes it rather than leaving (DM10s).
        esc = @decorate_frozen ? "Esc closes the panel" : "Esc leaves"
        unless current
          return DECORATE_FROZEN_OFF if @decorate_frozen
          return "point at anything to name it - click picks it - ] climbs to its parent - Esc leaves"
        end
        if (msg = @decorate_message) && current == @decorate_picked
          return "#{current} - #{msg} - click another region, or #{esc}"
        end
        if @decorate_level > 0
          chain = @decorate_chain.first(@decorate_level + 1).map(&.name).join(" < ")
          return "#{chain} - [ goes back down - click to bind #{current} - #{esc}"
        end
        parent = @decorate_chain[1]?.try(&.name)
        if @decorate_frozen
          # DM10s: the chain to the parent, then what a click and ] do.
          return parent ? "#{current} < #{parent} - click to bind it - ] climbs - #{esc}" : "#{current} - click to bind it - #{esc}"
        end
        climb = parent ? "] climbs to #{parent}" : "] climbs (#{current} has no parent)"
        "#{current} - click to bind it - #{climb} - #{esc}"
      end

      # `FooterSurface::Host`'s hook: the mode line while decorating, nil
      # (the file details) otherwise.
      def footer_mode_line(x : Int32, text_y : Int32, max_w : Int32, size : Int32) : String?
        return nil unless decorating?
        # Every decorating frame, the status's frames included.
        note_drawn_decorate!
        # A live footer status wins for its frames, then the mode line comes
        # back (coordinator, 2026-10-07, burl-ff's D1): a refused Bind says
        # why in the one place a refusal is ever said, rather than under a
        # mode line drawn over it.
        return nil if link_status_text
        draw_decorate_mode_line(x, text_y, max_w, size)
      end

      # The bindings and the mode line as the last decorating frame had
      # them, for the manifest. It is written after the database has
      # closed, where reading the bindings opens a new connection; with the
      # notebook away that raised, and the rescue around it reported no
      # bindings at all beside a bound frame (plan 430's audit;
      # decorate-away-bound). The bindings are read again only when the
      # file has changed, so a decorating frame does not query per frame.
      @drawn_bindings = {} of String => String
      @drawn_bindings_key : {Int64, Int64}? = nil
      @drawn_decorate_line : String? = nil

      private def note_drawn_decorate! : Nil
        @drawn_decorate_line = decorate_mode_line
        key = {@db_data_version, @db.commits}
        return if key == @drawn_bindings_key
        @drawn_bindings = Burl::Bindings.new(@db.db).all.to_h { |b| {b.region, b.shader} }
        @drawn_bindings_key = key
      rescue SQLite3::Exception
      end

      # Called by the footer in place of the file details: "Decorate" in
      # bold link ink, then the line, from `footer.menu`'s right edge to
      # `footer.chips`' left (§10).
      def draw_decorate_mode_line(x : Int32, text_y : Int32, max_w : Int32, size : Int32) : String
        line = decorate_mode_line || ""
        label = "Decorate"
        draw_text(label, x, text_y, size, Palette.link, Fonts::Face::Bold)
        lx = x + measure_text(label, size, Fonts::Face::Bold) + measure_text("   ", size)
        # "panels >" at the line's right end (DM2-DM10), the line giving up
        # its width and a gap.
        chip_w = draw_decorate_panels_chip(x, text_y, max_w, size)
        room = {max_w - (lx - x) - chip_w - measure_text("   ", size), 0}.max
        drawn = Footer.truncate(line, room) { |s| measure_text(s, size) }
        draw_text(drawn, lx, text_y, size, Chrome.text)
        "#{label}   #{drawn}"
      end

      # --- scripting and the manifest ---------------------------------------

      # `remote-shader-delete:name` -- a shader deleted while the bind
      # panel is open (burl-ff's D2), through the real `Shaders#delete`.
      def script_remote_shader_delete!(name : String) : Nil
        Burl::Shaders.new(@db.db).delete(name)
      end

      def script_decorate_pointer!(x : Int32, y : Int32) : Nil
        @decorate_pointer_pinned = {x, y}
        refresh_decorate_chain!
      end

      def decorate_manifest(j : JSON::Builder) : Nil
        j.field "decorate" do
          j.object do
            j.field "current", decorate_current
            j.field "chain" { j.array { @decorate_chain.each { |r| j.string r.name } } }
            j.field "level", @decorate_level
            j.field "picked", @decorate_picked
            # The mode line and the bindings the last decorating frame had
            # (`#note_drawn_decorate!`); none while not decorating, where
            # no bindings are shown.
            j.field "line", decorating? ? @drawn_decorate_line : nil
            j.field "panels_open", decorate_panels_open?
            j.field "panels_selected", decorate_panels_open? ? @decorate_panels_selected : -1
            j.field "frozen", decorate_frozen
            j.field "bind_rows" { j.array { @bind_rows.each { |r| j.string(r || BIND_NONE) } } }
            j.field "bind_selected", @mode == Mode::DecorateBind ? @bind_selected : -1
            j.field "bind_preview", bind_preview_drawn
            j.field "bind_reach", bind_reach_manifest
            j.field "bind_hints", bind_untrusted_hint? ? @bind_rows.count { |r| !r.nil? } : 0
            shader_editor_manifest(j)
            ground_manifest(j)
            j.field "bindings" do
              j.object do
                @drawn_bindings.each { |region, shader| j.field region, shader } if decorating?
              end
            end
          end
        end
      end

      private def decorate_actions : Hash(String, Proc(Nil))
        verb_table({
          # The only way in before the flip (Paul, 2026-09-26): a script.
          "decorate"         => -> { enter_decorate! },
          "decorate-climb"   => -> { decorate_climb! if @mode == Mode::Decorate },
          "decorate-descend" => -> { decorate_descend! if @mode == Mode::Decorate },
          "decorate-pick"    => -> { decorate_pick! if @mode == Mode::Decorate },
          "bind-down"        => -> { bind_move!(1) if @mode == Mode::DecorateBind },
          "bind-up"          => -> { bind_move!(-1) if @mode == Mode::DecorateBind },
          "bind-commit"      => -> { bind_commit! },
          "bind-reach-down"  => -> { bind_reach_step!(-1) },
          "bind-reach-up"    => -> { bind_reach_step!(1) },
        })
      end
    end
  end
end
