require "./app"
require "./app_bell_to_accept"
require "./to_accept_face"

module Burl
  module UI
    # The File menu's row to the To accept page (REVIEW 3101, frame
    # au-02): `Read and accept (N)...`, with one line under it.
    #
    # - The row is there while the last read found a text the page would
    #   list, and absent at zero. A press opens the page and accepts
    #   nothing.
    # - The list is the bell's (`#to_accept_ask!`), read off the frame.
    #   It is asked for when a notebook opens and when the menu opens, so
    #   the menu knows the number without the bell having been opened.
    # - An open menu never gains, loses or moves a row. A read that lands
    #   while the menu is up changes only the number in a row already
    #   there; a row that should come or go does so at the next opening.
    #   So the row can be there with nothing left, and the page it opens
    #   then says that nothing waits.
    @[Part("window")]
    class App
      ACCEPT_MENU_ACTION = "open-to-accept"
      ACCEPT_MENU_NOTE   = "Assistants and recipes wait"
      # The size of the line under a menu row's label.
      MENU_NOTE_PX = 13

      # How many texts the page would list, as the last read found: the
      # guidance and recipe rows that are not put off. Zero before the
      # first read of a notebook has landed.
      def accept_menu_count : Int32
        state = to_accept_state || return 0
        list = state[1].list
        list.guidance.size + list.recipes.size
      end

      # The row, or nil while nothing waits.
      private def accept_menu_entry : RaylibWidgets::PopupMenu::Entry?
        count = accept_menu_count
        return nil if count.zero?
        RaylibWidgets::PopupMenu::Entry.new(ToAcceptFace.read_and_accept(count), ACCEPT_MENU_ACTION, note: ACCEPT_MENU_NOTE)
      end

      # The notebook the first ask below was made for.
      @accept_menu_asked : Burl::Database? = nil

      # Asks for the list once for each notebook that opens, on its first
      # frame, so the menu knows the number before anybody opens the bell.
      def accept_menu_first_ask! : Nil
        return if @accept_menu_asked.try(&.same?(@db))
        @accept_menu_asked = @db
        to_accept_ask!
      end

      # Asks for the list unless the one held is current or a read is out.
      # Only for a notebook whose first frame has asked: drawing a frame
      # of it is what makes a window a person's.
      private def accept_menu_ask! : Nil
        return unless @accept_menu_asked.try(&.same?(@db))
        to_accept_ask!
      end

      # Run on every frame the File menu is up: the number in the row
      # follows the last read. No row is added, taken away or moved, and
      # a count of zero leaves the row as it reads.
      private def sync_accept_menu_row! : Nil
        count = accept_menu_count
        return if count.zero?
        entries = @file_menu.entries
        index = entries.index { |entry| entry.action == ACCEPT_MENU_ACTION } || return
        label = ToAcceptFace.read_and_accept(count)
        entries[index] = entries[index].copy_with(label: label) unless entries[index].label == label
      end

      # The width a menu needs for the widest line under a label, zero
      # when no row has one.
      private def menu_note_width(rows : Array(RaylibWidgets::PopupMenu::Entry)) : Int32
        rows.max_of? do |entry|
          note = entry.note
          note ? MENU_LABEL_PAD + measure_text(note, MENU_NOTE_PX) + MENU_LABEL_PAD + 1 : 0
        end || 0
      end

      # Draws the line under a row's label, in the grey of a hint. One
      # that does not fit the menu is shortened and recorded, as a label
      # is.
      private def draw_popup_note(menu : RaylibWidgets::PopupMenu, b : RaylibWidgets::PopupMenu::Bounds, note : String) : Nil
        drawn = Footer.truncate(note, menu.width - MENU_LABEL_PAD - 1) { |s| measure_text(s, MENU_NOTE_PX) }
        @menu_overflow << note unless drawn == note
        draw_text(drawn, b.x + MENU_LABEL_PAD, b.y + menu.row_height, MENU_NOTE_PX, Chrome.hint)
      end
    end
  end
end
