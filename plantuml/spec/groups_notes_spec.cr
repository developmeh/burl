require "spec"
require "../src/plantuml"

# Area 05 (formal-spec/05-groups-notes-dividers.md): one example per row
# of its *Where burl differs* table that was fixed, each asserting the
# oracle's answer (PlantUML 1.2026.3) and naming the row (D<n>) and the
# transcript (T<n>) it was read off.

private def parse(source : String)
  PlantUML.parse(source)
end

private def reasons(d)
  d.unsupported.map { |u| {u.line_number, u.construct, u.reason} }
end

describe "area 05: groups, notes, dividers" do
  describe "ref" do
    it "closes a multi-line ref on a bare end and keeps what follows (D12, T34)" do
      d = parse("@startuml\nA -> B : m1\nref over A, B\n  bare end closes it\nend\nA -> B : m2\n@enduml")
      d.messages.map(&.label).should eq ["m1", "m2"]
      d.renderable?.should be_true
      d.elements.compact_map(&.as?(PlantUML::Ref)).map { |r| {r.line_number, r.text} }.should eq [{3, "bare end closes it"}]
    end

    it "closes a multi-line ref on endref and on end ref (D12, T39, T30)" do
      d = parse("@startuml\nref over A\n  x\nendref\nref over A\n  y\nend ref\nA -> B : m\n@enduml")
      d.messages.size.should eq 1
      d.unsupported.should be_empty
      d.elements.compact_map(&.as?(PlantUML::Ref)).map { |r| {r.line_number, r.text} }.should eq [{2, "x"}, {5, "y"}]
    end

    # Paul, 2026-10-04: "Read and draw it" (D11 refused it until then).
    it "reads a one-line ref: its participants once each, its text, colour and link (D11, S10, S11, G11)" do
      d = parse("@startuml\nA -> B : m1\nref#pink over A, \"C c\", A [[http://x]] : see\n@enduml")
      r = d.elements[1].as(PlantUML::Ref)
      {r.participants, r.text, r.color, r.url}.should eq({["A", "C c"], "see", "#pink", "[[http://x]]"})
      d.participants.map(&.id).should eq ["A", "B", "C c"]
      d.renderable?.should be_true
    end

    it "keeps a ref's empty one-line text, as the oracle draws an empty frame (G13, T36)" do
      d = parse("@startuml\nA -> B : m1\nref over A :\n@enduml")
      d.elements[1].as(PlantUML::Ref).text.should eq ""
    end

    # The folds against a ref, each as the oracle measured it.
    it "is not an event a deactivate can attach to, so the oracle's refusal stands (T103)" do
      d = parse("@startuml\nparticipant A\nref over A : r\ndeactivate A\n@enduml")
      d.unsupported.map { |u| {u.line_number, u.construct} }.should eq [{4, "deactivate"}]
    end

    it "does not end just-after-a-delay, so an activate after it is refused (T104)" do
      d = parse("@startuml\nA -> B : m1\n...\nref over A : r\nactivate A\nA -> B : m2\n@enduml")
      d.unsupported.map { |u| {u.line_number, u.construct} }.should eq [{5, "activate"}]
    end

    it "takes no number (T105)" do
      d = parse("@startuml\nautonumber\nA -> B : m1\nref over A, B : r\nA -> B : m2\n@enduml")
      numbers = PlantUML::AutonumberFold.fold(d)
      numbers.transform_values(&.value).should eq({1 => 1, 3 => 2})
    end

    it "refuses an unclosed multi-line ref on its opening line and keeps the rest (D12, T38)" do
      d = parse("@startuml\nA -> B : m1\nref over A, B\n  never closed\n@enduml")
      d.complete?.should be_true
      reasons(d).first.should eq({3, "ref", PlantUML::Unsupported::Reason::OutOfScope})
    end

    it "refuses ref without over as out of scope, because the oracle rejects it (D13, T37)" do
      d = parse("@startuml\nA -> B : m1\nref A, B : no over\n@enduml")
      reasons(d).should eq [{3, "ref", PlantUML::Unsupported::Reason::OutOfScope}]
    end
  end
  describe "notes" do
    it "reads a colon with no text as a one-line empty note and keeps the rest (D20, T58)" do
      d = parse("@startuml\nA -> B : m1\nnote over A :\nA -> B : m2\n@enduml")
      d.renderable?.should be_true
      d.messages.size.should eq 2
      d.notes.map(&.text).should eq [""]
    end

    it "reads a note stereotype as styling, not as part of the participant (D19, T57)" do
      d = parse("@startuml\nA -> B : m1\nnote over A <<warn>> : x\nnote <<info>> left of B : y\n@enduml")
      d.participants.map(&.id).should eq ["A", "B"]
      d.notes.map(&.participants).should eq [["A"], ["B"]]
      d.notes.map(&.stereotype).should eq ["warn", "info"]
      d.notes.map(&.text).should eq ["x", "y"]
    end

    it "refuses note over three participants, as the oracle does (D14, T49)" do
      d = parse("@startuml\nA -> B : m1\nnote over A, B, C : three\n@enduml")
      reasons(d).should eq [{3, "note", PlantUML::Unsupported::Reason::OutOfScope}]
      d.participant?("C").should be_nil
    end

    # Paul's ruling, 2026-10-05: refuse by name (open question 4).
    it "refuses more than one whitespace character after of in a one-line note, and reads it in a block (D16, T52, T115)" do
      ["note left of  A : x", "note right of  A : x", "hnote left of  A : x", "& note left of  A : x"].each do |line|
        d = parse("@startuml\nA -> B : m1\n#{line}\n@enduml")
        {line, d.unsupported.map { |u| {u.line_number, u.message.includes?("more than one whitespace character after `of`")} }}.should eq({line, [{3, true}]})
      end
      ["note left of  A\nbody\nend note", "note left of\tA : x", "note left  of A : x", "note over  A : x", "note left of A  : x"].each do |src|
        d = parse("@startuml\nA -> B : m1\n#{src}\n@enduml")
        {src, d.renderable?}.should eq({src, true})
      end
    end

    it "refuses a note on the diagram's edge, as the oracle does (D17, T54)" do
      d = parse("@startuml\n[-> A : m1\nnote left of [ : on the edge\n@enduml")
      reasons(d).should eq [{3, "note", PlantUML::Unsupported::Reason::OutOfScope}]
    end

    it "refuses note over with no participant, as the oracle does (D24, T93)" do
      d = parse("@startuml\nA -> B : m1\nnote over : nobody\n@enduml")
      reasons(d).should eq [{3, "note", PlantUML::Unsupported::Reason::OutOfScope}]
    end

    it "reads note left A without of as left of A (D23, T92)" do
      d = parse("@startuml\nA -> B : m1\nnote left A : x\nnote right B\n  y\nend note\n@enduml")
      d.notes.map { |n| {n.position, n.participants} }.should eq [
        {PlantUML::NotePosition::LeftOf, ["A"]},
        {PlantUML::NotePosition::RightOf, ["B"]},
      ]
    end

    it "reads note across, one-line and as a block, and refuses accross by the oracle's message (D15, T50, T51)" do
      d = parse("@startuml\nA -> B : m1\nnote across : x\nnote across\n  y\nend note\nnote accross : z\n@enduml")
      d.notes.map { |n| {n.position, n.participants, n.text} }.should eq [
        {PlantUML::NotePosition::Across, [] of String, "x"},
        {PlantUML::NotePosition::Across, [] of String, "y"},
      ]
      reasons(d).should eq [{7, "note", PlantUML::Unsupported::Reason::OutOfScope}]
      d.unsupported.first.detail.not_nil!.should contain "Use 'across' instead of 'accross'"
    end

    it "reads note top and note bottom as arrow notes (D22, T60)" do
      d = parse("@startuml\nA -> B : m1\nnote top : t\nnote bottom\n  b\nend note\n@enduml")
      d.notes.map { |n| {n.position, n.participants} }.should eq [
        {PlantUML::NotePosition::Top, [] of String},
        {PlantUML::NotePosition::Bottom, [] of String},
      ]
      d.renderable?.should be_true
    end

    it "reads a leading / or & as a note merged onto the previous note's row (D18, T56)" do
      d = parse("@startuml\nA -> B : m1\nnote left of A : first\n/ note right of B : slash\n& note over A : amp\n@enduml")
      d.notes.map(&.merged?).should eq [false, true, true]
      d.renderable?.should be_true
    end

    it "does not close a note on end with two spaces before note, and refuses the unclosed note (D30, T98)" do
      d = parse("@startuml\nA -> B : m1\nnote over A\n  body\nend  note\nA -> B : m2\n@enduml")
      d.renderable?.should be_false
      reasons(d).first.should eq({3, "note", PlantUML::Unsupported::Reason::OutOfScope})
      d.messages.size.should eq 2
    end

    it "refuses an unclosed note on its opening line and keeps the rest (T63)" do
      d = parse("@startuml\nA -> B : m1\nnote over A\n  never closed\nA -> B : m2\n@enduml")
      d.complete?.should be_true
      reasons(d).first.should eq({3, "note", PlantUML::Unsupported::Reason::OutOfScope})
      d.messages.size.should eq 2
    end

    it "closes any note on any closer, and on endnote (G19, T53)" do
      d = parse("@startuml\nnote over A\n  a\nendnote\nhnote over A\n  h\nend note\nrnote over A\n  r\nend rnote\n@enduml")
      d.notes.map(&.text).should eq ["a", "h", "r"]
      d.renderable?.should be_true
    end

    it "removes only the indentation a block note's lines share (D31, T99)" do
      d = parse("@startuml\nA -> B : m1\nnote over A\n\n    four\n\n  two\nend note\n@enduml")
      d.notes.first.text.should eq "\n  four\n\ntwo"
    end

    # `removeEmptyColumns` takes columns from the front only, and only while
    # every line that is not empty starts with a space or a tab: trailing
    # spaces and tabs stay, and a line of spaces is not empty, so it counts
    # and loses its columns with the rest (u59; 1.2026.3 and 1.2026.8 size
    # the box with them, measured 2026-10-11).
    it "keeps a block note's trailing spaces and tabs, and its lines of spaces (u59)" do
      d = parse("@startuml\nA -> B : m1\nnote over A\n  ab   \n     \n  c\t\nend note\n@enduml")
      d.notes.first.text.should eq "ab   \n   \nc\t"
      d = parse("@startuml\nA -> B : m1\nnote over A\n\ta\n  b\nend note\n@enduml")
      d.notes.first.text.should eq "a\n b"
    end

    it "records a link on a note, verbatim (D35, T114)" do
      d = parse("@startuml\nA -> B : m1\nnote over A [[http://example.com]] : linked\n@enduml")
      d.renderable?.should be_true
      d.notes.first.url.should eq "[[http://example.com]]"
      d.notes.first.text.should eq "linked"
    end
  end
  describe "groups" do
    it "refuses a stray end and a stray end ref, as the oracle does (D7, T21, T24)" do
      d = parse("@startuml\nA -> B : m1\nend\nend ref\nA -> B : m2\n@enduml")
      reasons(d).should eq [
        {3, "end", PlantUML::Unsupported::Reason::OutOfScope},
        {4, "end", PlantUML::Unsupported::Reason::OutOfScope},
      ]
      d.unsupported.map(&.detail.not_nil!).each(&.should(contain "Cannot create group"))
      d.messages.size.should eq 2
    end

    it "refuses a stray else or also, as the oracle does (D7, T22)" do
      d = parse("@startuml\nA -> B : m1\nelse stray\nalso stray\nA -> B : m2\n@enduml")
      reasons(d).should eq [
        {3, "else", PlantUML::Unsupported::Reason::OutOfScope},
        {4, "also", PlantUML::Unsupported::Reason::OutOfScope},
      ]
      d.unsupported.first.detail.not_nil!.should contain "Cannot create group"
      d.messages.size.should eq 2
    end

    it "refuses an else after its group has closed (D7, T23)" do
      d = parse("@startuml\nalt a\nA -> B : m1\nend\nelse late\nA -> B : m2\n@enduml")
      reasons(d).should eq [{5, "else", PlantUML::Unsupported::Reason::OutOfScope}]
    end

    it "reads also as else (D1, T4)" do
      d = parse("@startuml\nalt first\nA -> B : m1\nalso fourth\nA -> B : m4\nend\n@enduml")
      d.elements[2].as(PlantUML::GroupElse).label.should eq "fourth"
      d.renderable?.should be_true
    end

    it "reads partition as a group keyword (D2, T26)" do
      d = parse("@startuml\npartition Part1\nA -> B : m1\nend\n@enduml")
      g = d.elements.first.as(PlantUML::GroupStart)
      {g.kind, g.label}.should eq({PlantUML::GroupKind::Partition, "Part1"})
      d.renderable?.should be_true
    end

    it "reads end followed by any words, end note included, as closing a group (D6, T12, T94)" do
      d = parse("@startuml\nopt three\nA -> B : m3\nend whatever words\nalt open\nA -> B : m1\nend note\n@enduml")
      d.elements.count(&.is_a?(PlantUML::GroupEnd)).should eq 2
      d.renderable?.should be_true
    end

    it "takes a group's colours out of its label and records them (D4, T9)" do
      d = parse("@startuml\nalt #pink coloured\nA -> B : m1\nend\nalt#gold #lightblue two colours\nA -> B : m2\nelse #aqua other\nend\n@enduml")
      groups = d.elements.compact_map(&.as?(PlantUML::GroupStart))
      groups.map { |g| {g.label, g.color, g.body_color} }.should eq [
        {"coloured", nil, "#pink"},
        {"two colours", "#gold", "#lightblue"},
      ]
      e = d.elements.compact_map(&.as?(PlantUML::GroupElse)).first
      {e.label, e.color}.should eq({"other", "#aqua"})
    end

    it "refuses a colour glued to else, which the oracle's rule excludes (G3)" do
      d = parse("@startuml\nalt a\nA -> B : m1\nelse#red b\nend\n@enduml")
      reasons(d).should eq [{4, "else", PlantUML::Unsupported::Reason::OutOfScope}]
    end

    it "splits a trailing bracket off group only (D5, T6)" do
      d = parse("@startuml\nalt label [bracket on alt]\nA -> B : m2\nend\ngroup [only bracket]\nA -> B : m1\nend\n@enduml")
      groups = d.elements.compact_map(&.as?(PlantUML::GroupStart))
      groups.map { |g| {g.label, g.secondary_label} }.should eq [
        {"label [bracket on alt]", nil},
        {nil, "only bracket"},
      ]
    end

    it "reads a leading & as a parallel group (D3, T27)" do
      d = parse("@startuml\ngroup g1\nA -> B : m1\nend\n& group g2\nC -> D : m2\nend\n@enduml")
      groups = d.elements.compact_map(&.as?(PlantUML::GroupStart))
      groups.map { |g| {g.label, g.parallel?} }.should eq [{"g1", false}, {"g2", true}]
      d.renderable?.should be_true
    end

    it "does not count a ref's bare end, or a note's end note, as closing a group (R2)" do
      d = parse("@startuml\nalt a\nnote over A\n  n\nend note\nA -> B : m1\nend\n@enduml")
      d.elements.count(&.is_a?(PlantUML::GroupEnd)).should eq 1
      d.renderable?.should be_true
    end
  end
  describe "dividers, delays, gaps and pages" do
    it "keeps extra equals signs in a divider's text (D26, T69)" do
      d = parse("@startuml\nA -> B : m\n===x===\n====\n== a == b ==\n@enduml")
      d.elements.compact_map(&.as?(PlantUML::Divider)).map(&.text).should eq ["=x=", "", "a == b"]
    end

    it "refuses an unbalanced divider and a single = (T70, T71)" do
      d = parse("@startuml\nA -> B : m1\n== open only\n= single =\n@enduml")
      d.unsupported.map(&.line_number).should eq [3, 4]
    end

    it "reads the Unicode ellipsis as a delay, on either side (D27, T75)" do
      d = parse("@startuml\nA -> B : m\n…\n…later…\n...mixed…\n@enduml")
      spacers = d.elements.compact_map(&.as?(PlantUML::Spacer))
      spacers.map(&.kind).uniq.should eq [PlantUML::Spacer::Kind::Delay]
      spacers.map(&.text).should eq [nil, "later", "mixed"]
    end

    it "reads a delay's label up to its last three dots (T78, T79)" do
      d = parse("@startuml\nA -> B : m\n......\n...a...b...\n@enduml")
      d.elements.compact_map(&.as?(PlantUML::Spacer)).map(&.text).should eq [nil, "a...b"]
    end

    it "keeps a delay label of spaces alone, and its spaces (D1)" do
      d = parse("@startuml\nA -> B : m\n...   ...\n... x ...\n@enduml")
      d.elements.compact_map(&.as?(PlantUML::Spacer)).map(&.text).should eq ["   ", " x "]
    end

    it "does not read four dots or an unterminated label as a delay (T76, T77)" do
      d = parse("@startuml\n....\n...unterminated\n@enduml")
      d.unsupported.map(&.line_number).should eq [2, 3]
    end

    it "reads a gap closed by one pipe or by several (D28, T82)" do
      d = parse("@startuml\nA -> B : m\n||45|\n||||||\n|||\n||45||\n@enduml")
      d.elements.compact_map(&.as?(PlantUML::Spacer)).map { |s| {s.kind, s.pixels} }.should eq [
        {PlantUML::Spacer::Kind::Gap, 45},
        {PlantUML::Spacer::Kind::Gap, nil},
        {PlantUML::Spacer::Kind::Gap, nil},
        {PlantUML::Spacer::Kind::Gap, 45},
      ]
    end

    it "refuses a gap too large for an int, as the oracle fails on it (09 T85)" do
      d = parse("@startuml\nAlice -> Bob : hi\n||99999999999||\nBob -> Alice : back\n@enduml")
      reasons(d).should eq [{3, "||", PlantUML::Unsupported::Reason::OutOfScope}]
    end

    it "does not read two pipes, or spaces inside the pipes, as a gap (T83, T84)" do
      d = parse("@startuml\n||\n|| 45 ||\n@enduml")
      d.unsupported.map(&.line_number).should eq [2, 3]
    end

    # Read by area 01's `frame_line` (its D9; Paul, 2026-10-04: "Read it
    # now"); kept here because it is this area's D29.
    it "reads newpage in every spelling, and refuses ignore newpage and autonewpage as not implemented (D29, T85-T91)" do
      d = parse("@startuml\nA -> B : m1\nnewpage\nnewpage Second\n@newpage : Third\nNewPage\nignore newpage\nautonewpage 2\nA -> B : m2\n@enduml")
      reasons(d).should eq [
        {7, "ignore newpage", PlantUML::Unsupported::Reason::NotImplemented},
        {8, "autonewpage", PlantUML::Unsupported::Reason::NotImplemented},
      ]
      pages = d.elements.compact_map(&.as?(PlantUML::Newpage))
      pages.map { |p| {p.line_number, p.title} }.should eq [{3, nil}, {4, "Second"}, {5, "Third"}, {6, nil}]
      d.messages.size.should eq 2
    end
  end
end
