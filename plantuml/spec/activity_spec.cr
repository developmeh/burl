require "./spec_helper"
require "../src/plantuml/cli"
require "./svg_geometry"

# New-syntax activity diagrams (plan 2220, N1+N2; formal-spec 15). Each
# fixture in `fixtures/activity/` is a source and the page 1.2026.10 drew
# for it, recorded 2026-12-05.
module ActivitySpec
  DIR = Path[__DIR__, "fixtures", "activity"]

  # Plan 2220's N1 sources (b01-b06, b44), and the page probes behind
  # S4 and S5.
  PAGES = %w(beta-01 beta-02 beta-03 beta-05 beta-06 beta-44 beta-07 beta-08 beta-09 beta-63 jar-if_stereo jar-if_is_stereo beta-10 jar-elseif_stereo jar-elseif_is_stereo
    beta-16 beta-17 beta-20 beta-21 beta-22 beta-65 jar-repeat_stereo jar-while_stereo
    beta-12 jar-switch_stereo probe-s6 probe-s7
    web-beta-36 web-beta-38 probe-n1 probe-n2 probe-n3 probe-n4
    web-beta-37 web-beta-73
    web-beta-50 web-beta-51 jar-warnings__partition_no_bracket
    web-beta-64 web-beta-66 web-beta-67 web-beta-68 web-beta-69 web-beta-70 web-beta-71 web-beta-72
    web-beta-13 web-beta-60 jar-activity-color-prefix__stereotype_color_before_switch jar-activity-color-prefix__deprecated_color_ignored jar-stereogroup__inline-semicolon-property-list
    jar-activity-color-prefix__color_before_fork web-beta-24 web-beta-25 web-beta-26 web-beta-27 web-beta-28 web-beta-29 web-beta-30
    jar-activity-color-prefix__color_before_if jar-activity-color-prefix__color_before_switch jar-activity-color-prefix__color_before_switch_three_cases jar-activity-color-prefix__color_before_while jar-activity-color-prefix__color_inside_case jar-activity-color-prefix__color_multiline_activity jar-activity-color-prefix__color_then_action jar-activity-deprecated-color__elseif_color jar-activity-deprecated-color__elseif_is_color jar-activity-deprecated-color__if_color jar-activity-deprecated-color__if_is_color jar-activity-deprecated-color__repeat_color jar-activity-deprecated-color__repeat_label_color jar-activity-deprecated-color__switch_color jar-activity-deprecated-color__while_color jar-warnings__activity_color jar-warnings__repeat_color jar-warnings__repeat_label_color probe-c1 probe-c2
    probe-g01 probe-g02 probe-g03 probe-g04 probe-g05 probe-g06 probe-g07 probe-g08 probe-g09 probe-g10
    web-beta-57 web-beta-58 probe-k01 probe-k02 probe-k03 probe-k04 probe-k05 probe-k06 probe-k07 probe-k08 probe-k09 probe-k10 probe-k11 probe-k12
    probe-k13 probe-k14 probe-k15 probe-k16 probe-k17 probe-k18 probe-k19 probe-k20 probe-k21 probe-k22 probe-k23)

  def self.source(name : String) : String
    File.read(DIR / "#{name}.puml")
  end

  def self.svg(source : String) : String
    g = PlantUML::CLI.parsed(source)
    raise "not an activity diagram" unless g.is_a?(PlantUML::Activity::Graph)
    PlantUML::Render::Svg.serialise(PlantUML::Activity::Draw.page(g))
  end

  def self.refusal(source : String) : String?
    page = IO::Memory.new
    err = IO::Memory.new
    rc = PlantUML::CLI.pipe(source, "svg", page, err)
    rc == 200 ? err.to_s.lines[2]? : nil
  end

  # Each drawn element's paint in document order, as svgcmp keys it, with
  # `#abc` read as `#aabbcc`.
  def self.paints(svg : String) : Array(String)
    hex = ->(v : String?) { v ? short_hex(v.downcase.delete(' ')) : "-" }
    SvgGeometry.elements(svg).map do |n|
      style = n["style"]? || ""
      fill = style[/fill:([^;]+)/, 1]? || n["fill"]?
      stroke = style[/stroke:([^;]+)/, 1]? || n["stroke"]?
      width = style[/stroke-width:([^;]+)/, 1]?
      dash = style[/stroke-dasharray:([^;]+)/, 1]?
      "#{n.name} f=#{hex.call(fill)} s=#{hex.call(stroke)} sw=#{width} da=#{dash} w=#{n["font-weight"]?} i=#{n["font-style"]?}"
    end
  end

  def self.short_hex(v : String) : String
    v.matches?(/\A#[0-9a-f]{3}\z/) ? "#" + v[1..].chars.map { |c| "#{c}#{c}" }.join : v
  end
end

describe "a new-syntax activity diagram's page (15 S1-S6)" do
  ActivitySpec::PAGES.each do |name|
    it "draws #{name} as the oracle does" do
      jar = File.read(ActivitySpec::DIR / "#{name}.svg")
      ours = ActivitySpec.svg(ActivitySpec.source(name))
      SvgGeometry.difference(jar, ours).should be_nil
      ActivitySpec.paints(ours).should eq(ActivitySpec.paints(jar))
      ActivitySpec.refusal(ActivitySpec.source(name)).should be_nil
    end
  end
end

describe "the activity hand-off (15 G1)" do
  it "takes a source of activity lines" do
    PlantUML::CLI.parsed("@startuml\nstart\n:a;\nstop\n@enduml\n").should be_a(PlantUML::Activity::Graph)
  end

  # Paul's quirk 2 ruling (2026-10-12): a sequence diagram with a stray
  # activity line stays a sequence diagram, refused by name.
  it "leaves a sequence diagram with a stray activity line to the sequence parser" do
    PlantUML::CLI.parsed("@startuml\nA -> B : x\n:a;\n@enduml\n").should be_a(PlantUML::Diagram)
  end

  it "leaves a participant declared before the activity line to the sequence parser" do
    PlantUML::CLI.parsed("@startuml\nparticipant A\nstart\n@enduml\n").should be_a(PlantUML::Diagram)
  end

  # The control, 2026-12-05: a class body's `- private` has the list form's
  # shape. The class factory is tried before the activity one (14 G1), and
  # takes it (plan 2216 C1+C2).
  it "leaves a class diagram with a - member to the class subset" do
    PlantUML::CLI.parsed("@startuml\nclass Foo {\n  - private\n}\n@enduml\n").should be_a(PlantUML::ClassDiagram::Graph)
  end
end

describe "what an activity diagram refuses by name (15 S9)" do
  {
    ":a;\nsplit\n:b;\nend split"                                              => "burl does not draw this yet: split in an activity diagram",
    ":a;\nnote right\n....\nend note"                                         => "burl does not draw this yet: block creole in a note in an activity diagram",
    "start\nnote right: n"                                                    => "burl does not draw this yet: a note on start in an activity diagram",
    ":a;\nif (c) then\n:b;\nendif\nnote right: n"                             => "burl does not draw this yet: a note on if in an activity diagram",
    ":a;\nnote right: n\nnote left: m"                                        => "burl does not draw this yet: a second note on an action in an activity diagram",
    ":a;\npartition P {\nnote: n\nnote: m\n:b;\n}"                            => "burl does not draw this yet: a second note on a partition in an activity diagram",
    "|Lane|\n:a;"                                                             => "burl does not draw this yet: a swimlane in an activity diagram",
    ":a|"                                                                     => "burl does not draw this yet: an action ending in an SDL mark in an activity diagram",
    ":a; <<##red>>"                                                           => "burl does not draw this yet: a stereotype on an action in an activity diagram",
    ":a; <<#red>> <<input>>"                                                  => "burl does not draw this yet: an action ending in an SDL mark in an activity diagram",
    "title T\n:a;"                                                            => "burl does not draw this yet: title in an activity diagram",
    "#red :a;"                                                                => "burl does not draw this yet: a color before an instruction in an activity diagram",
    "!pragma useVerticalIf on\nif (a) then\n:b;\nelseif (c) then\n:d;\nendif" => "burl does not draw this yet: !pragma useVerticalIf in an activity diagram",
    "stop\n:a;"                                                               => "not laid out yet: an action after a stop or an end in an activity diagram (line 3)",
    ":a;\n}"                                                                  => "burl does not draw this yet: a } with no partition in an activity diagram",
    "partition P {\n:a;"                                                      => "burl does not draw this yet: a partition with no } in an activity diagram",
    ":a;\npackage P {\n:b;\n}"                                                => "burl does not draw this yet: package in an activity diagram",
    "skinparam ArrowColor red\n:a;"                                           => "burl does not draw this yet: skinparam in an activity diagram",
    "skinparam conditionStyle diamond\nif (a) then\n:b;\nendif"               => "burl does not draw this yet: skinparam conditionStyle with an if, a while or a switch in an activity diagram",
    ":a;\nfork again"                                                         => "burl does not draw this yet: a fork again with no fork in an activity diagram",
    ":a;\nend fork"                                                           => "burl does not draw this yet: an end fork with no fork in an activity diagram",
    "fork\n:a;\nfork again\n:b;"                                              => "burl does not draw this yet: a fork with no end fork in an activity diagram",
    "fork\n:a;\n->x;\nfork again\n:b;\nend fork"                              => "burl does not draw this yet: an arrow label at the end of a fork branch in an activity diagram",
    "fork\n->x;\n:a;\nfork again\n:b;\nend fork"                              => "not laid out yet: an arrow label first in a fork branch in an activity diagram (line 2)",
    ":a;\ncase (b)"                                                           => "burl does not draw this yet: a case with no switch in an activity diagram",
    "switch (x)\ncase (a)\n:a;"                                               => "burl does not draw this yet: a switch with no endswitch in an activity diagram",
    "switch (x)\n:z;\ncase (a)\n:a;\ncase (b)\n:b;\nendswitch"                => "burl does not draw this yet: an instruction before a switch's first case in an activity diagram",
    "switch (x)\ncase (a)\n:a;\nendswitch"                                    => "not laid out yet: a switch of one case in an activity diagram (line 2)",
    "switch (x)\nendswitch"                                                   => "burl does not draw this yet: a switch with no case in an activity diagram",
    # S22: `detach` or `kill` ends an action's flow, and only an action's.
    ":a;\nfork\n:b;\nfork again\n:c;\nend fork\ndetach"                        => "burl does not draw this yet: a detach after a fork in an activity diagram",
    "if (k) then\n:a;\nendif\nkill"                                            => "burl does not draw this yet: a kill after an if in an activity diagram",
    "while (c)\n:a;\nendwhile\ndetach"                                         => "burl does not draw this yet: a detach after a while in an activity diagram",
    "repeat\n:a;\nrepeat while (c)\nkill"                                      => "burl does not draw this yet: a kill after a repeat in an activity diagram",
    "switch (y)\ncase (a)\n:a;\ncase (b)\n:b;\nendswitch\ndetach"              => "burl does not draw this yet: a detach after a switch in an activity diagram",
    "partition Q {\n:a;\n}\ndetach"                                            => "burl does not draw this yet: a detach after a partition in an activity diagram",
    "start\ndetach"                                                            => "burl does not draw this yet: a detach after a start in an activity diagram",
    ":a;\nstop\nkill"                                                          => "burl does not draw this yet: a kill after a stop in an activity diagram",
    ":a;\nend\ndetach"                                                         => "burl does not draw this yet: a detach after an end in an activity diagram",
    ":s;\nif (c) then\ndetach\nendif"                                          => "burl does not draw this yet: a detach with nothing before it in an activity diagram",
    ":a;\ndetach foo"                                                          => "burl does not draw this yet: detach in an activity diagram",
    "if (c) then (yes)\n:a;\n:b;\nstop\nelse (no)\n:c;\n:d;\nstop\nendif\n:e;" => "not laid out yet: an action after a stop or an end in an activity diagram (line 11)",
    "if (c) then (y)\n:a;\ndetach\nelse (n)\nstop\nendif\n:d;"                 => "not laid out yet: an action after a stop or an end in an activity diagram (line 8)",
  }.each do |body, why|
    it "refuses #{body.lines.first(2).join(" / ")} by name" do
      ActivitySpec.refusal("@startuml\n#{body}\n@enduml\n").should eq(why)
    end
  end
end

# The rows of CONFORMANCE.md's activity section (15 S1-S9).
describe "a new-syntax activity diagram, as 1.2026.10 draws it" do
  same = ->(name : String) {
    jar = File.read(ActivitySpec::DIR / "#{name}.svg")
    {name, SvgGeometry.difference(jar, ActivitySpec.svg(ActivitySpec.source(name)))}
  }

  it "draws a straight line of actions 20 apart, as the compression leaves them (beta-01, beta-02)" do
    %w(beta-01 beta-02 beta-05).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "sizes the page from LimitFinder's extent, polygons widened by 10 (probe-g01, probe-g03, probe-g09)" do
    %w(probe-g01 probe-g03 probe-g09).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "draws if in its down, linked and elseif forms as the oracle does (beta-63, beta-07, beta-10)" do
    %w(beta-63 beta-07 beta-10).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "draws while and repeat with their way back round the right, and an arrow label (beta-20, beta-16, beta-17)" do
    %w(beta-20 beta-16 beta-17 beta-22).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "draws switch with its cases side by side and their labels (beta-12, switch_stereo, probe-s6, probe-s7)" do
    %w(beta-12 jar-switch_stereo probe-s6 probe-s7).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "ignores a colour prefix and draws the jar's warning in the banner (activity_color, repeat_color, if_color, probe-c1, probe-c2)" do
    %w(jar-warnings__activity_color jar-warnings__repeat_color jar-activity-deprecated-color__if_color probe-c1 probe-c2).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "draws fork with its bars, end merge with its diamond, and an end fork label (beta-24, beta-25, beta-28, beta-30)" do
    %w(web-beta-24 web-beta-25 web-beta-28 web-beta-30).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "draws an action's stereogroup: a fill, a property list and the seven box styles (beta-13, beta-60, inline-semicolon-property-list)" do
    %w(web-beta-13 web-beta-60 jar-stereogroup__inline-semicolon-property-list).each { |n| same.call(n).should eq({n, nil}) }
  end

  # A longer action runs to its `;` whatever its lines end in
  # (`CommandActivityLong3`): only a one-line action ends in an SDL mark.
  it "reads an action over several lines whose inner line ends in ] to its ; (15 S16)" do
    ActivitySpec.refusal("@startuml\n:first\nsecond ]\nthird;\n@enduml\n").should be_nil
    ActivitySpec.refusal("@startuml\n:first >\n@enduml\n").should eq("burl does not draw this yet: an action ending in an SDL mark in an activity diagram")
  end

  it "draws conditionStyle on a repeat and ConditionEndStyle on an if as the jar does (beta-64, beta-66, beta-67, beta-71, beta-72)" do
    %w(web-beta-64 web-beta-66 web-beta-67 web-beta-71 web-beta-72).each { |n| same.call(n).should eq({n, nil}) }
  end

  # The jar maps the unknown value `foo1` to InsideDiamond by name
  # (`ConditionStyle.fromString`): the two sources differ only in it.
  it "draws conditionStyle foo1 as InsideDiamond, as the jar does (beta-67, beta-68)" do
    same.call("web-beta-68").should eq({"web-beta-68", nil})
    ActivitySpec.svg(ActivitySpec.source("web-beta-68")).should eq(ActivitySpec.svg(ActivitySpec.source("web-beta-67")))
  end

  it "draws partition in its frame, coloured, and without its {, with the jar's warning (beta-50, beta-51, partition_no_bracket)" do
    %w(web-beta-50 web-beta-51 jar-warnings__partition_no_bracket).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "draws a note beside an action and beside a repeat's backward action, linked, as the jar does (beta-37, beta-73)" do
    %w(web-beta-37 web-beta-73).each { |n| same.call(n).should eq({n, nil}) }
  end

  it "draws block creole in a note and a note beside a partition's body, as the jar does (beta-36, beta-38, probe-n1 to -n4)" do
    %w(web-beta-36 web-beta-38 probe-n1 probe-n2 probe-n3 probe-n4).each { |n| same.call(n).should eq({n, nil}) }
  end

  # `detach` and `kill` are one command (`CommandKill3`): the two sources
  # differ only in the word, and the jar draws them alike.
  it "ends a flow at detach or kill, the two drawn alike: after an action, in a fork branch, in an if branch, and before more actions (beta-57, beta-58, probe-k01, -k03, -k06, -k09, -k11, -k12)" do
    %w(web-beta-57 web-beta-58 probe-k01 probe-k03 probe-k06 probe-k09 probe-k11 probe-k12).each { |n| same.call(n).should eq({n, nil}) }
    ActivitySpec.svg(ActivitySpec.source("web-beta-58")).should eq(ActivitySpec.svg(ActivitySpec.source("web-beta-57")))
  end

  it "refuses a detach or kill after anything but an action by name, and an action after an if whose branches all stop" do
    ActivitySpec.refusal("@startuml\nif (c) then\n:a;\nendif\ndetach\n@enduml\n").should eq("burl does not draw this yet: a detach after an if in an activity diagram")
    ActivitySpec.refusal("@startuml\nstart\nkill\n@enduml\n").should eq("burl does not draw this yet: a kill after a start in an activity diagram")
    ActivitySpec.refusal("@startuml\nif (c) then\n:a;\n:b;\nstop\nelse\n:c;\n:d;\nstop\nendif\n:e;\n@enduml\n").should eq("not laid out yet: an action after a stop or an end in an activity diagram (line 11)")
  end

  it "refuses what N1 to N6 do not draw by name (split, note, swimlane, pragma)" do
    ActivitySpec.refusal("@startuml\n:a;\nsplit\n:b;\nend split\n@enduml\n").should eq("burl does not draw this yet: split in an activity diagram")
    ActivitySpec.refusal("@startuml\n|L|\n:a;\n@enduml\n").should eq("burl does not draw this yet: a swimlane in an activity diagram")
    ActivitySpec.refusal("@startuml\n!pragma useVerticalIf on\n:a;\n@enduml\n").should eq("burl does not draw this yet: !pragma useVerticalIf in an activity diagram")
  end
end

# Each form's warning, in the jar's words (15 S14): a change to any of
# them is a change to every page that draws it.
describe "the colour prefix's warnings (15 S14)" do
  {
    "#red:X;"                                                  => ["This syntax is deprecated and the color is ignored: write ':X; <<#red>>' instead of '#red:X;'"],
    "#red:repeat\n:A;\nrepeat while (c)"                       => ["This syntax is deprecated and the color is ignored: write 'repeat <<#red>>' instead of '#red:repeat'"],
    "#red:repeat :R;\n:A;\nrepeat while (c)"                   => ["This syntax is deprecated and the color is ignored: write 'repeat :R; <<#red>>' instead of '#red:repeat :R;'"],
    "#F2F2F2:first\nsecond;"                                   => ["This syntax is deprecated, you must add <<#F2F2F2>> at the end of the line, after the ';'"],
    "#red:if (c) then\n:A;\nendif"                             => ["This syntax is deprecated, you must add <<#red>> at the end of the line"],
    "#red:while (c)\n:A;\nendwhile"                            => ["This syntax is deprecated, you must add <<#red>> at the end of the line"],
    "#red:switch (x)\ncase (a)\n:A;\ncase (b)\n:B;\nendswitch" => ["This syntax is deprecated, you must add <<#red>> at the end of the line"],
    "#red:X;\n#red:X;\n#blue:Y;"                               => ["This syntax is deprecated and the color is ignored: write ':X; <<#red>>' instead of '#red:X;'",
                                     "This syntax is deprecated and the color is ignored: write ':Y; <<#blue>>' instead of '#blue:Y;'"],
  }.each do |body, lines|
    it "warns for #{body.lines.first}" do
      g = PlantUML::CLI.parsed("@startuml\n#{body}\n@enduml\n").as(PlantUML::Activity::Graph)
      g.warnings.should eq(lines.map { |l| [l] })
    end
  end
end
