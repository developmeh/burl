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
    "skinparam participantFontSize 0\nA -> B"                                                 => "skinparam participantFontSize 0",
    "skinparam ArrowFontSize big\nA -> B : x"                                                 => "skinparam ArrowFontSize big",
    "skinparam style rose\nA -> B"                                                            => "skinparam style rose",
    "skinparam defaultTextAlignment center\nA -> B : x\nactivate B"                           => "skinparam defaultTextAlignment with a Lifeline",
    "skinparam defaultTextAlignment center\nskinparam sequenceMessageAlign right\nA -> B : x" => "skinparam defaultTextAlignment with sequenceMessageAlign",
    "skinparam defaultTextAlignment right\nA -> B : x"                                        => "skinparam defaultTextAlignment right",
    "skinparam Shadowing true\nA -> B : x"                                                    => "skinparam Shadowing true",
    "skinparam participantFontSize 13.5\nA -> B : x"                                          => "skinparam participantFontSize 13.5",
    "skinparam ArrowFontSize 12.5\nA -> B : x"                                                => "skinparam ArrowFontSize 12.5",
    "skinparam actorFontSize 10.0\nactor A\nA -> B : x"                                       => "skinparam actorFontSize 10.0",
    "skinparam defaultFontSize 12.5\nskinparam defaultFontSize 12\nA -> B : x"                => "skinparam defaultFontSize 12.5",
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

  # 1.2026.8 draws each of these byte for byte as the source without the
  # key: `no` is 0 in any case, and the digits-and-dots values parse to 0
  # (measured 2026-11-07, plan 318 lane-puml-shadowing). The body reaches
  # every element a shadow would touch.
  body = "actor U\nparticipant Alice\ndatabase D\nU -> Alice ++ : hello\nnote right of Alice : a note\n" \
         "group g [lab]\nAlice -> D : q\nhnote over D : h\nend\n== div ==\nref over U, Alice : r\n" \
         "Alice --> U -- : ok\n...\nD -> D : self"
  {"Shadowing no", "Shadowing No", "Shadowing NO", "Shadowing 0abc", "Shadowing -0", "Shadowing 0.",
   "Shadowing .0", "Shadowing 0.00", "noteShadowing no", "Shadowing off\nskinparam Shadowing no"}.each do |key|
    it "draws `#{key.lines.last}` exactly as no Shadowing at all" do
      plain = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n#{body}\n@enduml\n")))
      off = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nskinparam #{key}\n#{body}\n@enduml\n")))
      off.should eq(plain)
    end
  end
end

# A value that leaves no number is depth 0 on 1.2026.10 (upstream
# 96380842, plan 1354 G1). 1.2026.8 crashed on each of them. Each
# fixture is the picture oracle's own SVG
# (`fixtures/render/oracle/shadow-*.svg` beside its `.puml`), recorded
# 2026-11-17 from PlantUML 1.2026.10 (a00eddaf), with the body above.
# 1.2026.10 draws the group's border twice, so its body frames are
# dropped, as render_amp_notes_spec does for a group.
describe "skinparam Shadowing with no number, as 1.2026.10 draws it" do
  dir = Path[__DIR__, "fixtures", "render", "oracle"]
  # `false` is the control: the same body with a value 1.2026.8 drew too.
  {"false", "off", "off-upper", "none", "on", "dot", "dots", "note-off"}.each do |name|
    it "draws shadow-#{name} as the oracle does" do
      recorded = File.read(dir / "shadow-#{name}.svg")
      recorded.includes?("<filter").should be_false
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(File.read(dir / "shadow-#{name}.puml"))))
      SvgGeometry.size_difference(recorded, svg, drop_body_frames: true).should be_nil
      SvgGeometry.difference(recorded, svg, drop_body_frames: true).should be_nil
    end
  end

  # A depth-0 key written after the participants (late-off, late-false,
  # late-note-zero) or after the first message (late-mid) draws the plain
  # SVG on 1.2026.10 too, so SkinPosition lets it through when every
  # Shadowing line in the diagram is depth 0 (plan 1354, G1's backlog
  # line, recorded 2026-11-17).
  {"late-off", "late-false", "late-mid", "late-note-zero"}.each do |name|
    it "draws shadow-#{name} as the oracle does" do
      recorded = File.read(dir / "shadow-#{name}.svg")
      recorded.includes?("<filter").should be_false
      svg = PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(File.read(dir / "shadow-#{name}.puml"))))
      SvgGeometry.size_difference(recorded, svg, drop_body_frames: true).should be_nil
      SvgGeometry.difference(recorded, svg, drop_body_frames: true).should be_nil
    end
  end

  # `Shadowing 1` early and `off` after the participants: 1.2026.10
  # shadows 8 elements, where an early `1` alone shadows 15 (shadow-one),
  # so the depth changes at the late line. The diagram's last `Shadowing`
  # reads 0, so the by-name check passes it, and SkinPosition refuses the
  # late line by position.
  it "refuses shadow-late-mixed by its position" do
    File.read(dir / "shadow-late-mixed.svg").includes?("<filter").should be_true
    expect_raises(PlantUML::Render::Refused, "skinparam Shadowing written after the actor") do
      PlantUML::Render::Layout.compute(PlantUML.parse(File.read(dir / "shadow-late-mixed.puml")))
    end
  end

  # A late `1` shadows 7 elements on 1.2026.10, against 15 for an early
  # one (shadow-one), so it is not drawn the same. The shard refuses it by
  # name.
  it "refuses shadow-late-one by name" do
    File.read(dir / "shadow-late-one.svg").includes?("<filter").should be_true
    expect_raises(PlantUML::Render::Refused, "skinparam Shadowing 1") do
      PlantUML::Render::Layout.compute(PlantUML.parse(File.read(dir / "shadow-late-one.puml")))
    end
  end

  # The positive control: a depth of 1 draws a drop-shadow filter on the
  # same body, and the shard refuses it by name.
  it "refuses shadow-one, which the oracle draws with a filter" do
    File.read(dir / "shadow-one.svg").includes?("<filter").should be_true
    expect_raises(PlantUML::Render::Refused, "skinparam Shadowing 1") do
      PlantUML::Render::Layout.compute(PlantUML.parse(File.read(dir / "shadow-one.puml")))
    end
  end
end

# A depth above 0 is refused by name until shadows are drawn (measured
# 2026-11-07, plan 318 lane-puml-shadowing).
describe "skinparam Shadowing on" do
  {
    "Shadowing yes"   => "skinparam Shadowing yes",
    "Shadowing off2"  => "skinparam Shadowing off2",
    "Shadowing -1"    => "skinparam Shadowing -1",
    "noteShadowing 1" => "skinparam noteShadowing 1",
  }.each do |key, reason|
    it "refuses `#{key}`" do
      expect_raises(PlantUML::Render::Refused, reason) do
        PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\nskinparam #{key}\nA -> B : x\n@enduml\n"))
      end
    end
  end

  it "reads `true` and `yes` as 3, keeps only the digits and dots of anything else, and 0 where they are no number" do
    {"true" => 3.0, "Yes" => 3.0, "1e0" => 10.0, "0e5" => 5.0, "x0" => 0.0, "off" => 0.0, "1.2.3" => 0.0, "." => 0.0}.each do |v, depth|
      PlantUML::Render::Shadowing.depth(v).should eq(depth)
    end
  end
end

# 07's 22 geometric rows, each drawn or refused by name. Drawn: the four
# wrap and alignment rows and responseMessageBelowArrow (slices 1-2),
# BoxPadding (slice 5), footbox as a skinparam (`skinparam-footbox-hide`),
# and here strictuml, defaultFontSize, the <x>FontSize row (arrow and
# participant), MinClassWidth, SequenceMessagePadding and -Margin, and
# defaultTextAlignment; `dpi` and `scale` in render_scale_spec.cr
# (lane-puml-geom6); Padding in render_padding_spec.cr (lane-puml-padding,
# 07 T139). Shadowing true is refused above; `skin rose` is
# refused at parse ("burl does not draw this yet: skin", unsupported_spec).
# The rest are refused here.
describe "07's geometric rows this slice does not draw" do
  {
    "skinparam defaultFontName Courier\nA -> B : x" => "skinparam defaultFontName",
    "skinparam titleFontSize 20\nA -> B : x"        => "skinparam titleFontSize",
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
# above and in render_spec.cr hold what "drawn" draws. One row is
# geometric only in the classic engine: `maxAsciiMessageLength` changes
# no teoz SVG on either version (measured 2026-10-11, lane-puml-geom6),
# so it is `:ignored`, drawn exactly as the source without it.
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
      "skinparam Padding 10"                     => {"A -> B : x", nil},
      "skinparam defaultFontSize 20"             => {"A -> B : x", nil},
      "skinparam defaultFontName Courier"        => {"A -> B : x", "skinparam defaultFontName"},
      "skinparam ArrowFontSize 20"               => {"A -> B : x", nil},
      "skinparam MinClassWidth 100"              => {"A -> B : x", nil},
      "skinparam SequenceMessagePadding 10"      => {"A -> B : x", nil},
      "skinparam SequenceMessageMargin 10"       => {"A -> B : x", nil},
      "skinparam defaultTextAlignment center"    => {"participant A\nparticipant B\nparticipant C\nA -> C : x", nil},
      "skinparam actorStyle awesome"             => {"actor A\nA -> B : x", nil},
      "skinparam dpi 192"                        => {"A -> B : x", nil},
      "scale 2"                                  => {"A -> B : x", nil},
      "skinparam maxAsciiMessageLength 3"        => {"A -> B : x", :ignored},
      "skinparam footbox hide"                   => {"A -> B : x", nil},
      "skin rose"                                => {"A -> B : x", "an incomplete or refused diagram"},
    }
    rows.size.should eq(22)
    draw = ->(src : String) { PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{src}\n@enduml\n"))) }
    rows.each do |param, (body, refusal)|
      case refusal
      when :ignored
        draw.call("#{param}\n#{body}").should eq(draw.call(body))
      when String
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
