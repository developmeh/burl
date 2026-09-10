require "./spec_helper"
require "../src/burl_ui/context_section"

# The one CONTEXT section shape (#493, note 81 §11 item 2).
#
# Ordinary specs rather than goldens, for the reason the file's own
# header gives: the states worth asserting are combinatorial -- a bound
# with nothing over it, a bound with exactly one row over it, a
# collapsed section that still counts, an empty unbounded one -- and
# photographing each would cost a golden apiece for arithmetic no golden
# is a good test of. The pixels get scenarios; the grid gets these.
describe Burl::UI::ContextSection do
  # A bounded list section, the BACKLINKS shape.
  list = ->(total : Int32, bound : Int32) do
    Burl::UI::ContextSection.new("context.backlinks", "BACKLINKS", total, bound)
  end
  # An unbounded control section, the REFLOW shape: three rows, no list,
  # no count, nothing to overflow.
  controls = ->(rows : Int32) do
    Burl::UI::ContextSection.new("context.reflow", "REFLOW", rows)
  end

  describe "#bounded?" do
    it "distinguishes a list from a section of controls" do
      # Not a special value of a number -- a different kind of section.
      # Note 81 §3 bounds every CONTEXT *list*; REFLOW is a label and two
      # control rows, and there is nothing there to bound.
      list.call(3, 5).bounded?.should be_true
      controls.call(3).bounded?.should be_false
    end
  end

  describe "#initialize" do
    it "clamps a bound of zero up to one" do
      # A bound of 0 would draw a header, no rows, and `... N more`
      # under it: a section showing nothing while offering to show more.
      # #494's menu cannot ask for it and no caller wants it.
      section = list.call(4, 0)
      section.bound.should eq 1
      section.shown_rows.should eq 1
      section.overflow_count.should eq 3
    end

    it "clamps a negative total to zero" do
      section = list.call(-2, 5)
      section.total.should eq 0
      section.placeholder?.should be_true
      section.rows.should eq 2
    end

    it "leaves an unbounded section's nil bound alone" do
      # The clamp must not turn "no bound" into a bound of 1, which is
      # the obvious way to write `{bound, 1}.max` and would silently
      # give REFLOW a one-row limit.
      controls.call(3).bound.should be_nil
      controls.call(3).shown_rows.should eq 3
    end
  end

  describe "#shown_rows" do
    it "draws every row when the list fits inside the bound" do
      list.call(3, 5).shown_rows.should eq 3
    end

    it "draws exactly the bound when the list is longer" do
      list.call(12, 5).shown_rows.should eq 5
    end

    it "draws every row of an unbounded section" do
      controls.call(3).shown_rows.should eq 3
    end

    it "draws nothing while collapsed" do
      list.call(12, 5).collapse.shown_rows.should eq 0
    end

    it "draws every row once expanded" do
      list.call(12, 5).expand_rows.shown_rows.should eq 12
    end
  end

  describe "#overflow?" do
    it "is true only when a bound is genuinely exceeded" do
      list.call(12, 5).overflow?.should be_true
    end

    it "is false when the list is exactly the bound" do
      # The off-by-one that would put `... 0 more` on screen.
      section = list.call(5, 5)
      section.overflow?.should be_false
      section.overflow_text.should be_nil
      section.rows.should eq 6
    end

    it "is true at one row over the bound" do
      section = list.call(6, 5)
      section.overflow?.should be_true
      section.overflow_count.should eq 1
      section.overflow_text.should eq "... 1 more"
    end

    it "is false for an unbounded section however many rows it has" do
      controls.call(40).overflow?.should be_false
      controls.call(40).overflow_count.should eq 0
    end

    it "is false while collapsed" do
      # A collapsed section draws its header and nothing else, so an
      # overflow row would be a row under a section that has none.
      list.call(12, 5).collapse.overflow?.should be_false
    end

    it "is false once expanded" do
      list.call(12, 5).expand_rows.overflow?.should be_false
      list.call(12, 5).expand_rows.overflow_text.should be_nil
    end
  end

  describe "#placeholder?" do
    it "gives an empty section its `(none)` row" do
      list.call(0, 5).placeholder?.should be_true
    end

    it "does not give one to a section that has rows" do
      list.call(1, 5).placeholder?.should be_false
    end

    it "does not give one to a collapsed section" do
      # Collapsed means the header and nothing else, and `(none)` is a
      # row like any other.
      list.call(0, 5).collapse.placeholder?.should be_false
    end

    it "gives one to an empty unbounded section" do
      # Does not arise today -- the three unbounded sections are
      # controls and are never empty -- and is the honest answer if one
      # ever is.
      controls.call(0).placeholder?.should be_true
      controls.call(0).rows.should eq 2
    end
  end

  describe "#rows and #height" do
    it "counts a collapsed section as its header alone" do
      section = list.call(12, 5).collapse
      section.body_rows.should eq 0
      section.rows.should eq 1
      section.height(22).should eq 22
    end

    it "counts header, bound and the overflow row" do
      # 1 + 5 + 1: the shape the bound exists to produce.
      list.call(12, 5).rows.should eq 7
      list.call(12, 5).height(22).should eq 154
    end

    it "counts header and the placeholder for an empty section" do
      list.call(0, 5).rows.should eq 2
      list.call(0, 5).height(22).should eq 44
    end

    it "counts every row once expanded, with no overflow row" do
      list.call(12, 5).expand_rows.rows.should eq 13
    end

    it "matches this column's own arithmetic for an unbounded list" do
      # `App#context_section_height` is `ROW_HEIGHT + {rows, 1}.max *
      # ROW_HEIGHT` plus the gap, and the gap is deliberately not this
      # shape's. Asserted so the refactor cannot silently change the
      # height of a section that has no bound and no chevron state.
      controls.call(2).height(22).should eq 66
      controls.call(0).height(22).should eq 44
    end
  end

  describe "#header_text" do
    it "spells the chevron in ASCII, open and closed" do
      # #260 is why this column cannot draw `▾`, and
      # `App::CONTEXT_HEADER_LABEL`'s own comment already chose the
      # substitution: the tree spells the pair `v `/`> `.
      list.call(3, 5).header_text.should eq "v BACKLINKS (3)"
      list.call(3, 5).collapse.header_text.should eq "> BACKLINKS (3)"
    end

    it "keeps the count on a collapsed header" do
      # The count is the one fact that says whether opening the section
      # is worth the pixels, and it is the reason a section is
      # collapsible at all.
      list.call(12, 5).collapse.header_text.should eq "> BACKLINKS (12)"
    end

    it "counts the whole list, not the rows on screen" do
      # `(12)` over five rows and `... 7 more` is the shape that makes
      # the bound legible. A count of `shown_rows` would agree with the
      # rows and say nothing.
      list.call(12, 5).header_text.should eq "v BACKLINKS (12)"
    end

    it "gives an unbounded section no count at all" do
      # §11 item 2: a count only where the list is bounded.
      controls.call(3).header_text.should eq "v REFLOW"
    end

    it "gives an empty bounded section no count" do
      # `(0)` over a `(none)` row would be the same fact twice -- the
      # rule the three list sections kept before they had a bound.
      list.call(0, 5).header_text.should eq "v BACKLINKS"
    end
  end

  describe "#count" do
    it "derives from the total for a bounded list" do
      list.call(12, 5).count.should eq 12
    end

    it "is absent for an unbounded section" do
      controls.call(3).count.should be_nil
    end

    it "lets TASKS carry a count of tasks over a section of two rows" do
      # The one caller that passes its own, and the reason the field
      # exists rather than a rule with an exception in it: `TASKS (7)`
      # counts tasks in the note, while the section has two rows
      # whatever the number says. #180's panel is where tasks are
      # listed; a second list in 158px of column would be a second
      # answer to the same question.
      tasks = Burl::UI::ContextSection.new("context.tasks", "TASKS", 2,
        nil, false, false, 0, 7)
      tasks.header_text.should eq "v TASKS (7)"
      tasks.bounded?.should be_false
      tasks.overflow?.should be_false
      tasks.rows.should eq 3
      tasks.height(22).should eq 66
    end

    it "keeps that count across a collapse" do
      tasks = Burl::UI::ContextSection.new("context.tasks", "TASKS", 2,
        nil, false, false, 0, 7)
      tasks.collapse.header_text.should eq "> TASKS (7)"
      tasks.collapse.rows.should eq 1
    end

    it "draws no parentheses for a count of zero" do
      # `TASKS (0)` never reaches the screen -- `tasks_section_visible?`
      # drops the section entirely -- and the rule is the same one that
      # keeps `(0)` off an empty BACKLINKS.
      Burl::UI::ContextSection.new("context.tasks", "TASKS", 2,
        nil, false, false, 0, 0).header_text.should eq "v TASKS"
    end
  end

  describe "#overflow_row and #content_row_at" do
    it "puts the overflow row directly under the bound" do
      # Row 0 is the header, rows 1..5 are the bound, row 6 is `... 7
      # more`.
      list.call(12, 5).overflow_row.should eq 6
    end

    it "has no overflow row when nothing overflows" do
      list.call(3, 5).overflow_row.should be_nil
    end

    it "resolves a click on a content row to its index" do
      section = list.call(12, 5)
      section.content_row_at(1).should eq 0
      section.content_row_at(5).should eq 4
    end

    it "resolves the header, the overflow row and beyond to nil" do
      # The three rows a click must not read as content: the header
      # (which the chevron owns), the overflow row (which expands), and
      # anything past the section.
      section = list.call(12, 5)
      section.content_row_at(0).should be_nil
      section.content_row_at(6).should be_nil
      section.content_row_at(7).should be_nil
      section.content_row_at(-1).should be_nil
    end

    it "resolves the placeholder row to nil" do
      # `(none)` occupies row 1 and is not a content row: there is no
      # index 0 to navigate to.
      list.call(0, 5).content_row_at(1).should be_nil
    end

    it "resolves nothing at all while collapsed" do
      section = list.call(12, 5).collapse
      section.content_row_at(1).should be_nil
      section.overflow_row.should be_nil
    end

    it "resolves every row once expanded" do
      section = list.call(12, 5).expand_rows
      section.content_row_at(12).should eq 11
      section.content_row_at(13).should be_nil
    end
  end

  describe "#trailing_rows" do
    # The ATTACHMENTS shape: a bounded list with `+ add file` under it.
    attachments = ->(total : Int32) do
      Burl::UI::ContextSection.new("context.attachments", "ATTACHMENTS",
        total, 5, false, false, 1)
    end

    it "adds a row under the list without being counted by the header" do
      # `+ add file` is an offer, not an attachment. Counting it would
      # make `ATTACHMENTS (3)` mean something different from the number
      # of files attached.
      section = attachments.call(2)
      section.header_text.should eq "v ATTACHMENTS (2)"
      section.body_rows.should eq 3
      section.rows.should eq 4
    end

    it "matches this column's own arithmetic for the section today" do
      # `App#context_attachments_height` is
      # `context_section_height(size) + ROW_HEIGHT` less the trailing
      # gap: 22 label + 2*22 rows + 22 offer = 88 at two attachments,
      # and 22 + 22 + 22 = 66 at none. Both are what #492's `.rules`
      # assert on `context-attachments` and `context-backlinks`, so this
      # is the refactor pinned to the geometry it must not change.
      attachments.call(2).height(22).should eq 88
      attachments.call(0).height(22).should eq 66
    end

    it "keeps the offer under an empty list's placeholder" do
      section = attachments.call(0)
      section.placeholder?.should be_true
      section.body_rows.should eq 2
      section.first_trailing_row.should eq 2
    end

    it "hides the offer while collapsed" do
      # A control belonging to a section that is not on screen.
      section = attachments.call(2).collapse
      section.body_rows.should eq 0
      section.rows.should eq 1
      section.first_trailing_row.should be_nil
      section.trailing_row_at(1).should be_nil
    end

    it "puts the offer under the overflow row, not above it" do
      # 1 header + 5 bound + 1 overflow, so `+ add file` is row 7.
      section = Burl::UI::ContextSection.new("context.attachments",
        "ATTACHMENTS", 12, 5, false, false, 1)
      section.overflow_row.should eq 6
      section.first_trailing_row.should eq 7
      section.trailing_row_at(7).should eq 0
      section.rows.should eq 8
    end

    it "resolves a click on the offer to a trailing index, not a content one" do
      section = attachments.call(2)
      section.content_row_at(3).should be_nil
      section.trailing_row_at(3).should eq 0
      section.trailing_row_at(4).should be_nil
    end

    it "survives every transition" do
      # The bug this asserts against is real and was in the first draft:
      # each transition rebuilt the section positionally, so the first
      # collapse-and-reopen silently dropped `+ add file`. One private
      # constructor call now serves all three.
      section = attachments.call(2)
      [section.collapse.toggle_collapsed, section.expand_rows,
       section.toggle_collapsed.toggle_collapsed].each do |moved|
        moved.trailing_rows.should eq 1
      end
    end

    it "clamps a negative count to zero" do
      Burl::UI::ContextSection.new("context.x", "X", 1, 5, false, false, -3)
        .trailing_rows.should eq 0
    end
  end

  describe "#collapse, #expand_rows and #toggle_collapsed" do
    it "makes collapsing the way back from an expansion" do
      # The reason there is no "show less" row: the chevron does both
      # jobs, so expansion is not a one-way door and no second widget
      # appears only after the first has been used.
      expanded = list.call(12, 5).expand_rows
      expanded.shown_rows.should eq 12
      reopened = expanded.collapse.toggle_collapsed
      reopened.collapsed?.should be_false
      reopened.expanded?.should be_false
      reopened.shown_rows.should eq 5
      reopened.overflow?.should be_true
    end

    it "toggles in both directions" do
      section = list.call(3, 5)
      section.toggle_collapsed.collapsed?.should be_true
      section.toggle_collapsed.toggle_collapsed.collapsed?.should be_false
    end

    it "keeps id, label, total and bound across every transition" do
      # The identity is the thing #492 needs to survive, so a transition
      # that rebuilt a section with the wrong id would break a binding
      # rather than a layout.
      section = list.call(12, 5)
      [section.collapse, section.expand_rows, section.toggle_collapsed,
       section.expand_rows.collapse].each do |moved|
        moved.id.should eq "context.backlinks"
        moved.label.should eq "BACKLINKS"
        moved.total.should eq 12
        moved.bound.should eq 5
      end
    end
  end
end
