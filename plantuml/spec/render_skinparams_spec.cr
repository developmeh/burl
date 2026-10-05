require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# Plan 318 slice 6: 07's geometric skinparams, each against the oracle's
# own SVG (1.2026.3, recorded 2026-10-05 into `fixtures/render/o3/`),
# compared element by element to three decimals: these sit on rounding
# boundaries in the fourth too often for a byte comparison.
describe "07's geometric skinparams" do
  {
    "font-participant"        => "skinparam participantFontSize 20\nautonumber\nAlice -> Bob : hello\nBob -> Bob : self\n[-> Alice : in",
    "font-arrow"              => "skinparam ArrowFontSize 20\nautonumber\nAlice -> Bob : hello\nBob -> Bob : self\n[-> Alice : in",
    "font-default"            => "skinparam defaultFontSize 20\nautonumber\nAlice -> Bob : hello\nBob -> Bob : self\n[-> Alice : in",
    "font-default-box"        => "skinparam defaultFontSize 20\nbox \"bx\"\nparticipant Alice\nend box\nAlice -> Bob : hello",
    "font-default-legend"     => "skinparam defaultFontSize 20\nAlice -> Bob : hello\nlegend\nlg\nendlegend",
    "style-strictuml"         => "skinparam style strictuml\nAlice -> Bob : hello\nBob --> Alice : back\nAlice -> Alice : self\n[-> Bob : in",
    "text-align-messages"     => "skinparam defaultTextAlignment center\nparticipant A\nparticipant B\nparticipant C\nA -> C : x\nC -> A : two\\nlonger line\nA -> A : s\\nlonger",
    "text-align-legend"       => "skinparam defaultTextAlignment center\nA -> B : x\nlegend\nl1\nlonger legend line\nendlegend",
    "font-default-last"       => "skinparam participantFontSize 8\nskinparam defaultFontSize 12\nA -> B : two\\nlines here\nB ->] : out",
    "font-kind-last"          => "skinparam defaultFontSize 12\nskinparam participantFontSize 8\nskinparam ArrowFontSize 16\nA -> B : two\\nlines here\nB ->] : out",
    "font-arrow-then-default" => "skinparam ArrowFontSize 20\nskinparam defaultFontSize 10\nautonumber\nA -> B : m",
  }.each do |file, body|
    it "draws #{body.inspect} as the oracle does (#{file})" do
      src = "@startuml\n!pragma teoz true\n#{body}\n@enduml\n"
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
      recorded = File.read(Path[__DIR__, "fixtures", "render", "o3", "#{file}.svg"])
      SvgGeometry.difference(recorded, svg).should be_nil
    end
  end

  {
    "skinparam defaultFontSize 20\nA -> B : x\nnote left : n"                                 => "skinparam defaultFontSize with a Note",
    "skinparam defaultFontSize 20\nA -> B : x\n== d ==\nA -> B"                               => "skinparam defaultFontSize with a Divider",
    "skinparam participantFontSize 0\nA -> B"                                                 => "skinparam participantFontSize 0",
    "skinparam ArrowFontSize big\nA -> B : x"                                                 => "skinparam ArrowFontSize big",
    "skinparam style rose\nA -> B"                                                            => "skinparam style rose",
    "skinparam defaultTextAlignment center\nA -> B : x\nnote left : n"                        => "skinparam defaultTextAlignment with a Note",
    "skinparam defaultTextAlignment center\nskinparam sequenceMessageAlign right\nA -> B : x" => "skinparam defaultTextAlignment with sequenceMessageAlign",
    "skinparam defaultTextAlignment right\nA -> B : x"                                        => "skinparam defaultTextAlignment right",
    "skinparam Shadowing true\nA -> B : x"                                                    => "skinparam Shadowing true",
    "skinparam participantFontSize 13.5\nA -> B : x"                                          => "skinparam participantFontSize 13.5",
    "skinparam ArrowFontSize 12.5\nA -> B : x"                                                => "skinparam ArrowFontSize 12.5",
    "skinparam actorFontSize 10.0\nactor A\nA -> B : x"                                       => "skinparam actorFontSize 10.0",
    "skinparam defaultFontSize 12.5\nskinparam defaultFontSize 12\nA -> B : x"                => "skinparam defaultFontSize 12.5",
    "skinparam MinClassWidth 90\nA -> B : m\nnote over A : a note"                            => "skinparam MinClassWidth with a Note",
    "skinparam wrapWidth 120\nA -> B : m\nnote over A : a note"                               => "skinparam wrapWidth with a Note",
    "skinparam SequenceMessagePadding 4\nskinparam SequenceMessageMargin 4\nA -> B : x"       => "skinparam SequenceMessagePadding with SequenceMessageMargin",
    "skinparam SequenceMessageMargin 4\nA -> B"                                               => "an unlabelled message under SequenceMessageMargin",
    "skinparam SequenceMessageMargin 4\nA -> A"                                               => "an unlabelled message under SequenceMessageMargin",
    "skinparam SequenceMessagePadding -2\nA -> B : x"                                         => "skinparam SequenceMessagePadding -2",
    "skinparam SequenceMessageMargin 2.5\nA -> B : x"                                         => "skinparam SequenceMessageMargin 2.5",
  }.each do |body, reason|
    it "refuses #{reason}" do
      expect_raises(PlantUML::Render::Refused, reason) do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n"))
      end
    end
  end
end

describe "skinparam Shadowing off" do
  {"false", "0", "0.0", "FALSE"}.each do |v|
    it "draws `Shadowing #{v}` exactly as no Shadowing at all" do
      plain = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nAlice -> Bob : hello\n@enduml\n")))
      off = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nskinparam Shadowing #{v}\nAlice -> Bob : hello\n@enduml\n")))
      off.should eq(plain)
    end
  end
end

# 07's 22 geometric rows, each drawn or refused by name. Drawn: the four
# wrap and alignment rows and responseMessageBelowArrow (slices 1-2),
# BoxPadding (slice 5), footbox as a skinparam (`skinparam-footbox-hide`),
# and here strictuml, defaultFontSize, the <x>FontSize row (arrow and
# participant), MinClassWidth, SequenceMessagePadding and -Margin, and
# defaultTextAlignment. Shadowing true is refused above; `skin rose` is
# refused at parse ("burl does not draw this yet: skin", unsupported_spec).
# The rest are refused here.
describe "07's geometric rows this slice does not draw" do
  {
    "skinparam Padding 10\nA -> B : x"                  => "skinparam Padding",
    "skinparam defaultFontName Courier\nA -> B : x"     => "skinparam defaultFontName",
    "skinparam titleFontSize 20\nA -> B : x"            => "skinparam titleFontSize",
    "skinparam actorStyle awesome\nactor A\nA -> B : x" => "skinparam actorStyle",
    "skinparam actorStyle hollow\nactor A\nA -> B : x"  => "skinparam actorStyle",
    "skinparam dpi 192\nA -> B : x"                     => "skinparam dpi",
    "scale 2\nA -> B : x"                               => "Scale",
    "skinparam maxAsciiMessageLength 3\nA -> B : x"     => "skinparam maxAsciiMessageLength",
  }.each do |body, reason|
    it "refuses #{reason} (#{body.lines.first})" do
      expect_raises(PlantUML::Render::Refused, reason) do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml\n"))
      end
    end
  end
end

# The tally CONFORMANCE.md cites: each of 07's 22 geometric rows, as one
# source, is either drawn -- differently from the same source without
# it, so it is not ignored -- or refused with its name. The fixtures
# above and in render_spec.cr hold what "drawn" draws.
describe "07's 22 geometric rows" do
  it "draws or refuses by name each of 07's 22 geometric rows" do
    rows = {
      "skinparam maxMessageSize 40"              => {"Alice -> Bob : hello world wraps", nil},
      "skinparam wrapMessageWidth 40"            => {"Alice -> Bob : hello world wraps", nil},
      "skinparam wrapWidth 40"                   => {"Alice -> Bob : hello world wraps", nil},
      "skinparam sequenceMessageAlign right"     => {"Alice -> Bob : r\\nlonger line", nil},
      "skinparam responseMessageBelowArrow true" => {"Alice <-- Bob : under", nil},
      "skinparam BoxPadding 20"                  => {"box\nparticipant A\nend box\nA -> B : x", nil},
      "skinparam style strictuml"                => {"A -> B : x", nil},
      "skinparam Shadowing true"                 => {"A -> B : x", "skinparam Shadowing true"},
      "skinparam Padding 10"                     => {"A -> B : x", "skinparam Padding"},
      "skinparam defaultFontSize 20"             => {"A -> B : x", nil},
      "skinparam defaultFontName Courier"        => {"A -> B : x", "skinparam defaultFontName"},
      "skinparam ArrowFontSize 20"               => {"A -> B : x", nil},
      "skinparam MinClassWidth 100"              => {"A -> B : x", nil},
      "skinparam SequenceMessagePadding 10"      => {"A -> B : x", nil},
      "skinparam SequenceMessageMargin 10"       => {"A -> B : x", nil},
      "skinparam defaultTextAlignment center"    => {"participant A\nparticipant B\nparticipant C\nA -> C : x", nil},
      "skinparam actorStyle awesome"             => {"actor A\nA -> B : x", "skinparam actorStyle"},
      "skinparam dpi 192"                        => {"A -> B : x", "skinparam dpi"},
      "scale 2"                                  => {"A -> B : x", "Scale"},
      "skinparam maxAsciiMessageLength 3"        => {"A -> B : x", "skinparam maxAsciiMessageLength"},
      "skinparam footbox hide"                   => {"A -> B : x", nil},
      "skin rose"                                => {"A -> B : x", "an incomplete or refused diagram"},
    }
    rows.size.should eq(22)
    draw = ->(src : String) { PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{src}\n@enduml\n"))) }
    rows.each do |param, (body, refusal)|
      if refusal
        expect_raises(PlantUML::Render::Refused, refusal) { draw.call("#{param}\n#{body}") }
      else
        draw.call("#{param}\n#{body}").should_not eq(draw.call(body))
      end
    end
    # skin rose's name is given at parse (R7), not by the renderer.
    PlantUML.parse("@startuml\nA -> B : x\nskin rose\n@enduml\n").unsupported.first.message.should start_with("burl does not draw this yet: skin")
  end
end

# Only wrapWidth reaches a note: with the other two wrap keys a note is
# drawn as with none (measured 2026-10-05 on 1.2026.3).
describe "the message-only wrap keys with a note" do
  {"maxMessageSize", "wrapMessageWidth"}.each do |key|
    it "draws a note under #{key} as under no wrap key" do
      draw = ->(src : String) { PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{src}\n@enduml\n"))) }
      note = "A -> B : m\nnote over A : a note with many words that would wrap"
      draw.call("skinparam #{key} 120\n#{note}").should eq(draw.call(note))
    end
  end
end
