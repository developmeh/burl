module Burl
  module UI
    # Down, Up and Return in the four menus a mouse opens: the tree's
    # context menu, the spelling menu, a CONTEXT section's rows menu and
    # the task view menu (plan 285 backlog, approved by Paul 2026-10-17 as
    # frames m1-m4 there). They move the File menu's keyboard highlight
    # (`PopupMenu#move_highlight`) and pick a row exactly as a click on it
    # would. Right and Left open and close the context menu's submenus
    # (#481, #483); Paul's answers to items 2 and 3 of that review set
    # what a submenu opened from the keys highlights and what Escape
    # closes.
    #
    # The keys dispatch named actions, `popup-down` and the rest, because
    # `BURL_UI_SCRIPT` presses no keys: a scenario drives the same action
    # a key does.
    class App
      # The menu the keys act on, or nil when none of the four is open. A
      # context submenu comes before its parent because it is drawn on top
      # of it, which is the order a click resolves them in too.
      private def keyboard_popup : RaylibWidgets::PopupMenu?
        case @mode
        when Mode::ContextMenu then @context_submenu.open? ? @context_submenu : @context_menu
        when Mode::SpellMenu   then @spell_menu
        when Mode::SectionMenu then @section_menu
        when Mode::ViewMenu    then @view_menu
        end
      end

      # One frame's keys for whichever of the four is open, read after its
      # Escape. True when Return or Enter was pressed, which ends the
      # frame's handling the way a click does.
      private def update_popup_keys : Bool
        if Raylib::KeyboardKey::Enter.pressed? || Raylib::KeyboardKey::KpEnter.pressed?
          @actions["popup-enter"].call
          return true
        end
        @actions["popup-down"].call if key_repeated?(Raylib::KeyboardKey::Down)
        @actions["popup-up"].call if key_repeated?(Raylib::KeyboardKey::Up)
        @actions["popup-right"].call if Raylib::KeyboardKey::Right.pressed?
        @actions["popup-left"].call if Raylib::KeyboardKey::Left.pressed?
        false
      end

      def popup_move_highlight!(step : Int32) : Nil
        keyboard_popup.try(&.move_highlight(step))
      end

      # Return: the highlighted row, picked as a click on it picks it. With
      # nothing highlighted it does nothing and the menu stays open, as the
      # File menu's Return does.
      def popup_enter! : Nil
        return unless menu = keyboard_popup
        return unless action = menu.highlighted_action
        case @mode
        when Mode::ContextMenu then pick_context_menu_row!(action, submenu: menu == @context_submenu)
        when Mode::SpellMenu   then pick_spell_menu_row!(action)
        when Mode::SectionMenu then pick_section_menu_row!(action)
        when Mode::ViewMenu    then pick_view_menu_row!(action)
        end
      end

      # Right on a highlighted submenu row of the context menu opens that
      # submenu, as Return does. Anywhere else it does nothing.
      def popup_right! : Nil
        return if @mode != Mode::ContextMenu || @context_submenu.open?
        return unless action = @context_menu.highlighted_action
        open_context_submenu_from_keys!(action) if CONTEXT_SUBMENU_ACTIONS.includes?(action)
      end

      # A submenu the keys open starts on its first row, so the highlight
      # shows the keys have moved into it (Paul, 2026-10-17, plan 285 menu
      # review item 2). One opened by a click starts with none, as it
      # draws today.
      private def open_context_submenu_from_keys!(action : String) : Nil
        open_context_submenu!(action)
        @context_submenu.move_highlight(1)
      end

      # Left closes an open context submenu and leaves the menu open, with
      # the row the submenu came from still highlighted. Escape does the
      # same while a submenu is open (`#update_context_menu`).
      def popup_left! : Nil
        return unless @mode == Mode::ContextMenu && @context_submenu.open?
        @context_submenu.close
      end
    end
  end
end
