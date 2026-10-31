require "./spec_helper"

# Every `it` name here that CONFORMANCE.md cites is load-bearing:
# `conformance-check.sh` refuses if a row names an example this file does
# not have, so renaming one without touching the table fails the flake.
#
# Where an example's name says "the reference implementation", the
# behaviour was read off PlantUML 1.2026.8 by hand rather than out of a
# document -- there is no document. CONFORMANCE.md records the version
# and the transcript shape.

private def parse(source : String)
  PlantUML.parse(source)
end

describe PlantUML do
  describe "the frame" do
    it "parses a bare body with no @startuml frame at all" do
      d = parse("Alice -> Bob : hi")
      d.complete?.should be_true
      d.messages.size.should eq 1
    end

    it "reads the name a @startuml line carries" do
      d = parse("@startuml my-diagram\nAlice -> Bob\n@enduml")
      d.name.should eq "my-diagram"
    end

    it "is incomplete when @startuml is never closed" do
      d = parse("@startuml\nAlice -> Bob")
      d.complete?.should be_false
      d.renderable?.should be_false
    end

    it "refuses a diagram type that is not a sequence diagram" do
      d = parse("@startmindmap\n* root\n@endmindmap")
      d.unsupported.map(&.construct).should contain "@startmindmap"
    end

    it "refuses a second @startuml in one source" do
      d = parse("@startuml\nA -> B\n@enduml\n@startuml\nC -> D\n@enduml")
      d.unsupported.size.should eq 1
      d.unsupported.first.construct.should eq "a second @startuml in one source"
    end

    it "drops a ' line comment and a /' block '/ comment" do
      d = parse(<<-PUML)
        @startuml
        ' just a comment
        /' a block
           comment '/
        Alice -> Bob : x
        @enduml
        PUML
      d.elements.size.should eq 1
      d.messages.first.label.should eq "x"
    end
  end

  describe "participants" do
    it "creates a participant for every name a message mentions" do
      d = parse("Alice -> Bob : x")
      d.participants.map(&.id).should eq ["Alice", "Bob"]
      d.participants.none?(&.declared?).should be_true
    end

    it "reads every participant kind keyword" do
      d = parse(<<-PUML)
        participant P
        actor A
        boundary B
        control C
        entity E
        database D
        collections Co
        queue Q
        PUML
      d.participants.map(&.kind).should eq [
        PlantUML::ParticipantKind::Participant,
        PlantUML::ParticipantKind::Actor,
        PlantUML::ParticipantKind::Boundary,
        PlantUML::ParticipantKind::Control,
        PlantUML::ParticipantKind::Entity,
        PlantUML::ParticipantKind::Database,
        PlantUML::ParticipantKind::Collections,
        PlantUML::ParticipantKind::Queue,
      ]
    end

    it "takes the id from the unquoted half of an alias, whichever side it is on" do
      a = parse(%(participant "Long Name" as L\nL -> Bob : x))
      a.participants.first.id.should eq "L"
      a.participants.first.name.should eq "Long Name"

      b = parse(%(participant L2 as "Long Two"\nL2 -> Bob : x))
      b.participants.first.id.should eq "L2"
      b.participants.first.name.should eq "Long Two"
    end

    it "refuses a declaration that quotes both halves of as, as the reference implementation does" do
      d = parse(%(participant "Foo" as "Foo-Bar"\nAlice -> Bob : x))
      d.unsupported.size.should eq 1
      d.unsupported.first.detail.not_nil!.should contain "names no id"
    end

    it "reads an alias, a stereotype and a colour off one declaration" do
      d = parse(%(participant "The Store" as S <<service>> #99FF99))
      p = d.participants.first
      p.id.should eq "S"
      p.name.should eq "The Store"
      p.stereotype.should eq "service"
      p.color.should eq "#99FF99"
    end

    it "puts every unordered participant before every ordered one, whatever the source order" do
      # Six cases pinned this down against the reference implementation;
      # this is the one that makes the rule undeniable, because `Big` is
      # declared first and drawn last.
      d = parse("participant Big order 99\nZed -> Amy : x")
      d.participants.map(&.id).should eq ["Zed", "Amy", "Big"]
    end

    it "sorts the ordered participants among themselves, ascending" do
      d = parse(<<-PUML)
        participant Last order 30
        participant Middle order 20
        participant First order 10
        PUML
      d.participants.map(&.id).should eq ["First", "Middle", "Last"]
    end

    it "does not let a low order number jump ahead of an unordered participant" do
      d = parse("Zed -> Amy : x\nparticipant Later order 1")
      d.participants.map(&.id).should eq ["Zed", "Amy", "Later"]
    end

    it "records the box a participant was declared inside" do
      d = parse(<<-PUML)
        box "Internal" #LightBlue
        participant A
        participant B
        end box
        participant C
        PUML
      d.participants.map(&.box).should eq ["Internal", "Internal", nil]
    end
  end

  describe "the hyphen rule" do
    it "refuses an unquoted participant name containing a hyphen" do
      d = parse("Foo-Bar -> Baz : x\nAlice -> Bob : x")
      d.unsupported.size.should eq 1
      d.unsupported.first.detail.not_nil!.should contain "may not contain a hyphen"
      d.renderable?.should be_false
    end

    it "accepts the same name once it is quoted" do
      d = parse(%("Foo-Bar" -> Baz : x))
      d.unsupported.should be_empty
      d.participants.map(&.id).should eq ["Foo-Bar", "Baz"]
    end

    it "allows a hyphen anywhere that is not a name" do
      d = parse(<<-PUML)
        title A-B-C
        alt re-entrant
        Alice -> Bob : re-entrant
        end
        PUML
      d.unsupported.should be_empty
      d.title.should eq "A-B-C"
      d.messages.first.label.should eq "re-entrant"
    end
  end

  describe "arrows" do
    it "reads a single dash as solid and a doubled dash as dotted" do
      PlantUML::Arrow.parse("->").not_nil!.style.should eq PlantUML::LineStyle::Solid
      PlantUML::Arrow.parse("-->").not_nil!.style.should eq PlantUML::LineStyle::Dotted
    end

    it "counts the dashes across a bracketed decoration, so -[bold]-> is dotted" do
      # The reference implementation draws `-[#red]>` solid and
      # `-[bold]->` dotted, which is invisible until you count.
      PlantUML::Arrow.parse("-[#red]>").not_nil!.style.should eq PlantUML::LineStyle::Solid
      PlantUML::Arrow.parse("-[bold]->").not_nil!.style.should eq PlantUML::LineStyle::Dotted
      PlantUML::Arrow.parse("-[bold]->").not_nil!.color.should eq "bold"
      # `dashed`, `dotted` and `hidden` are read, not just kept (formal-spec/03, D9)
      PlantUML::Arrow.parse("-[dashed]>").not_nil!.style.should eq PlantUML::LineStyle::Dotted
      PlantUML::Arrow.parse("-[plain]>").should be_nil
    end

    it "reads direction off < and > and off the half-head slashes" do
      PlantUML::Arrow.parse("->").not_nil!.direction.should eq PlantUML::Direction::LeftToRight
      PlantUML::Arrow.parse("<-").not_nil!.direction.should eq PlantUML::Direction::RightToLeft
      PlantUML::Arrow.parse("<->").not_nil!.direction.should eq PlantUML::Direction::Bidirectional
      PlantUML::Arrow.parse("\\\\-").not_nil!.direction.should eq PlantUML::Direction::RightToLeft
      PlantUML::Arrow.parse("-\\").not_nil!.direction.should eq PlantUML::Direction::LeftToRight
    end

    it "treats x and o as decorations rather than as a direction" do
      lost = PlantUML::Arrow.parse("x->").not_nil!
      lost.direction.should eq PlantUML::Direction::LeftToRight
      lost.left_head.should eq PlantUML::Head::Cross

      # `x` replaces the head at its end; `o` adds a circle and keeps the
      # head (formal-spec/03, S3, T23): the "terminator wins" rule holds
      # for `x` only.
      crossed = PlantUML::Arrow.parse("->x").not_nil!
      crossed.right_head.should eq PlantUML::Head::Cross

      circle = PlantUML::Arrow.parse("->o").not_nil!
      circle.direction.should eq PlantUML::Direction::LeftToRight
      circle.right_head.should eq PlantUML::Head::Open
      circle.right_circle?.should be_true
    end

    it "reads a doubled head as the thin async arrowhead" do
      PlantUML::Arrow.parse("->>").not_nil!.right_head.should eq PlantUML::Head::Thin
    end

    it "is nil for a lexeme with no dash in it at all" do
      PlantUML::Arrow.parse("..>").should be_nil
      PlantUML::Arrow.parse("Alice").should be_nil
    end
  end

  describe "messages" do
    it "needs no space around the arrow" do
      d = parse("A->B: x")
      d.messages.first.from.should eq "A"
      d.messages.first.to.should eq "B"
      d.messages.first.label.should eq "x"
    end

    it "takes everything after the first colon as the label, arrows included" do
      d = parse("Alice -> Bob : a -> b : c")
      d.messages.first.label.should eq "a -> b : c"
    end

    it "accepts a message with no label and one with an empty label" do
      parse("Alice -> Bob").messages.first.label.should be_nil
      parse("Alice -> Bob :").messages.first.label.should be_nil
    end

    it "reads a self-message as one participant on both ends" do
      d = parse("Alice -> Alice : think")
      d.participants.size.should eq 1
      d.messages.first.self_message?.should be_true
    end

    it "reads [ and ] as the diagram's edges rather than as participants" do
      d = parse("[-> Alice : in\nAlice ->] : out")
      d.participants.map(&.id).should eq ["Alice"]
      d.messages.first.from.should eq "["
      d.messages.last.to.should eq "]"
    end

    it "reads the ++ and -- activation shorthands off the end of a message" do
      d = parse("Alice -> Bob ++ : start\nBob --> Alice -- : done")
      d.messages.first.activates?.should be_true
      d.messages.first.label.should eq "start"
      d.messages.last.deactivates?.should be_true
      d.messages.last.label.should eq "done"
    end
  end

  describe "lifelines" do
    it "reads activate, deactivate and destroy, with an optional colour" do
      d = parse(<<-PUML)
        activate Bob
        activate Carol #FFBBBB
        deactivate Carol
        destroy Carol
        PUML
      actions = d.elements.compact_map(&.as?(PlantUML::Lifeline))
      actions.map(&.action).should eq [
        PlantUML::Lifeline::Action::Activate,
        PlantUML::Lifeline::Action::Activate,
        PlantUML::Lifeline::Action::Deactivate,
        PlantUML::Lifeline::Action::Destroy,
      ]
      actions[1].color.should eq "#FFBBBB"
    end

    it "reads return as its own element rather than as a message" do
      d = parse("Alice -> Bob ++ : ask\nreturn answer")
      d.elements.last.as(PlantUML::Return).label.should eq "answer"
    end
  end

  describe "notes" do
    it "reads every note placement" do
      d = parse(<<-PUML)
        note left : a
        note right : b
        note over Alice : c
        note over Alice, Bob : d
        note left of Bob : e
        note right of Alice : f
        PUML
      d.notes.map(&.position).should eq [
        PlantUML::NotePosition::Left,
        PlantUML::NotePosition::Right,
        PlantUML::NotePosition::Over,
        PlantUML::NotePosition::Over,
        PlantUML::NotePosition::LeftOf,
        PlantUML::NotePosition::RightOf,
      ]
      d.notes[3].participants.should eq ["Alice", "Bob"]
    end

    it "reads a multi-line note terminated by end note" do
      d = parse(<<-PUML)
        note over Alice
          first line
          second line
        end note
        Alice -> Bob : x
        PUML
      d.notes.first.text.should eq "first line\nsecond line"
      d.messages.size.should eq 1
    end

    it "reads hnote and rnote as note shapes" do
      d = parse("hnote over Alice : h\nrnote over Bob : r")
      d.notes.map(&.shape).should eq [
        PlantUML::NoteShape::Hexagon,
        PlantUML::NoteShape::Rectangle,
      ]
    end

    it "reads a note's background colour without acting on it" do
      d = parse("note over Alice #FFAAAA : coloured")
      d.notes.first.color.should eq "#FFAAAA"
      d.notes.first.text.should eq "coloured"
    end
  end

  describe "grouping" do
    it "reads every group-opening keyword" do
      d = parse(<<-PUML)
        alt a
        else b
        end
        opt c
        end
        loop 1000 times
        end
        par
        else
        end
        break d
        end
        critical e
        end
        group f
        end
        Alice -> Bob : x
        PUML
      d.elements.compact_map(&.as?(PlantUML::GroupStart)).map(&.kind).should eq [
        PlantUML::GroupKind::Alt,
        PlantUML::GroupKind::Opt,
        PlantUML::GroupKind::Loop,
        PlantUML::GroupKind::Par,
        PlantUML::GroupKind::Break,
        PlantUML::GroupKind::Critical,
        PlantUML::GroupKind::Group,
      ]
      d.unsupported.should be_empty
    end

    it "refuses and as a par separator, because the reference implementation does" do
      # Mermaid separates `par` branches with `and`; PlantUML rejects the
      # whole diagram for it. Checked: `par ... and ... end` is a syntax
      # error in 1.2026.8 and `par ... else ... end` is not.
      d = parse("par\nAlice -> Bob : x\nand\nAlice -> Carol : y\nend")
      d.unsupported.map(&.construct).should eq ["and"]
      d.unsupported.first.detail.not_nil!.should contain "separated by `else`"
    end

    it "reads a group's bracketed second label" do
      d = parse("group My label [second label]\nend")
      g = d.elements.first.as(PlantUML::GroupStart)
      g.label.should eq "My label"
      g.secondary_label.should eq "second label"
    end

    it "accepts end group as well as a bare end" do
      d = parse("Alice -> Bob : x\ngroup L\nend group")
      d.elements.last.should be_a PlantUML::GroupEnd
      d.unsupported.should be_empty
    end
  end

  describe "dividers, delays and gaps" do
    it "reads a == divider and its text" do
      d = parse("== Phase Two ==")
      d.elements.first.as(PlantUML::Divider).text.should eq "Phase Two"
    end

    it "reads ... as a delay, with or without text" do
      d = parse("participant A\n...\n...five minutes later...")
      spacers = d.elements[1..].map(&.as(PlantUML::Spacer))
      spacers.map(&.kind).should eq [PlantUML::Spacer::Kind::Delay, PlantUML::Spacer::Kind::Delay]
      spacers.last.text.should eq "five minutes later"
    end

    it "reads both vertical-gap forms, bare and with a pixel count" do
      d = parse("participant A\n|||\n||45||")
      spacers = d.elements[1..].map(&.as(PlantUML::Spacer))
      spacers.map(&.kind).should eq [PlantUML::Spacer::Kind::Gap, PlantUML::Spacer::Kind::Gap]
      spacers.last.pixels.should eq 45
    end
  end

  describe "autonumber" do
    it "reads a bare autonumber, a start, and a start with an increment" do
      d = parse("participant A\nautonumber\nautonumber 10\nautonumber 40 10")
      numbers = d.elements[1..].map(&.as(PlantUML::Autonumber))
      numbers[0].start.should be_nil
      numbers[1].start.should eq 10
      numbers[2].start.should eq 40
      numbers[2].increment.should eq 10
    end

    it "reads autonumber stop and resume" do
      d = parse("participant A\nautonumber stop\nautonumber resume")
      d.elements[1..].map(&.as(PlantUML::Autonumber)).map(&.action).should eq [
        PlantUML::Autonumber::Action::Stop,
        PlantUML::Autonumber::Action::Resume,
      ]
    end

    it "keeps an autonumber format string verbatim rather than interpreting it" do
      d = parse(%(autonumber "<b>[000]"))
      d.elements.first.as(PlantUML::Autonumber).format.should eq "<b>[000]"
    end
  end

  describe "titles and captions" do
    it "reads title, header, footer and caption" do
      d = parse(<<-PUML)
        title My Title
        header My Header
        footer My Footer
        caption My Caption
        PUML
      d.title.should eq "My Title"
      d.header.should eq "My Header"
      d.footer.should eq "My Footer"
      d.caption.should eq "My Caption"
    end

    it "reads a multi-line title terminated by end title" do
      d = parse("title\n  line one\n  line two\nend title\nAlice -> Bob : x")
      d.title.should eq "line one\nline two"
      d.messages.size.should eq 1
    end

    # 08 §8.16 C4 and C5 (lane-puml-chrome).
    it "keeps a header's and a footer's left, center or right, the last one winning whole" do
      d = parse("left header H\nright footer F\nAlice -> Bob : x")
      d.heading_aligns.should eq({"header" => PlantUML::LegendHorizontal::Left, "footer" => PlantUML::LegendHorizontal::Right})
      parse("left header H\nheader I\nAlice -> Bob : x").heading_aligns.should be_empty
      parse("center footer\nF\nend footer\nAlice -> Bob : x").heading_aligns.should eq({"footer" => PlantUML::LegendHorizontal::Center})
    end

    it "flags a heading block whose lines are indented unequally or end in spaces" do
      parse("title\n  a\n    b\nend title\nAlice -> Bob : x").heading_padded.should eq Set{"title"}
      parse("title\n  a\n  b\nend title\nAlice -> Bob : x").heading_padded.should be_empty
      parse("caption\nC \nend caption\nAlice -> Bob : x").heading_padded.should eq Set{"caption"}
      parse("title\n  a\n    b\nend title\ntitle T\nAlice -> Bob : x").heading_padded.should be_empty
    end
  end

  describe "skinparam" do
    it "separates the layout-affecting skinparams from the cosmetic ones" do
      d = parse("participant A\nskinparam maxMessageSize 320\nskinparam ArrowColor red")
      params = d.elements[1..].map(&.as(PlantUML::Skinparam))
      params.map(&.layout?).should eq [true, false]
      d.skinparams["maxMessageSize"].should eq "320"
    end

    it "flattens a skinparam block into prefixed keys" do
      d = parse("skinparam sequence {\n  ArrowColor red\n  ParticipantPadding 20\n}")
      d.skinparams.keys.should eq ["sequenceArrowColor", "sequenceParticipantPadding"]
    end

    it "reads the hide footbox directive" do
      parse("hide footbox").footbox?.should be_false
      parse("Alice -> Bob").footbox?.should be_true
    end
  end

  describe "what it refuses" do
    it "names the preprocessor directive it will not run" do
      d = parse("!theme plain\nAlice -> Bob : x")
      d.unsupported.map(&.construct).should eq ["!theme"]
      d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::Preprocessor
      d = parse("!include common.puml\nAlice -> Bob : x")
      d.unsupported.map(&.construct).should eq ["an !include of a local file where no files can be read (common.puml)"]
      d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::Preprocessor
    end

    it "names a skin as not implemented rather than dropping it" do
      d = parse("Alice -> Bob : x\nskin rose")
      d.unsupported.map(&.construct).should eq ["skin"]
      d.unsupported.first.reason.should eq PlantUML::Unsupported::Reason::NotImplemented
    end

    it "keeps an unsupported line's number and source so a reader can be pointed at it" do
      d = parse("Alice -> Bob : x\n!define FOO 1")
      u = d.unsupported.first
      u.line_number.should eq 2
      u.source.should eq "!define FOO 1"
      u.message.should contain "not in burl's preprocessor subset: !define"
    end

    it "is not renderable when anything in it is unsupported" do
      d = parse("Alice -> Bob : x\n!include other.puml")
      d.messages.size.should eq 1
      d.renderable?.should be_false
    end

    it "turns an unrecognised line into an element rather than discarding it" do
      # The structural rule of the whole parser: element count never
      # drops below the number of significant lines.
      d = parse("Alice -> Bob : x\nthis line means nothing\nBob -> Alice : y")
      d.elements.size.should eq 3
      d.unsupported.map(&.construct).should eq ["this"]
    end
  end

  # The repo's own diagrams are checked by `corpus-check.sh` rather than
  # from here, because they live outside the shard and a spec that
  # reaches up out of its own directory is a spec that only runs from
  # one place. `plantumlChecks.plantuml-corpus` hands the script both trees.
end
