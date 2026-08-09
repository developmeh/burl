module RaylibWidgets
  # A floating menu of labelled actions at an arbitrary screen position --
  # raygui has no context-menu or menu-bar widget at all, so this is that
  # gap, hand-built once and reused for both shapes: a right-click context
  # menu (open at the cursor) and a menu-bar dropdown (open below a
  # label). Same widget either way; only where it opens differs.
  #
  # Entries carry an opaque `action` string rather than a callback --
  # deliberately, so a consumer can dispatch through its own single
  # table of named actions (e.g. burl's `actions` in `ui.cr`) instead of
  # this class holding `Proc` references into application state it has
  # no business knowing about. Keeps this a pure hit-testing/geometry
  # widget: it decides *which* entry a click landed on, never *what
  # happens* when it does.
  class PopupMenu
    record Entry, label : String, action : String

    record Bounds, x : Int32, y : Int32, w : Int32, h : Int32 do
      def contains?(px : Int32, py : Int32) : Bool
        px >= x && px < x + w && py >= y && py < y + h
      end
    end

    getter entries : Array(Entry)
    getter? open : Bool

    def initialize(@row_height : Int32 = 22, @width : Int32 = 160)
      @entries = [] of Entry
      @x = 0
      @y = 0
      @open = false
    end

    def open_at(x : Int32, y : Int32, entries : Array(Entry)) : Nil
      @x = x
      @y = y
      @entries = entries
      @open = true
    end

    def close : Nil
      @open = false
      @entries = [] of Entry
    end

    def bounds_for(index : Int32) : Bounds
      Bounds.new(@x, @y + index * @row_height, @width, @row_height)
    end

    def menu_bounds : Bounds
      Bounds.new(@x, @y, @width, @entries.size * @row_height)
    end

    # The entry index under `(px, py)`, or `nil` if the point isn't over
    # any entry (including "the menu is closed" and "inside menu_bounds
    # but past the last entry," which can't happen given `menu_bounds`
    # is sized to exactly fit `entries`, but is worth being nil-safe
    # about rather than assuming).
    def index_at(px : Int32, py : Int32) : Int32?
      return nil unless @open
      @entries.each_index do |i|
        return i if bounds_for(i).contains?(px, py)
      end
      nil
    end

    # Resolves a click at `(px, py)`: the clicked entry's action, or
    # `nil` if the click missed every entry. Closes the menu either way
    # -- a click-away dismisses a context menu exactly like a real one,
    # and a click that did land on something is a completed interaction,
    # not one that leaves the menu hanging open for a second click.
    def click(px : Int32, py : Int32) : String?
      return nil unless @open
      idx = index_at(px, py)
      action = idx ? @entries[idx].action : nil
      close
      action
    end
  end
end
