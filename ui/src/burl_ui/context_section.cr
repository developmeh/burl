module Burl
  module UI
    # **One CONTEXT section's shape** (#493, note 81 §11 item 2 as
    # amended by §14).
    #
    # `app_context_pane.cr`, `app_attachments.cr`, `app_todo_context.cr`
    # and `app_code.cr` each owned their own geometry: four files that
    # each knew how tall a section is, where its rows start, and what its
    # heading says. Note 81 §13 calls replacing that "the refactor's
    # first cut", and this is the shape it is cut to -- an **id**, a
    # **bound**, **collapse** and **overflow**, and nothing else.
    #
    # Its own raylib-free file on the `regions.cr` / `icon_picker.cr` /
    # `link_picker.cr` precedent, and for the reason those state:
    # `checks.burl-ui-spec` runs `crystal spec` with no raylib-cr
    # vendored, no GPU and no display, so everything here is covered by
    # ordinary specs. That matters more than usual for a section, because
    # the states worth asserting -- a bound with nothing over it, a bound
    # with exactly one row over it, a collapsed section that still counts
    # -- are combinatorial, and photographing every one of them would
    # cost a golden apiece for arithmetic no golden is a good test of.
    #
    # ## What is deliberately not here
    #
    # **No pixels and no row height.** Every method that could take one
    # takes it as an argument (`#height`), because this column's row grid
    # is `App::ROW_HEIGHT` and a copy of that number here would be a
    # second place for it to drift from the glyphs.
    #
    # **No note, no query, no list.** A section is told how many rows
    # exist (`total`), never handed them. That is what lets one shape
    # serve BACKLINKS -- a list of note titles -- and REFLOW, which is
    # three control rows and no list at all: the difference between them
    # is `bound`, and nothing else about them differs.
    #
    # **No state ownership.** `collapsed` and `expanded` arrive as
    # values. Where they are kept is `app_context_pane.cr`'s problem, and
    # keeping them out of here is what makes every method below a pure
    # function of five fields.
    struct ContextSection
      # The region id from #492 -- `context.backlinks` and its eight
      # siblings. The section's identity for every purpose: the rectangle
      # `#context_section_regions` declares under it, the key #494's row
      # count is stored against, and the target ADR-0024 binds a
      # decoration to.
      #
      # **Not positional**, which is the whole of note 81 §5: a binding
      # must survive a restart and still name the same region, and an id
      # derived from a section's place in the column would move the day
      # somebody inserts one above it.
      getter id : String

      # What the header says, before the chevron and the count:
      # `BACKLINKS`, `ATTACHMENTS`, `LINKS OUT`. Upper case because that
      # is what this column's 12px section face has always drawn, not
      # because anything here upcases it.
      getter label : String

      # How many rows of content exist -- **before** the bound, so that
      # the count in the header can say `(12)` while five rows are drawn.
      # A section with none draws the `(none)` placeholder instead.
      getter total : Int32

      # The row bound, or nil for a section that has none.
      #
      # `nil` is not "unlimited" as a special value of a number; it is a
      # different kind of section. Note 81 §3 says every CONTEXT *list*
      # is bounded, and the three mode-gated sections are not lists --
      # REFLOW is a label and two control rows, TODO is a form. There is
      # nothing to bound, no overflow to expand, and no count to draw,
      # which is exactly what §11 item 2 means by "**a count only where
      # the list is bounded**".
      #
      # Clamped to at least 1 on construction. A bound of zero would draw
      # a header, no rows, and `... N more` under it -- a section that
      # shows nothing and offers to show more -- which is a state no
      # caller wants and #494's menu (`Show 5 / 10 / 20 / all`) cannot
      # ask for.
      getter bound : Int32?

      # Whether the chevron is closed: header only, no rows, no
      # placeholder, no overflow row.
      #
      # The count stays on a collapsed header, deliberately. A collapsed
      # `v BACKLINKS (12)` reading `> BACKLINKS` would take away the one
      # fact that tells the reader whether opening it is worth the
      # pixels -- and the count is the reason a section is collapsible in
      # the first place.
      getter? collapsed : Bool

      # Whether the overflow row has been clicked: every row drawn, no
      # `... N more` under them.
      #
      # **Collapsing resets it**, which is why there is no "show less"
      # row and why this is not a one-way door. `#collapse` clears it, so
      # the chevron is the way back to the bound -- one affordance doing
      # two jobs rather than a second control that appears only after the
      # first has been used. Note 81 §11 item 2 specifies the expansion
      # and says nothing about its inverse; this is the reading that adds
      # no widget.
      getter? expanded : Bool

      # Rows the section draws under its list that are not list rows.
      #
      # ATTACHMENTS' `+ add file` is the only one today: an offer, not an
      # attachment, drawn whether the list is empty or not and never
      # counted by the header. It is a field rather than something the
      # caller adds to a height, because the moment it is added outside
      # this shape the hit test and the drawing are computing the
      # section's height from two different expressions -- which is the
      # four-files-own-their-own-geometry problem this file exists to
      # end.
      #
      # Hidden by a collapse like everything else under the header. An
      # `+ add file` row under a closed chevron would be a control
      # belonging to a section that is not on screen.
      getter trailing_rows : Int32

      # The number in the header, or nil for a header with none.
      #
      # Defaults to `total` for a bounded list -- which is §11 item 2's
      # "a count only where the list is bounded", and is what BACKLINKS,
      # ATTACHMENTS and LINKS OUT all get without asking.
      #
      # **TASKS is the one caller that passes its own**, and it is worth
      # saying why rather than treating it as an escape hatch. Its
      # `TASKS (7)` counts *tasks in the note*, not rows in the section:
      # the section has two rows whatever the number says, because #180's
      # panel is where tasks are listed and a second list here would be a
      # second answer to the same question in 158 pixels of column. So
      # the count and the rows are genuinely about different things,
      # which no derivation from `total` can express, and the honest
      # shape is a field rather than a rule with an exception in it.
      #
      # An explicit count on an unbounded section is therefore allowed,
      # and an explicit `nil` on a bounded one suppresses the derived
      # count -- neither has a caller today, and both fall out of the
      # field rather than being designed in.
      getter count : Int32?

      def initialize(@id : String, @label : String, @total : Int32,
                     bound : Int32? = nil, @collapsed : Bool = false,
                     @expanded : Bool = false, @trailing_rows : Int32 = 0,
                     count : Int32? = nil)
        @total = 0 if @total < 0
        @trailing_rows = 0 if @trailing_rows < 0
        @bound = bound.nil? ? nil : {bound, 1}.max
        @count = count.nil? && !@bound.nil? ? @total : count
      end

      # Is this a bounded list, as opposed to a fixed section of
      # controls?
      def bounded? : Bool
        !@bound.nil?
      end

      # How many rows of real content are drawn.
      #
      # Everything for an unbounded section or an expanded one; the bound
      # otherwise; none at all while collapsed.
      def shown_rows : Int32
        return 0 if collapsed?
        b = @bound
        return @total if b.nil? || expanded?
        {@total, b}.min
      end

      # Is there an `... N more` row under the bound?
      #
      # Four ways to be false and they are all real states: collapsed
      # (nothing is drawn), unbounded (there is no bound to exceed),
      # already expanded (the rows are all there), and a list that simply
      # fits.
      def overflow? : Bool
        b = @bound
        return false if collapsed? || b.nil? || expanded?
        @total > b
      end

      # How many rows the overflow row is offering, or zero when there is
      # no overflow row. Counted off the bound rather than off
      # `#shown_rows` so that the two cannot disagree.
      def overflow_count : Int32
        return 0 unless overflow?
        @total - @bound.not_nil!
      end

      # Does this section draw the `(none)` placeholder?
      #
      # An empty section still costs a row, which is this column's oldest
      # behaviour and is not changed here: `(none)` is the answer to
      # "what is attached", and a section that vanished when empty would
      # make its absence and its emptiness the same picture.
      #
      # An **unbounded** empty section gets one too, which is the case
      # worth stating: it does not arise today, because the three
      # unbounded sections are controls that are never empty, and it is
      # the honest answer if one ever is.
      def placeholder? : Bool
        !collapsed? && @total.zero?
      end

      # Rows under the header: the content, the overflow row if there is
      # one, the placeholder if the section is empty.
      #
      # The placeholder and the overflow row are mutually exclusive
      # without being written as a case: a section with no rows cannot
      # exceed a bound of at least 1.
      def body_rows : Int32
        return 0 if collapsed?
        shown_rows + (overflow? ? 1 : 0) + (placeholder? ? 1 : 0) + @trailing_rows
      end

      # Every row the section occupies, its header included. Always at
      # least 1: a collapsed section is its header.
      def rows : Int32
        1 + body_rows
      end

      # The section's height at a given row height, **excluding** the air
      # between it and the section below.
      #
      # The gap is the caller's, and #492's region rectangles are the
      # reason it is not folded in here: nothing is drawn in it, so a
      # section that owned it would let a decoration tint the seam.
      def height(row_height : Int32) : Int32
        rows * row_height
      end

      # The header as it is drawn: `v BACKLINKS (12)`.
      #
      # **ASCII `v ` and `> `, not `▾`.** The mockup and note 81 both
      # write the chevron as `▾`, and this column does not: #260 is why
      # burl-ui cannot draw arbitrary glyphs, and `CONTEXT_HEADER_LABEL`'s
      # own comment already picked the substitution -- *"the tree already
      # spells that pair `v `/`> ` (app_draw.cr's row markers), so when a
      # collapse gesture lands this header gains a `v`"*. This is that
      # gesture landing, so it gains exactly that `v`.
      #
      # A count only where the list is bounded (§11 item 2), and only
      # where there is something to count. `(0)` over a `(none)` row
      # would be the same fact twice, which is the rule the three list
      # sections already kept before they had a bound.
      def header_text : String
        chevron = collapsed? ? "> " : "v "
        n = @count
        return "#{chevron}#{@label}" if n.nil? || n.zero?
        "#{chevron}#{@label} (#{n})"
      end

      # The overflow row's text, or nil when there is no overflow row.
      #
      # `...` rather than `…` for #260's reason again, and the same
      # substitution the file browser's own truncation makes.
      def overflow_text : String?
        return nil unless overflow?
        "... #{overflow_count} more"
      end

      # The row offset of the overflow row within the section, counting
      # the header as row 0 -- which is where a click on `... N more`
      # has to land for `#expand` to be the right answer.
      def overflow_row : Int32?
        return nil unless overflow?
        1 + shown_rows
      end

      # Which content row a click at `row` lands on, or nil.
      #
      # `row` counts from the header at 0, the way `#overflow_row`
      # reports. Returns nil for the header, for the placeholder, for the
      # overflow row and for anything past the section -- so a caller can
      # ask this one question instead of open-coding the grid, which is
      # the arithmetic that was in four files.
      def content_row_at(row : Int32) : Int32?
        return nil if row < 1
        index = row - 1
        return nil if index >= shown_rows
        index
      end

      # The first trailing row's offset within the section, or nil when
      # there are none. Counts the header as row 0, like `#overflow_row`
      # and `#content_row_at`.
      def first_trailing_row : Int32?
        return nil if collapsed? || @trailing_rows.zero?
        1 + shown_rows + (overflow? ? 1 : 0) + (placeholder? ? 1 : 0)
      end

      # Which trailing row a click at `row` lands on, or nil. Zero is
      # ATTACHMENTS' `+ add file`.
      def trailing_row_at(row : Int32) : Int32?
        return nil unless first = first_trailing_row
        index = row - first
        return nil if index < 0 || index >= @trailing_rows
        index
      end

      # The same section with its chevron closed. Clears `expanded`, so
      # reopening it returns to the bound -- see `expanded?`.
      def collapse : ContextSection
        with_state(collapsed: true, expanded: false)
      end

      def expand_rows : ContextSection
        with_state(collapsed: @collapsed, expanded: true)
      end

      # The chevron, which is a toggle rather than two verbs.
      def toggle_collapsed : ContextSection
        collapsed? ? with_state(collapsed: false, expanded: false) : collapse
      end

      # One constructor call for every transition, so that a field added
      # to this shape cannot be dropped by one of them. `trailing_rows`
      # was: the three transitions each rebuilt the section positionally
      # and would have silently lost ATTACHMENTS' `+ add file` row the
      # first time somebody collapsed and reopened the section.
      private def with_state(collapsed : Bool, expanded : Bool) : ContextSection
        ContextSection.new(@id, @label, @total, @bound, collapsed, expanded,
          @trailing_rows, @count)
      end
    end
  end
end
