require "./spec_helper"
require "../src/plantuml/render"
require "./svg_geometry"

# A sequence skinparam qualified `<<&>>` (plan 1354's backlog, burl-support's
# break pass on M8). 1.2026.10 splits the qualifier on `&` and keeps no
# stereotype, so the key is the unqualified one (`FromSkinparamToStyle`
# at a00eddaf); the shard drew it as absent, with exit 0. Every fixture is
# the picture oracle's own SVG, recorded 2026-11-17 from the 1.2026.10 jar.
module WildcardKeySpec
  def self.source(body : String) : String
    "@startuml\n#{body}\n@enduml\n"
  end

  def self.fixture(name : String) : String
    File.read(Path[__DIR__, "fixtures", "render", "oracle", "#{name}.svg"])
  end
end

describe "a sequence skinparam qualified <<&>>" do
  {
    "wildkey-amp2"     => "skinparam participantBackgroundColor<<&>> #00f\nparticipant A <<a>>\nparticipant B\nparticipant C <<c>><<d>>\nA -> B : m\nB -> C : n",
    "wildkey-before"   => "skinparam participantBackgroundColor<<&>> #00f\nparticipant A\nparticipant B\nA -> B : m",
    "wildkey-arrow"    => "skinparam arrowColor<<&>> #f00\nA -> B : m",
    "wildkey-arrow-st" => "skinparam sequenceArrowColor<<&>> #f00\nA -> B <<x>> : m",
    "wildkey-spaces"   => "skinparam participantBackgroundColor<< & >> #00f\nparticipant A <<a>>\nparticipant B\nA -> B : m",
    "wildkey-double"   => "skinparam participantBackgroundColor<<&&>> #00f\nparticipant A <<a>>\nparticipant B\nA -> B : m",
    "wildkey-rank"     => "skinparam participantBackgroundColor<<a>> #f00\nskinparam participantBackgroundColor<<&>> #00f\nparticipant A <<a>>\nparticipant B\nA -> B : m",
    "wildkey-order"    => "skinparam participantBackgroundColor<<&>> #00f\nskinparam participantBackgroundColor #0f0\nparticipant A <<a>>\nparticipant B\nA -> B : m",
  }.each do |name, body|
    it "draws #{body.inspect} as 1.2026.10 does (#{name})" do
      d = PlantUML.parse(WildcardKeySpec.source(body))
      d.unsupported.map(&.construct).should be_empty
      pages = PlantUML::Render::Svg.render_pages(d)
      pages.size.should eq(1)
      o = WildcardKeySpec.fixture(name)
      (SvgGeometry.difference(o, pages[0]) || SvgGeometry.size_difference(o, pages[0])).should be_nil
      SvgGeometry.paint_difference(o, pages[0], by_value: true).should be_nil
    end
  end

  # Written after a participant, it is refused as the unqualified key is
  # there (1.2026.10 fills only the participants after it, probe amp).
  it "refuses one written after a participant, as the plain key is refused" do
    body = "participant A <<a>><<b>>\nskinparam participantBackgroundColor<<&>> #00f\nparticipant B\nA -> B : m"
    d = PlantUML.parse(WildcardKeySpec.source(body))
    ex = expect_raises(PlantUML::Render::Refused) { PlantUML::Render::Svg.render_pages(d) }
    ex.construct.should start_with("skinparam participantBackgroundColor<<&>> written after the participant")
    ex.line_number.should eq(3)
  end
end
