require "./spec_helper"

# The group fold's cases no scenario in `features/05-groups-notes-dividers.feature`
# reaches (formal-spec/05, *The group fold* and S20). Indices are
# 0-based element positions, as `GroupFold::Result` reports them.

private def group_fold(source : String)
  PlantUML::GroupFold.group_fold(PlantUML.parse(source).elements)
end

describe PlantUML::GroupFold do
  describe "an arrow note's anchor" do
    # Java: `return` builds a message, an `EventWithNote` (S20, T101:
    # under teoz the note's text sits at y=107.67, on the return arrow's
    # row at 107.48, not on m1's at 75.77).
    it "is a return, not the message before it" do
      f = group_fold("@startuml\nA -> B ++ : m1\nreturn r1\nnote right : on the return\n@enduml")
      f.note_anchor.should eq({2 => 1})
    end

    # Java: `GroupingLeaf` -- an else as well as an end -- is an
    # `EventWithNote` (`GroupingLeaf.java:48 @ 87fe16c0`), and the
    # oracle draws nothing for a note there (T102). The parser refuses
    # such a note (D32), so it never reaches the fold from a parse...
    it "is never an else from a parse: the parser refuses that note (D32, T102)" do
      d = PlantUML.parse("@startuml\nalt x\nA -> B : m1\nelse y\nnote right : on the else\nA -> B : m2\nend\n@enduml")
      d.unsupported.map { |u| {u.line_number, u.construct} }.should eq [{5, "note"}]
      PlantUML::GroupFold.group_fold(d.elements).note_anchor.should be_empty
    end

    # The refusal has no standing over a participant note, which is an
    # event of its own (S16), or over an arrow note whose anchor is a
    # message written after the else.
    it "is not refused after else when it names a participant, or a message comes between (D32)" do
      d = PlantUML.parse("@startuml\nalt x\nA -> B : m1\nelse y\nnote over A : kept\nA -> B : m2\nnote right : on m2\nend\n@enduml")
      d.unsupported.should be_empty
      PlantUML::GroupFold.group_fold(d.elements).note_anchor.should eq({5 => 4})
    end

    # ...but over a stream built by hand the else still anchors, so the
    # notes after it pair as the oracle pairs them.
    it "is an else written before it, in a stream built by hand" do
      elements = [PlantUML::GroupStart.new(1, "alt", PlantUML::GroupKind::Alt, nil),
                  PlantUML::GroupElse.new(2, "else", nil),
                  PlantUML::Note.new(3, "note right : n", PlantUML::NotePosition::Right,
                    PlantUML::NoteShape::Folded, [] of String, "n")] of PlantUML::Element
      PlantUML::GroupFold.group_fold(elements).note_anchor.should eq({2 => 1})
    end

    # `getLastEventWithNote` skips every event that is not one, not
    # only notes and dividers: a lifeline event, a delay, a participant
    # note.
    it "looks back past lifeline events, spacers and participant notes" do
      f = group_fold("@startuml\nA -> B : m1\nactivate B\n...\nnote over A : n\nnote left : back to m1\n@enduml")
      f.note_anchor.should eq({4 => 0})
    end

    it "is a refused ref, so the notes after it pair as the oracle pairs them (S20, T97)" do
      f = group_fold("@startuml\nA -> B : m1\nref over A, B : r\nnote right : on the ref\n@enduml")
      f.note_anchor.should eq({2 => 1})
    end
  end

  it "records an else or end with no group open as a stray, and opens nothing" do
    stray = PlantUML::GroupEnd.new(1, "end")
    f = PlantUML::GroupFold.group_fold([stray] of PlantUML::Element)
    f.strays.should eq [0]
    f.groups.should be_empty
  end

  # Every else in 05's scenarios is written with one group open, where
  # innermost and outermost are the same group; this one is not.
  it "gives an else to the innermost group open, with two open (fold step 3)" do
    f = group_fold("@startuml\nalt outer\nloop inner\nA -> B : m1\nelse\nA -> B : m2\nend\nend\n@enduml")
    f.else_owner[3].start_index.should eq 1
  end

  # 05's only nesting scenario asserts a nested pair; a fold that called
  # every pair nested would pass it.
  it "does not nest two sibling groups (fold step 2)" do
    f = group_fold("@startuml\nalt a\nA -> B : m1\nend\nopt b\nA -> B : m2\nend\n@enduml")
    a, b = f.groups
    b.nested_in?(a).should be_false
    a.nested_in?(b).should be_false
  end

  # 05's `note across` scenarios are @oracle; this is the fold's (S19).
  it "spans every column with note across, first to last (S19, T50)" do
    d = PlantUML.parse("@startuml\nparticipant A\nparticipant B\nparticipant C\nnote across : all\n@enduml")
    note = d.notes.first
    PlantUML::GroupFold.note_columns(d, note).should eq({"A", "C"})
  end

  it "gives each group the depth of its nesting (fold step 2)" do
    f = group_fold("@startuml\nalt a\nloop b\nopt c\nA -> B : m\nend\nend\nend\n@enduml")
    f.groups.map(&.depth).should eq [0, 1, 2]
  end
end
