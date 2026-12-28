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
    # `clickable` defaults true, so every existing call site is an
    # ordinary action row and reads exactly as it did.
    #
    # A row that is *not* clickable still occupies its slot and is still
    # drawn -- it is skipped by the hit test alone. That split is the
    # whole feature: a section header, the spell menu's
    # "(no suggestions)" row, or a separator has to take up vertical
    # space, or the rows under it would be laid out on top of it, and it
    # has to be drawn, or it would be a mysterious gap. What it must
    # never do is respond to a pointer, because a header
    # that highlights on hover is claiming to be a verb.
    #
    # The alternative -- a separate `headings` array, or a nullable
    # `action` -- was rejected for the same reason `Entry` carries an
    # opaque action string in the first place: the widget's job is
    # "which row is a point in, and is that row live?", and one flat list
    # in drawn order is the smallest thing that can answer it. A second
    # array would mean every index in `bounds_for`, `index_at` and the
    # consumer's own drawing loop meaning something slightly different
    # depending on which list it came from.
    #
    # `chord` is the key that does the same thing, already spelled for
    # the platform ("Ctrl+S"), or nil for a row with none. The widget
    # only carries it: it owns no font and no keymap, so what the string
    # says and where it is drawn stay the consumer's. A nil chord is a
    # row exactly as it was before the field existed.
    #
    # `note` is a second, smaller line under the label, or nil for a row
    # with none. A row with a note is taller by `#note_height`, and a
    # press on either line is a press on the row. The widget only
    # carries the words and counts the height: the consumer draws them.
    record Entry, label : String, action : String, clickable : Bool = true, chord : String? = nil, note : String? = nil do
      # A row that is drawn and takes space but can never be clicked.
      # The action is empty rather than nullable so `entries[i].action`
      # stays a `String` for every consumer that dispatches by name --
      # and it is never reachable, because `index_at` never returns this
      # row's index for any point at all.
      def self.heading(label : String) : Entry
        new(label, "", clickable: false)
      end
    end

    record Bounds, x : Int32, y : Int32, w : Int32, h : Int32 do
      def contains?(px : Int32, py : Int32) : Bool
        px >= x && px < x + w && py >= y && py < y + h
      end
    end

    getter entries : Array(Entry)
    getter? open : Bool

    # Readable because a consumer that has to *place* this menu needs to
    # know how tall its rows will be before it hands them over. burl's
    # settings panel slides itself up to fit the window and counts this
    # strip in the height it slides by, which it cannot get from
    # `#menu_bounds` without first opening the menu at the position it is
    # trying to compute -- so it multiplies its own entry count by this
    # instead, rather than keeping a second copy of "a row is 22px".
    getter row_height : Int32

    # Readable for the same reason `row_height` is, one axis over: a
    # consumer that *draws* the labels needs to know how much room a row
    # gives one before it draws it. This widget deliberately owns no
    # font and no measuring, so it cannot shorten a label itself -- but
    # the number a shortener has to be handed is this one, and without a
    # getter every consumer keeps its own copy of the width it
    # constructed the menu with. burl had exactly that copy
    # (`Settings::RECENT_LABEL_MAX_CHARS`, 18 characters derived by hand
    # from 160px) and the two drifted in the only direction that
    # matters: the copy knew about the limit and the drawing did not, so
    # a label nothing had pre-shortened painted straight out of the box
    # (#342).
    # Writable so a consumer whose rows carry chords can fit the menu to its
    # widest row before opening it (#189): the widget owns no font to
    # measure with.
    property width : Int32

    # The row the keyboard has highlighted, or nil. It is nil on every
    # open, so a menu opened by the mouse draws exactly as it did before
    # the keyboard could drive it; the first Down or Up is what shows one.
    # A click ignores it: `#index_at` answers for the point alone.
    getter highlighted : Int32? = nil

    # How much taller a row with a note is than one without.
    getter note_height : Int32

    def initialize(@row_height : Int32 = 22, @width : Int32 = 160, @note_height : Int32 = 18)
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
      @highlighted = nil
    end

    def close : Nil
      @open = false
      @entries = [] of Entry
      @highlighted = nil
    end

    # Moves the highlight one clickable row down (`step` 1) or up (-1),
    # wrapping at either end and passing over headings. With nothing
    # highlighted yet, down lands on the first clickable row and up on
    # the last. A closed menu, or one with no clickable row, keeps nil.
    def move_highlight(step : Int32) : Nil
      return unless @open
      size = @entries.size
      start = @highlighted || (step > 0 ? -1 : size)
      size.times do |n|
        i = (start + step * (n + 1)) % size
        if @entries[i].clickable
          @highlighted = i
          return
        end
      end
    end

    # Drops the highlight and leaves the menu open. For a host whose
    # menu was just used by the pointer, so a row the keys lit earlier
    # does not stay lit beside the one clicked.
    def clear_highlight : Nil
      @highlighted = nil
    end

    # The highlighted row's action, or nil when no row is highlighted.
    def highlighted_action : String?
      @highlighted.try { |i| @entries[i].action }
    end

    # The height of one row: `row_height`, and `note_height` more when
    # the entry has a note.
    def height_of(entry : Entry) : Int32
      entry.note ? @row_height + @note_height : @row_height
    end

    # The height a menu of `entries` takes, for a consumer that places
    # the menu before it opens it.
    def height_for(entries : Array(Entry)) : Int32
      entries.sum { |entry| height_of(entry) }
    end

    def bounds_for(index : Int32) : Bounds
      above = height_for(@entries.first({index, 0}.max))
      Bounds.new(@x, @y + above, @width, @entries[index]?.try { |entry| height_of(entry) } || @row_height)
    end

    def menu_bounds : Bounds
      Bounds.new(@x, @y, @width, height_for(@entries))
    end

    # The entry index under `(px, py)`, or `nil` if the point isn't over
    # any *clickable* entry -- which covers "the menu is closed", "the
    # point is outside the menu", "it landed on a non-clickable row"
    # (see `Entry`), and "inside menu_bounds but past the last entry,"
    # which can't happen given `menu_bounds` is sized to exactly fit
    # `entries`, but is worth being nil-safe about rather than assuming.
    #
    # Non-clickable rows are skipped here rather than being excluded
    # from `entries`, which is what keeps every index in this class
    # meaning one thing: the i'th row in drawn order. `bounds_for(i)`
    # and a consumer's drawing loop agree with this method about which
    # row is which, and a header is simply a row no point is ever in.
    def index_at(px : Int32, py : Int32) : Int32?
      return nil unless @open
      @entries.each_index do |i|
        next unless @entries[i].clickable
        return i if bounds_for(i).contains?(px, py)
      end
      nil
    end

    # Resolves a click at `(px, py)`: the clicked entry's action, or
    # `nil` if the click missed every entry. Closes the menu either way
    # -- a click-away dismisses a context menu exactly like a real one,
    # and a click that did land on something is a completed interaction,
    # not one that leaves the menu hanging open for a second click.
    #
    # A press on a non-clickable row therefore dismisses, exactly as a
    # press outside the menu does, and that is a deliberate choice
    # rather than an oversight: distinguishing the two would mean a
    # third return case ("hit nothing, but stay open") for every
    # consumer to handle, to spare a header row a gesture that costs
    # nothing -- this menu closes with no side effect at all.
    def click(px : Int32, py : Int32) : String?
      return nil unless @open
      idx = index_at(px, py)
      action = idx ? @entries[idx].action : nil
      close
      action
    end
  end
end
