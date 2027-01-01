require "./app"

module Burl
  module UI
    # The scripted presses that take the route a real press takes (plan
    # 285, CLICKROUTE): `click:`, `add-cursor:`, and the lift checks of
    # `drag:`, `drag-hover:` and the matrix drags. Moved out of
    # app_script.cr, which they held over burl-shape's 500 lines
    # (2026-11-29).
    @[Part("window")]
    class App
      # Refuses a `drag:` pickup a real press would not lift (plan 285,
      # CLICKROUTE): off the tree pane, on the nav tree's bar, or on a row's
      # triangle. A real press there goes to the bar, a click or nothing,
      # never to a drag, so a scenario that scripts one would show a move
      # no hand can make.
      private def scripted_drag_lifts!(x : Int32, y : Int32, item_id : Int64, step : String = "drag") : Nil
        unless @panes.tree.contains?(x, y)
          raise "#{step}: the press at (#{x}, #{y}) is outside the tree pane; a real press there lifts nothing"
        end
        raise "#{step}: the press at (#{x}, #{y}) is on the tree's bar; a real press there is the bar's" if on_tree_scrollbar?(x, y)
        top = PANEL_Y + views_band_h
        row = @tree.visible_rows[@tree_scroll.offset + (y - top) // ROW_HEIGHT]?
        if row && tree_toggle_zone?(row, x)
          raise "#{step}: the press at (#{x}, #{y}) is on row #{item_id}'s triangle; a real press there toggles, it does not lift"
        end
      end

      # Refuses a scripted matrix drag a real press would not make, on
      # `#handle_matrix_mouse`'s own terms: the note shown as the matrix,
      # not being edited, a press in the body pane, and a move past
      # DRAG_THRESHOLD_PX, below which a real release is a click.
      private def scripted_matrix_drag_lifts!(x1 : Int32, y1 : Int32, x2 : Int32, y2 : Int32, step : String) : Nil
        raise "#{step}: the note is not shown as the matrix" unless matrix_view? # rule:matrixdragview
        raise "#{step}: the body is being edited, and a press there is the editor's" if editing_body?
        raise "#{step}: the press at (#{x1}, #{y1}) is outside the body pane" unless in_body_pane?(x1, y1)
        unless (x2 - x1).abs > DRAG_THRESHOLD_PX || (y2 - y1).abs > DRAG_THRESHOLD_PX # rule:matrixdragthreshold
          raise "#{step}: a move of (#{x2 - x1}, #{y2 - y1}) is within the drag threshold; a real release there is a click"
        end
      end

      # One scripted `add-cursor:x:y`, a Ctrl+click on the route a real one
      # takes (plan 285 backlog, CLICKROUTE's remainder). In the body
      # editor `PressRoute.body_gesture` decides the press's arm first, and
      # only its `Ignore` reaches the caret; then `PressRoute.body_caret`
      # with Ctrl held answers `AddCursor` only for a press in the editing
      # pane, and `#input_add_cursor` adds the caret to that mode's editor.
      # A Ctrl+click anywhere else adds no caret, so the step refuses, as
      # `drag:` refuses a pickup no hand could make, rather than show a
      # caret no hand could place.
      private def scripted_add_cursor(px : Int32, py : Int32) : Nil
        unless @mode.in?(Mode::EditBody, Mode::EditGuidance, Mode::EditRemark, Mode::ShaderEdit)
          raise "add-cursor: a Ctrl+click in #{@mode} mode adds no caret" # rule:addcursormode
        end
        if @mode == Mode::EditBody
          gesture = edit_body_press(px, py, true, false).gesture
          unless gesture.ignore? # rule:addcursorgesture
            raise "add-cursor: a Ctrl+click at (#{px}, #{py}) is the editor's #{gesture}, not a caret"
          end
        end
        caret = PressRoute.body_caret(left_pressed: true, left_down: true, shift: false, accel: true,
          in_body_pane: input_pane_at?(px, py), word_selected: false, toolbar_press: false)
        raise "add-cursor: a Ctrl+click at (#{px}, #{py}) is outside the editing pane" unless caret.add_cursor?
        input_add_cursor(px, py)
      end

      # One scripted `click:x:y`, taking the route a real press takes (plan
      # 285, REVIEW 1698). In `Mode::Tree` that is `#tree_press_route`: a
      # press it hands to the tree outside the tree pane is dropped by
      # `#handle_tree_mouse`, so here it does nothing either, and a scenario
      # that scripts such a press shows a frame where nothing happened. In
      # `Mode::EditBody` it is `PressRoute.body_gesture`, whose click-away arms
      # leave the editor first (`#scripted_edit_body_click`).
      #
      # The routed modes, read off source on 2026-11-29 (plan 285 backlog,
      # the per-mode census): Tree and EditBody as above; Decorate,
      # DecorateBind and ShaderEdit through `#decorate_click`, as their own
      # updates take a press (a press in the shader source is the one
      # exception: a real one places a caret, which this does not); and
      # Find, Tasks, Search, Dictionary and Bell, whose own updates hand a
      # press to `#handle_click` (Tasks and Search first offer it to a
      # matrix drag, which replays a release under the threshold as this
      # same click); and the four mouse-opened popup menus, each through
      # the press arm its own update hands a real press to: ContextMenu
      # through `#context_menu_press!` (plan 285, Q18's scenario), and
      # SpellMenu, ViewMenu and SectionMenu through `#spell_menu_press!`,
      # `#view_menu_press!` and `#section_menu_press!` (MENUROUTE); and the
      # File menu through `#file_menu_press!` (FILEROUTE); and Settings'
      # rows below the form and its click-away through `#settings_press!`
      # (SETROUTE). Not the form itself: its raygui controls hit-test
      # raylib's own mouse in `#draw`, and no script can press it (plan 285's
      # remainder line; a decision for plan 283). Named
      # actions such as `spell-suggest:0` dispatch with the menu still open,
      # so only a click takes a real press's close-then-pick order. Every
      # other mode reads its own press in its own
      # `#update_*`, with a hit test of its own, and a click sent to
      # `#handle_click` there would land on the tree or the body under the
      # panel, which no hand can do. So it is refused, naming the mode
      # (burl-coordinator's ruling A, 2026-11-29); a mode is routed when a
      # scenario first needs it.
      HANDLE_CLICK_MODES = {Mode::Find, Mode::Tasks, Mode::Search, Mode::Dictionary, Mode::Bell}

      private def scripted_click(px : Int32, py : Int32) : Nil
        if decorating?
          decorate_click(px, py)
        elsif @mode == Mode::EditBody
          scripted_edit_body_click(px, py)
        elsif @mode == Mode::ContextMenu
          context_menu_press!(px, py)
        elsif @mode == Mode::SpellMenu
          spell_menu_press!(px, py)
        elsif @mode == Mode::ViewMenu
          view_menu_press!(px, py)
        elsif @mode == Mode::SectionMenu
          section_menu_press!(px, py)
        elsif @mode == Mode::FileMenu
          file_menu_press!(px, py)
        elsif @mode == Mode::Settings
          settings_press!(px, py)
        elsif @mode == Mode::Serve
          serve_scripted_click(px, py)
        elsif @mode == Mode::Proposals
          proposal_click!(px, py)
        elsif @mode == Mode::LineConflict
          line_conflict_press!(px, py)
        elsif @mode == Mode::Tree && tree_press_route(px, py, true, false) == PressRoute::TreePress::TreeMouse &&
              !@panes.tree.contains?(px, py)
          nil
        elsif @mode == Mode::Tree || HANDLE_CLICK_MODES.includes?(@mode)
          handle_click(px, py)
        else
          raise "click: a scripted click in #{@mode} mode is not routed; its own press handling is not reached" # rule:clickunrouted
        end
      end

      # A press while the caret is in the body, by the arms
      # `#update_edit_body` takes for the same gesture: a click-away leaves the
      # editor and then clicks (or presses the footer's target), a press on a dead strip only
      # leaves, and the rest reach `#handle_click` as before.
      private def scripted_edit_body_click(px : Int32, py : Int32) : Nil
        press = edit_body_press(px, py, true, false)
        case press.gesture
        when .ignore?
          update_editor_pointer(px, py, @mode == Mode::EditBody, false, clicking: true, held: true)
        when .leave_and_click?
          leave_body_editor_then { handle_click(px, py) }
        when .leave_and_press_footer?
          leave_body_editor_for_footer!(press.footer_target, px)
        when .leave?
          leave_body_editor!
        else
          handle_click(px, py)
        end
        nil
      end
    end
  end
end
