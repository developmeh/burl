require "./spec_helper"

# Hand cases for the text art (`PlantUML::Txt`, plan 318 slice 11), each
# `spec/txt/<name>.puml` beside the `<name>.utxt` PlantUML 1.2026.3
# (208af3a) printed for it with `-tutxt -pipe`, recorded 2026-10-05. They
# cover what no transcript in `formal-spec/` draws: a wide name, a
# combining mark, a tab (a control counts -1 in `Wcwidth`), the `\`
# escapes, a label pushing a column it does not touch, a cross at an
# arrow's tail and hidden messages. Compared byte for byte, trailing
# spaces included: the fixtures are files so that no formatter can strip
# them.
describe "PlantUML::Txt against recorded oracle output" do
  dir = Path[__DIR__, "txt"]
  cases = Dir.glob((dir / "*.puml").to_s).sort

  it "finds the recorded cases" do
    cases.size.should eq(12)
  end

  cases.each do |puml|
    name = File.basename(puml, ".puml")
    it "draws #{name} as 1.2026.3 did" do
      want = File.read(puml.sub(/\.puml\z/, ".utxt"))
      pages = PlantUML::Txt.render(PlantUML.parse(File.read(puml)))
      pages.size.should eq(1)
      (pages.first.join('\n') + "\n").should eq(want)
    end
  end
end
