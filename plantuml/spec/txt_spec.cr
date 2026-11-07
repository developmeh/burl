require "./spec_helper"

# Hand cases for the text art (`PlantUML::Txt`, plan 318 slice 11), each
# `spec/txt/<name>.puml` beside the `<name>.utxt` PlantUML 1.2026.3
# (208af3a) printed for it with `-tutxt -pipe`, recorded 2026-10-05 (and
# lane-puml-utxt2's census cases, 2026-10-11). They cover what no
# transcript in `formal-spec/` draws: a wide name, a combining mark, a tab
# (a control counts -1 in `Wcwidth`), the `\` escapes, a label pushing a
# column it does not touch, a cross at an arrow's tail and hidden
# messages.
# Compared byte for byte, trailing spaces included: the fixtures are
# files so that no formatter can strip them.
describe "PlantUML::Txt against recorded oracle output" do
  dir = Path[__DIR__, "txt"]
  cases = Dir.glob((dir / "*.puml").to_s).sort

  it "finds the recorded cases" do
    cases.size.should eq(168)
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

  # `spec/txt/unreproducible/`: diagrams 1.2026.3 draws by an order no
  # rule over the diagram fixes (a Java HashSet's). The text art must
  # refuse them by name rather than draw a guess.
  Dir.glob((dir / "unreproducible" / "*.puml").to_s).sort.each do |puml|
    it "refuses #{File.basename(puml, ".puml")}, which 1.2026.3 draws unreproducibly" do
      expect_raises(PlantUML::Txt::NotDrawn) do
        PlantUML::Txt.render(PlantUML.parse(File.read(puml)))
      end
    end
  end

  # `spec/txt/crashes/`: diagrams 1.2026.3's text art crashes on (an
  # exception, and exit 1 in pipe mode). There is no picture to match, so
  # the text art refuses them by name.
  crashes = Dir.glob((dir / "crashes" / "*.puml").to_s).sort

  it "finds the crash cases" do
    crashes.should_not be_empty
  end

  crashes.each do |puml|
    it "refuses #{File.basename(puml, ".puml")}, which crashes 1.2026.3's text art" do
      expect_raises(PlantUML::Txt::NotDrawn, "which crashes the reference implementation's text art") do
        PlantUML::Txt.render(PlantUML.parse(File.read(puml)))
      end
    end
  end

  # `spec/txt/refused/`: diagrams 1.2026.3 refuses that the parse accepts.
  # The text art must refuse them by name rather than draw them.
  Dir.glob((dir / "refused" / "*.puml").to_s).sort.each do |puml|
    it "refuses #{File.basename(puml, ".puml")}, as 1.2026.3 does" do
      expect_raises(PlantUML::Txt::NotDrawn) do
        PlantUML::Txt.render(PlantUML.parse(File.read(puml)))
      end
    end
  end
end
