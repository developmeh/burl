require "./app"
require "./context_section"

module Burl
  module UI
    # **The CONTEXT section header's right-click menu** (#494, note 81
    # §11 item 8 as decided by §14 Q5): `Show 5 / 10 / 20 / all`, writing
    # the same per-section setting the settings panel's rows show.
    #
    # ## Why this is not `app_context_menu.cr`
    #
    # That file is the *tree's* right-click menu, and reusing it was
    # considered and refused. `#open_context_menu_at` opens with
    # `return unless id = tree_item_at(px, py)`, selects the row it
    # found, and clamps itself into `@tree_pane_width` -- three tree
    # assumptions in nine lines. More decisively, every entry in that
    # menu acts on *the selected note*, which the file itself calls
    # `EditController`'s only notion of a target. **These entries act on
    # a region id**, which is a different kind of thing entirely and is
    # the same reason #494 keys its setting by region id rather than by
    # position.
    #
    # burl has answered this question twice already and both times the
    # same way: `Mode::SpellMenu` (#115) and `Mode::ViewMenu` (#403,
    # #441) are each their own mode rather than a second `ContextMenu`
    # state, and `app.cr`'s enum records why -- "different trigger,
    # different pane". `ViewMenu` is already a CONTEXT-column menu. This
    # is the third instance of a shape, not a fourth answer.
    #
    # What *is* reused is `RaylibWidgets::PopupMenu`, which is the right
    # unit: its own header says it is pure hit-testing and geometry,
    # "only where it opens differs", and #481 made it three placements by
    # adding a second instance rather than teaching the widget nesting. A
    # section header is a fourth placement and a fourth instance costs
    # the widget nothing.
    #
    # ## An entry is a name, not a callback
    #
    # `app_context_menu.cr`'s rule, kept here: every entry's action is a
    # key in `#build_actions`' table, so this menu cannot do anything a
    # scripted step cannot -- which is what makes the whole feature
    # photographable by a render scenario with no interactive user.
    #
    # The four actions are zero-argument like every other entry in that
    # table, and the section they act on is `@section_menu_id` rather
    # than something encoded in the action name. That is the tree menu's
    # own shape -- its entries say `Delete`, not `delete note 7` -- and
    # it keeps the table at four entries instead of four per section.
    @[Part("window")]
    class App
      # The section this menu was opened for, or nil when it is closed.
      #
      # A region id rather than a `ContextSection`, deliberately: the
      # struct is a value built fresh from live state on every frame, and
      # holding one across the life of an open menu would be holding a
      # snapshot of a list that can change underneath it. The id is the
      # thing that is stable -- which is #492's whole argument.
      @section_menu_id : String? = nil

      # The menu itself, a second `PopupMenu` instance on #481's
      # precedent. Declared here with its default rather than in
      # `App#initialize` for `@context_menu`'s reason: Crystal applies an
      # ivar's default from whichever reopened body declares it, and this
      # one belongs with the surface it serves.
      @section_menu : RaylibWidgets::PopupMenu = RaylibWidgets::PopupMenu.new(
        row_height: CONTEXT_MENU_ROW_H, width: CONTEXT_MENU_WIDTH)

      # The action names, built by a method for `App.format_action`'s
      # reason: the menu's entries and `#build_actions`' keys come from
      # one expression, so the menu cannot name an action the table does
      # not have.
      def self.section_rows_action(rows : Int32?) : String
        "context-rows-#{rows.nil? ? "all" : rows}"
      end

      # `[x] 5` / `[ ] 10`, on the format menu's own markers.
      #
      # The marker is read from the setting rather than from the section
      # that was clicked, which matters for `all`: a list shorter than
      # its bound looks identical at 5 and at 20, and the menu must still
      # say which one is in force.
      def section_rows_label(id : String, rows : Int32?) : String
        current = @settings.context_section_rows_for(id)
        marker = rows == current ? CONTEXT_MENU_FORMAT_ON : CONTEXT_MENU_FORMAT_OFF
        marker + (rows.nil? ? "all" : rows.to_s)
      end

      # Right-click on a bounded section's header: open the menu under
      # the pointer.
      #
      # **Only over a bounded section.** REFLOW, EXTENSION, TODO and
      # TASKS have no bound to configure -- `ContextSection#bounded?` is
      # what says so, and it is the same predicate that decides whether
      # the header carries a count at all. Offering `Show 5` over a form
      # would be the inert control this project's own settings-panel note
      # tells surfaces not to ship: a widget that looks like it does
      # something and does not.
      def open_section_menu_at(px : Int32, py : Int32) : Bool
        return false unless section = context_section_header_at(px, py)
        return false unless section.bounded?
        entries = Settings::CONTEXT_SECTION_ROW_CHOICES.map do |rows|
          value = rows == Settings::CONTEXT_SECTION_ROWS_ALL ? nil : rows
          RaylibWidgets::PopupMenu::Entry.new(
            section_rows_label(section.id, value), App.section_rows_action(value))
        end
        # Clamped into the CONTEXT pane and above the footer, which is
        # the pair `#open_context_menu_at`, `#open_spell_menu_at` and
        # `#open_view_menu_at` all clamp into and for the identical
        # reason: the render harness fails any frame with ink outside its
        # declared regions, and this column's region stops at
        # `#content_h`.
        #
        # The left edge is clamped to `@context_pane_x` rather than to
        # the pointer, because at 170 -- the column's minimum -- a
        # `CONTEXT_MENU_WIDTH` of 170 is the whole column, so there is
        # exactly one x it can open at and no arithmetic to get wrong.
        x = px.clamp(@context_pane_x, {@window_w - CONTEXT_MENU_WIDTH, 0}.max)
        y = py.clamp(0, {content_h - entries.size * CONTEXT_MENU_ROW_H, 0}.max)
        @section_menu.open_at(x, y, entries)
        @section_menu_id = section.id
        @mode = Mode::SectionMenu
        true
      end

      # One frame of the open menu -- escape, then this frame's press --
      # `#update_view_menu`'s shape exactly.
      def update_section_menu : Nil
        escaped = dispatch_keys(Keys::Chain::SectionMenuCommit) do |row|
          close_section_menu
          traced!(row)
          true
        end
        return if escaped
        return if update_popup_keys

        return unless Raylib::MouseButton::Left.pressed?
        section_menu_press!(Raylib.get_mouse_x, Raylib.get_mouse_y)
      end

      # A press at (mx, my) while the menu is open: the real press, from
      # `#update_section_menu`, and a scripted `click:x:y` (`#scripted_click`),
      # so both take one path (MENUROUTE).
      private def section_menu_press!(mx : Int32, my : Int32) : Nil
        action = @section_menu.click(mx, my)
        # No `close_section_menu` here when an entry was hit: the action
        # closes it, so that a real click and a scripted dispatch of the
        # same action leave the app in the same state. Closing it here as
        # well would make the mouse path close it twice and the scripted
        # path not at all.
        unless action
          close_section_menu
          return
        end
        pick_section_menu_row!(action)
      end

      # A row picked by a click or by Return. The action closes the menu
      # itself, as `#set_section_rows!` does.
      private def pick_section_menu_row!(action : String) : Nil
        unless act = @actions[action]?
          raise "burl: section menu entry #{action.inspect} has no matching action"
        end
        act.call
      end

      # The verb behind `App.section_rows_action`. **The one writer**
      # that both ways in go through, which is what makes §14 Q5's "they
      # write the same per-section setting" true by construction rather
      # than by two call sites agreeing.
      #
      # **It acts on the section whose menu is open**, `@section_menu_id`,
      # which is the tree menu's own shape said about a different target:
      # its entries act on the selected note and say `Delete`, not
      # `delete note 7`. That keeps all four actions zero-argument, keeps
      # the table at four entries instead of four per section, and keeps
      # `#build_actions`' "no back door" rule -- dispatched with no menu
      # open, the id is nil and this does nothing, so a named action
      # cannot reach a section nobody pointed at.
      #
      # It is also what makes the feature scriptable, which is not a
      # side benefit but the reason the indirection is *this* one. A
      # `BURL_UI_SCRIPT` step cannot press a real mouse button, so
      # `update_section_menu`'s `Left.pressed?` is unreachable from a
      # scenario; `right-click:x:y` then `context-rows-all` is the same
      # two events a person generates, through the same two methods.
      # An earlier draft passed the id in a field set only around
      # `act.call`, which was correct for the mouse and left the action
      # inert for every script -- caught by `links-out-rows-all` failing
      # with the menu still open.
      def set_section_rows!(rows : Int32?) : Nil
        id = @section_menu_id
        close_section_menu
        return unless id
        @settings.set_context_section_rows!(id, rows)
        @settings.save
        # The section just got shorter or taller, so an offset that was
        # valid a moment ago may now be past the end of the column.
        update_context_scroll!
      end

      # Back to the tree, not to the editor -- `#close_view_menu`'s
      # reasoning, and here it is simpler: a right-click in this column
      # does not enter the editor in the first place.
      def close_section_menu : Nil
        @section_menu.close
        @section_menu_id = nil
        @mode = Mode::Tree
      end

      def draw_section_menu : Nil
        draw_popup_menu(@section_menu)
      end

      # The menu's rectangle, for its kit declaration (`#host_panel_bounds`,
      # #571 slice 4), which is what `#modal_overlay_bounds` reads.
      def section_menu_bounds : Tuple(Int32, Int32, Int32, Int32)?
        popup_bounds(@section_menu)
      end
    end
  end
end
