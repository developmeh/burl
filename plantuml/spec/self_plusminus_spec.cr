require "./spec_helper"
require "../src/plantuml/render"

# Plan 318, lane-puml-act2: a self-message `X -> X ++-- : m` is what
# `X -> X ++ : m` then `deactivate X` is. 1.2026.8 draws the two forms
# byte-for-byte alike on all 25 of burl-ff's delay diagrams that carry a
# self `++--` (geometry diffed off the 1.2026.8 jar, 2026-10-11), and they
# are kept here as fixtures. The shard must agree with itself the same
# way: equal SVG where it draws, the same construct where it refuses. This
# is a two-spellings instrument. Any later rule that treats the two
# differently, such as a lifted refusal reached through only one spelling,
# turns it red without needing an oracle (it found lane-puml-act's
# d205/d340/d376/d592, 2026-10-11).
module SelfPlusMinusSpec
  DIR = Path[__DIR__, "fixtures", "self-plusminus"]

  def self.rewrite(src : String) : String
    src.gsub(/^([ \t]*)(\w+) (-+>) \2 \+\+-- ([^\n]*)$/m) { |_, m| "#{m[1]}#{m[2]} #{m[3]} #{m[2]} ++ #{m[4]}\n#{m[1]}deactivate #{m[2]}" }
  end

  # The SVG, or the construct the layout refuses.
  def self.outcome(src : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(src)))
  rescue e : PlantUML::Render::Refused
    "refused: #{e.construct}"
  end
end

describe "a self ++-- and ++ then deactivate" do
  files = Dir.children(SelfPlusMinusSpec::DIR.to_s).select(&.ends_with?(".puml")).sort!

  it "has the 25 delay diagrams, each rewritten" do
    files.size.should eq(25)
    files.each do |f|
      src = File.read((SelfPlusMinusSpec::DIR / f).to_s)
      SelfPlusMinusSpec.rewrite(src).should_not eq(src)
    end
  end

  # Presence control: at least the 16 that equal 1.2026.8 are drawn, so the
  # equality below is not refusal against refusal throughout.
  it "draws most of them" do
    drawn = files.count { |f| !SelfPlusMinusSpec.outcome(File.read((SelfPlusMinusSpec::DIR / f).to_s)).starts_with?("refused") }
    drawn.should be >= 16
  end

  files.each do |f|
    it "draws #{f} as written and as ++ then deactivate alike" do
      src = File.read((SelfPlusMinusSpec::DIR / f).to_s)
      SelfPlusMinusSpec.outcome(SelfPlusMinusSpec.rewrite(src)).should eq(SelfPlusMinusSpec.outcome(src))
    end
  end
end
