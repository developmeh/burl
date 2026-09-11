module Burl
  module UI
    # The saved-view band at the top of the outline column (#507, W1-C):
    # every smart view in the file, above a divider, collapsible, and
    # expanding **in place** to show its own filters.
    #
    # ## Why this is not part of `@tree`
    #
    # A smart view is a `notes` row of `Note::VIEW_FORMAT`, and #500
    # hides it from every selection surface through one predicate:
    # `Notes#all` builds the tree, `Notes#children` is what the tree
    # verbs walk for a note's neighbours, and both carry `NOT_A_VIEW`.
    # The comment on it says what to do when a third place wants views:
    # *"Add a third reader here, never a third predicate"*. `Notes#views`
    # is that reader and this band is its only caller.
    #
    # Putting views into `@tree.items` instead would have re-opened the
    # hazard #500 closed, and note 104 carries the trace: a kept view
    # sorts after every root that existed, an assistant creates a note
    # after it, `EditController#indent_selected` reparents under
    # `siblings[idx - 1]` -- and `TreeView` buckets a note whose parent
    # is a key with no item and **never visits it**. No error, no log,
    # the row is simply not emitted and the note is reachable only by id
    # from MCP. Drawing views beside the tree rather than inside it keeps
    # step two of that chain impossible rather than newly guarded.
    #
    # What it costs is stated rather than hidden: this band is not a
    # `TreeView`, so it does not inherit drag-to-reorder. #507 puts view
    # ordering out of scope explicitly, and the day it is in scope this
    # is where it is spent.
    #
    # ## Why a struct with no raylib in it
    #
    # `ContextSection`'s reason (#493), unchanged: the rows, the hit
    # grid and the zones are arithmetic, and arithmetic that only a
    # golden can check is arithmetic nothing checks at 800x450. The draw
    # asks this for its rows and the click asks it for its zones, so the
    # picture and the hit test cannot disagree about where a chevron
    # ends.
    struct ViewsBand
      # One saved view as the band draws it. `clauses` is already in the
      # words FILTERS uses -- this struct is not the place that decides
      # what a scope or a kind is called, because there is already a
      # place, and two would drift.
      record Entry, id : Int64, title : String, clauses : Array(String), expanded : Bool

      # One drawn line. `clause` separates a view's own row -- which
      # carries a chevron and an `x` -- from the filter lines under it,
      # which carry neither.
      record Row, view_id : Int64, text : String, clause : Bool

      # What the pointer is on. Three, because AC 6 and AC 7 are
      # deliberately different gestures: expanding a view shows its
      # filters *without selecting it*, so the chevron cannot be the
      # row.
      enum Zone
        Chevron
        Remove
        Row
      end

      # The tree's own chevrons, so a band row and a note row read as
      # the same kind of thing.
      MARKER_EXPANDED  = "v "
      MARKER_COLLAPSED = "> "
      CLAUSE_INDENT    = "    "
      REMOVE           = "x"

      getter entries : Array(Entry)

      def initialize(@entries : Array(Entry))
      end

      def empty? : Bool
        @entries.empty?
      end

      # Every drawn line, top to bottom. A collapsed view is one line; an
      # expanded one is its own line and then its filters, which is what
      # "expanding in place" means as arithmetic.
      def rows : Array(Row)
        lines = [] of Row
        @entries.each do |entry|
          marker = entry.expanded ? MARKER_EXPANDED : MARKER_COLLAPSED
          lines << Row.new(entry.id, "#{marker}#{entry.title}", false)
          next unless entry.expanded
          entry.clauses.each do |clause|
            lines << Row.new(entry.id, "#{CLAUSE_INDENT}#{clause}", true)
          end
        end
        lines
      end

      def row_count : Int32
        rows.size
      end

      # The pixels the band takes out of the column, divider included.
      #
      # **Zero when there are no views**, rather than the height of a
      # divider over nothing: a file nobody has saved a view in pays
      # nothing for this feature, which is the same bargain `#icon_cell_w`
      # struck for the tree's icon gutter (#328).
      def height(row_height : Int32, divider_h : Int32) : Int32
        return 0 if empty?
        row_count * row_height + divider_h
      end

      # The row `index` lines down, or nil past the end. Nil rather than
      # a clamp: a click below the last view is a click on nothing, and
      # clamping it would select the bottom view from anywhere in the
      # column.
      def row_at(index : Int32) : Row?
        return nil if index < 0
        rows[index]?
      end

      # Which part of `row` the pointer at `px` is on.
      #
      # Bounds rather than widths, and passed in rather than computed
      # here, because the band draws with the column's own pad and the
      # `x`'s target is measured off the drawn glyph (`#searches_remove_w`
      # does the same in the CONTEXT column, for the same reason: a 5px
      # character is not a 5px click target).
      #
      # A filter line is `Row` whatever `px` says. It has no chevron and
      # no `x` to hit, and clicking one selecting its view is the kind
      # thing to do with a click that means something obvious.
      def self.zone(row : Row, px : Int32, chevron_right : Int32, remove_left : Int32) : Zone
        return Zone::Row if row.clause
        return Zone::Remove if px >= remove_left
        return Zone::Chevron if px < chevron_right
        Zone::Row
      end
    end
  end
end
