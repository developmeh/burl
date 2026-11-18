require "./spec_helper"
require "file_utils"
require "../src/plantuml/cli"

# Plan 318 slice 7: the `plantuml` command line, against what PlantUML
# 1.2026.3 (208af3a) did on 2026-10-05 (09 T143): its exit codes, its
# file naming, its stderr, and Paul's rulings for refusals ("An error SVG
# + exit 200", "Refusal text + exit 200"), and a format it does not
# draw refused by name, exit 1 (Paul: "Refuse by name, exit 1", for PNG
# and PDF before they were drawn).
module CLISpec
  NP    = "@startuml\n!pragma teoz true\nA -> B : one\nnewpage\nA -> B : two\n@enduml\n"
  TWO   = "@startuml\nA -> B : one\n@enduml\n@startuml\nA -> B : two\n@enduml\n"
  BAD   = "@startuml\nA -> B : one\nfoo bar baz\n@enduml\n"
  BAD2  = "@startuml\nA -> B : one\n@enduml\n\n@startuml\nA -> B : two\nfoo bar baz\n@enduml\n"
  NOEND = "@startuml\nA -> B : one\n"

  record Run, rc : Int32, stdout : String, stderr : String

  def self.run(args : Array(String), stdin = "") : Run
    o, e = IO::Memory.new, IO::Memory.new
    rc = PlantUML::CLI.run(args, IO::Memory.new(stdin), o, e)
    Run.new(rc, o.to_s, e.to_s)
  end

  # A scratch directory holding `files`, removed after the block.
  def self.in_dir(files : Hash(String, String), &)
    dir = File.tempname("cli-spec")
    Dir.mkdir_p(dir)
    files.each { |name, text| File.write(File.join(dir, name), text) }
    yield dir
  ensure
    FileUtils.rm_rf(dir) if dir
  end

  def self.pages(source : String) : Array(String)
    PlantUML::Render::Svg.render_pages(PlantUML.parse(source))
  end
end

describe "the plantuml command line (slice 7)" do
  describe "-pipe" do
    it "writes page 1 only of a two-page diagram, exit 0" do
      r = CLISpec.run(["-tsvg", "-pipe"], CLISpec::NP)
      {r.rc, r.stdout, r.stderr}.should eq({0, CLISpec.pages(CLISpec::NP)[0], ""})
    end

    it "writes each block back to back, exit 0" do
      r = CLISpec.run(["-tsvg", "-pipe"], CLISpec::TWO)
      r.rc.should eq(0)
      r.stdout.scan("<svg").size.should eq(2)
      r.stdout.should contain(">one<")
      r.stdout.should contain(">two<")
    end

    it "exits 50 on empty or blank stdin, writing nothing" do
      ["", "  \n\n", "\n"].each do |stdin|
        r = CLISpec.run(["-tsvg", "-pipe"], stdin)
        {stdin, r.rc, r.stdout}.should eq({stdin, 50, ""})
      end
    end

    it "draws a bare body, and closes a @startuml left open at the end" do
      ["A -> B : one\n", CLISpec::NOEND].each do |src|
        r = CLISpec.run(["-tsvg", "-pipe"], src)
        {src, r.rc, r.stdout.scan("<svg").size}.should eq({src, 0, 1})
      end
    end

    it "draws an error SVG naming the construct and line, and the oracle's stderr, exit 200" do
      r = CLISpec.run(["-tsvg", "-pipe"], CLISpec::BAD)
      r.rc.should eq(200)
      r.stdout.should contain(%(data-diagram-type="REFUSED"))
      r.stdout.should contain("line 3: foo")
      r.stderr.lines.should eq(["ERROR", "2", "not sequence-diagram syntax: foo (not a line of the sequence grammar)"])
    end

    # 266 of burl-ff's refusals raised `Unmeasurable` drawing this picture
    # (2026-10-11): their text quotes a codepoint the width table lacks.
    it "draws a refusal quoting what the width table lacks as <U+XXXX>, in SVG and PDF, exit 200" do
      # The premise: the table lacks each, so each line raised before.
      ['日', '\u{3000}', '😀', '\u{85}', '\u{1}'].each do |c|
        {c, PlantUML::Render::TableMeasure.default.covers?(c)}.should eq({c, false})
      end
      ["日本 x", "loop\u{3000}3", "😀 x", "a\u{85}b c", "foo\u{1}\u{0}bar baz"].each do |line|
        source = "@startuml\nA -> B\n#{line}\n@enduml\n"
        svg = CLISpec.run(["-tsvg", "-pipe"], source)
        {line, svg.rc}.should eq({line, 200})
        svg.stdout.should contain(%(data-diagram-type="REFUSED"))
        svg.stdout.should contain("&lt;U+")
        svg.stdout.each_char.none? { |c| c.ord < 0x20 && c != '\n' }.should be_true
        CLISpec.run(["-tpdf", "-pipe"], source).rc.should eq(200)
      end
      CLISpec.run(["-tsvg", "-pipe"], "@startuml\nA -> B\n日本 x\n@enduml\n").stdout.should contain(">line 3: &lt;U+65E5&gt;&lt;U+672C&gt;</text>")
    end

    it "draws a refusal's U+FEFF as before: the table has it, and only an uncovered codepoint or a C0 control is escaped" do
      r = CLISpec.run(["-tsvg", "-pipe"], "@startuml\nA -> B\n\u{FEFF}\u{FEFF}foo bar\n@enduml\n")
      r.stdout.should contain("&#65279;foo")
      r.stdout.should_not contain("U+FEFF")
    end

    it "counts the stderr line from the refused block's own @startuml, and still draws the others" do
      r = CLISpec.run(["-tsvg", "-pipe"], CLISpec::BAD2)
      r.rc.should eq(200)
      r.stdout.scan("<svg").size.should eq(2)
      r.stderr.lines[0, 2].should eq(["ERROR", "2"])
    end

    it "prints text art as 1.2026.3 does, blocks back to back (cli/two.utxt)" do
      r = CLISpec.run(["-tutxt", "-pipe"], CLISpec::TWO)
      {r.rc, r.stdout}.should eq({0, File.read(Path[__DIR__, "fixtures", "cli", "two.utxt"])})
    end

    # 1.2026.3's text art crashes on this source's divider (exit 1, no
    # picture), so the shard refuses it (plan 318, BUG TXTNEGCELL).
    it "refuses text art of a divider too wide for its canvas by name and line, exit 200" do
      r = CLISpec.run(["-tutxt", "-pipe"], File.read(Path[__DIR__, "fixtures", "raster", "bold-long-divider.puml"]))
      r.rc.should eq(200)
      r.stdout.lines[0, 2].should eq(["burl's plantuml refused this diagram", "line 4: a divider label too wide to box inside the canvas, which crashes the reference implementation's text art"])
    end

    it "prints a text-art refusal as plain text, exit 200" do
      r = CLISpec.run(["-tutxt", "-pipe"], CLISpec::BAD)
      r.rc.should eq(200)
      r.stdout.should eq("burl's plantuml refused this diagram\nline 3: foo\nnot sequence-diagram syntax: foo (not a line of the sequence grammar)\n")
    end
  end

  describe "files" do
    it "writes np.svg and np_001.svg beside the file, one per page" do
      CLISpec.in_dir({"np.puml" => CLISpec::NP}) do |dir|
        r = CLISpec.run(["-tsvg", File.join(dir, "np.puml")])
        r.rc.should eq(0)
        Dir.children(dir).sort.should eq(["np.puml", "np.svg", "np_001.svg"])
        [File.read(File.join(dir, "np.svg")), File.read(File.join(dir, "np_001.svg"))].should eq(CLISpec.pages(CLISpec::NP))
      end
    end

    it "names a second block's file as the oracle names a second page" do
      CLISpec.in_dir({"two.puml" => CLISpec::TWO}) do |dir|
        CLISpec.run(["-tsvg", File.join(dir, "two.puml")]).rc.should eq(0)
        Dir.children(dir).sort.should eq(["two.puml", "two.svg", "two_001.svg"])
      end
    end

    it "writes into -o DIR, taken from the file's own directory" do
      CLISpec.in_dir({"two.puml" => CLISpec::TWO}) do |dir|
        CLISpec.run(["-tsvg", "-o", "out", File.join(dir, "two.puml")]).rc.should eq(0)
        Dir.children(File.join(dir, "out")).sort.should eq(["two.svg", "two_001.svg"])
      end
    end

    # A newpage title the shard refuses refuses the whole diagram from page
    # 1, as a document title's does (x2): no page before it is drawn, in
    # file mode or in pipe mode (C6, T181; burl-support F1, 2026-11-06).
    # Each checks the reason and its line, the title's or the newpage's, so
    # a source refused for anything else fails here.
    {
      "t08" => {"A -> B : x\nnewpage <b>bold</b>\nA -> B : y", 4},
      # t22 was `newpage ""mono""` until lane-pumlmono2 drew a run in a
      # title (2026-11-18, EQ against 1.2026.10); a run with a lone `"`
      # after it is still refused.
      "t22" => {"A -> B : x\nnewpage \"\"mono\"\"\"\nA -> B : y", 4},
      "x1"  => {"A -> B : x\nnewpage Second\nA -> B : y\nnewpage\nnewpage\nA -> B : z\nnewpage <b>b</b>\nA -> B : w", 9},
      "x2"  => {"title <b>b</b>\nA -> B : x\nnewpage\nA -> B : y", 3},
    }.each do |name, (body, line)|
      source = "@startuml\n!pragma teoz true\n#{body}\n@enduml\n"
      reason = "not laid out yet: creole or an escape in a title (line #{line})"
      it "refuses #{name} whole in file mode: one refusal picture, exit 200" do
        CLISpec.in_dir({"#{name}.puml" => source}) do |dir|
          path = File.join(dir, "#{name}.puml")
          r = CLISpec.run(["-tsvg", path])
          {r.rc, r.stderr.lines[0]?, r.stderr.lines[1]?}.should eq({200, "Error line #{line} in file: #{path}", reason})
          Dir.children(dir).sort.should eq(["#{name}.puml", "#{name}.svg"])
          File.read(File.join(dir, "#{name}.svg")).should contain(%(data-diagram-type="REFUSED"))
        end
      end

      it "refuses #{name} in pipe mode, exit 200" do
        r = CLISpec.run(["-tsvg", "-pipe"], source)
        {r.rc, r.stderr.lines[2]?, r.stdout.includes?(%(data-diagram-type="REFUSED"))}.should eq({200, reason, true})
      end
    end

    it "writes the error SVG under the file's name, and the oracle's stderr with the absolute line, exit 200" do
      CLISpec.in_dir({"bad2.puml" => CLISpec::BAD2}) do |dir|
        path = File.join(dir, "bad2.puml")
        r = CLISpec.run(["-tsvg", path])
        r.rc.should eq(200)
        Dir.children(dir).sort.should eq(["bad2.puml", "bad2.svg", "bad2_001.svg"])
        File.read(File.join(dir, "bad2_001.svg")).should contain("line 3: foo")
        r.stderr.lines[0].should eq("Error line 7 in file: #{path}")
      end
    end

    it "exits 100 for a file with no complete block, writing nothing" do
      {"noframe.puml" => "A -> B : one\n", "empty.puml" => "", "noend.puml" => CLISpec::NOEND}.each do |name, text|
        CLISpec.in_dir({name => text}) do |dir|
          path = File.join(dir, name)
          r = CLISpec.run(["-tsvg", path])
          {name, r.rc, Dir.children(dir), r.stderr.lines}.should eq({name, 100, [name], ["Warning: no image in #{path}", "No diagram found"]})
        end
      end
    end

    it "ignores text outside the blocks, as the oracle does" do
      CLISpec.in_dir({"around.puml" => "title t\n@startuml\nA -> B : one\n@enduml\ntrailing\n"}) do |dir|
        CLISpec.run(["-tsvg", File.join(dir, "around.puml")]).rc.should eq(0)
        Dir.children(dir).sort.should eq(["around.puml", "around.svg"])
      end
    end

    # Measured on 1.2026.3 / 208af3a, 2026-10-11, file mode, each one
    # drawn with exit 0 and named as here (`b` is U+FEFF, the BOM).
    it "reads @start and @end through BOMs and spaces around them, as the oracle's file mode does" do
      b = "\u{FEFF}"
      {
        "bom"      => {"#{b}@startuml\nA -> B : x\n@enduml\n", ["bom.svg"]},
        "end"      => {"@startuml\nA -> B : x\n#{b}@enduml\n", ["end.svg"]},
        "two"      => {"#{b}#{b}@startuml\nA -> B : x\n@enduml\n", ["two.svg"]},
        "spacebom" => {"  #{b}@startuml\nA -> B : x\n@enduml\n", ["spacebom.svg"]},
        "bomspace" => {"#{b}  @startuml\nA -> B : x\n@enduml\n", ["bomspace.svg"]},
        "blocks"   => {"#{b}@startuml\nA -> B : x\n@enduml\n#{b}@startuml\nA -> B : y\n@enduml\n", ["blocks.svg", "blocks_001.svg"]},
      }.each do |name, (text, files)|
        CLISpec.in_dir({"#{name}.puml" => text}) do |dir|
          r = CLISpec.run(["-tsvg", File.join(dir, "#{name}.puml")])
          {name, r.rc, Dir.children(dir).sort - ["#{name}.puml"]}.should eq({name, 0, files})
          File.read(File.join(dir, files[0])).should contain(">x<")
        end
      end
    end

    it "numbers a refusal's line through a BOM'd @startuml, as the oracle does (Error line 3)" do
      CLISpec.in_dir({"bad.puml" => "\u{FEFF}" + CLISpec::BAD}) do |dir|
        path = File.join(dir, "bad.puml")
        r = CLISpec.run(["-tsvg", path])
        {r.rc, r.stderr.lines[0]}.should eq({200, "Error line 3 in file: #{path}"})
      end
    end

    it "writes text art per block, byte for byte as 1.2026.3 did" do
      CLISpec.in_dir({"two.puml" => CLISpec::TWO}) do |dir|
        CLISpec.run(["-tutxt", File.join(dir, "two.puml")]).rc.should eq(0)
        both = File.read(File.join(dir, "two.utxt")) + File.read(File.join(dir, "two_001.utxt"))
        both.should eq(File.read(Path[__DIR__, "fixtures", "cli", "two.utxt"]))
      end
    end

    it "writes one text-art file per page, each the whole of it, as the oracle does" do
      PlantUML::CLI.text_pages(PlantUML.parse(CLISpec::NP)).should eq(2)
      CLISpec.in_dir({"np.puml" => CLISpec::NP}) do |dir|
        CLISpec.run(["-tutxt", File.join(dir, "np.puml")])
        Dir.children(dir).sort.should eq(["np.puml", "np.utxt", "np_001.utxt"])
        File.read(File.join(dir, "np.utxt")).should eq(File.read(File.join(dir, "np_001.utxt")))
      end
    end
  end

  # Measured on 1.2026.3, 2026-10-11, pipe and file mode, -tsvg and
  # -tutxt alike. Before `SourceText` every one of these crashed in a
  # regex ("UTF-8 error"), exit 1 with no output.
  describe "input that is not UTF-8" do
    surrogate = String.build do |io|
      io << "@startuml\nA -> B : x"
      io.write(Bytes[0xED, 0xA0, 0x80])
      io << "y\n@enduml\n"
    end
    utf16 = ->(le : Bool, bom : Bool) do
      io = IO::Memory.new
      io.write(le ? Bytes[0xFF, 0xFE] : Bytes[0xFE, 0xFF]) if bom
      "@startuml\nA -> B : hello\n@enduml\n".each_char do |c|
        io.write(le ? Bytes[c.ord.to_u8, 0] : Bytes[0, c.ord.to_u8])
      end
      String.new(io.to_slice)
    end
    utf16s = {"le" => utf16.call(true, false), "be" => utf16.call(false, false),
              "le-bom" => utf16.call(true, true), "be-bom" => utf16.call(false, true)}

    it "draws a malformed sequence as U+FFFD, exit 0, piped or from a file" do
      %w(svg utxt).each do |t|
        r = CLISpec.run(["-t#{t}", "-pipe"], surrogate)
        {t, r.rc, r.stderr}.should eq({t, 0, ""})
        r.stdout.should contain(t == "svg" ? "x&#65533;y" : "x�y")
        CLISpec.in_dir({"s.puml" => surrogate}) do |dir|
          {t, CLISpec.run(["-t#{t}", File.join(dir, "s.puml")]).rc}.should eq({t, 0})
          File.read(File.join(dir, "s.#{t}")).should contain(t == "svg" ? "x&#65533;y" : "x�y")
        end
      end
    end

    # The seam with file mode's BOM reading: a malformed byte sends the
    # whole source down `SourceText.decode`'s slow path, which must keep
    # the leading EF BB BF as U+FEFF for `CLI.bare` to find @startuml
    # behind it. Measured on 1.2026.3, 2026-10-14: exit 0, `bombad.svg`,
    # labelled x&#65533;y.
    it "reads a BOM'd file with a malformed byte in it, as the oracle does" do
      text = String.build do |io|
        io.write(Bytes[0xEF, 0xBB, 0xBF])
        io << "@startuml\nA -> B : x"
        io.write(Bytes[0xED, 0xA0, 0x80])
        io << "y\n@enduml\n"
      end
      CLISpec.in_dir({"bombad.puml" => text}) do |dir|
        r = CLISpec.run(["-tsvg", File.join(dir, "bombad.puml")])
        {r.rc, Dir.children(dir).sort}.should eq({0, ["bombad.puml", "bombad.svg"]})
        File.read(File.join(dir, "bombad.svg")).should contain(">x&#65533;y<")
      end
    end

    it "refuses UTF-16 piped with an error picture, exit 200, with or without a BOM" do
      utf16s.each do |name, text|
        r = CLISpec.run(["-tsvg", "-pipe"], text)
        {name, r.rc, r.stdout.includes?("<svg")}.should eq({name, 200, true})
        r = CLISpec.run(["-tutxt", "-pipe"], text)
        {name, r.rc, r.stdout.empty?}.should eq({name, 200, false})
      end
    end

    it "finds no diagram in a UTF-16 file, exit 100, writing nothing" do
      utf16s.each do |name, text|
        CLISpec.in_dir({"u.puml" => text}) do |dir|
          r = CLISpec.run(["-tsvg", File.join(dir, "u.puml")])
          {name, r.rc, Dir.children(dir), r.stderr.lines.last?}.should eq({name, 100, ["u.puml"], "No diagram found"})
        end
      end
    end
  end

  describe "-syntax" do
    it "names the type and the participants per block, or the error and its line" do
      CLISpec.run(["-syntax"], CLISpec::TWO).stdout.lines.should eq(["SEQUENCE", "(2 participants)"] * 2)
      r = CLISpec.run(["-syntax"], CLISpec::BAD)
      {r.rc, r.stdout.lines[0, 2]}.should eq({200, ["ERROR", "2"]})
    end

    it "reads stdin only, a file argument included, and exits 50 when it is empty" do
      CLISpec.in_dir({"two.puml" => CLISpec::TWO}) do |dir|
        CLISpec.run(["-syntax", File.join(dir, "two.puml")]).rc.should eq(50)
      end
    end
  end

  it "prints its version, exit 0" do
    r = CLISpec.run(["-version"])
    {r.rc, r.stdout.includes?(PlantUML::VERSION)}.should eq({0, true})
  end

  # PDF is drawn since slice 9a (spec/pdf_spec.cr), PNG since 10a
  # (spec/png_spec.cr).
  it "draws PNG for -tpng and for no -t, and refuses a format it does not know by name, exit 1" do
    [["-tpng"], [] of String].each do |flags|
      r = CLISpec.run(flags + ["-pipe"], CLISpec::TWO)
      {flags, r.rc, r.stdout.starts_with?("\x89PNG\r\n")}.should eq({flags, 0, true})
    end
    r = CLISpec.run(["-tfoo", "-pipe"], CLISpec::TWO)
    {r.rc, r.stdout, r.stderr.includes?("FOO")}.should eq({1, "", true})
  end

  it "ignores a flag it does not know, as the oracle does" do
    CLISpec.run(["-zork", "-tsvg", "-pipe"], CLISpec::TWO).rc.should eq(0)
  end

  it "asks for a file or -pipe when given neither, exit 1" do
    r = CLISpec.run(["-tsvg"])
    {r.rc, r.stderr.starts_with?("usage:")}.should eq({1, true})
  end

  # burl-ff's light pass on the CLI (2026-10-05): a refusal the layout
  # raises names its line too, and an unframed source counts from 1.
  describe "line numbers" do
    it "names the line of a skinparam or a heading the layout refuses" do
      # `handwritten` stays refused (07, T63-T64); `backgroundColor` was
      # the example here until slice 8 drew it.
      bg = "@startuml\nA -> B : m\nB -> A\nskinparam handwritten true\n@enduml\n"
      r = CLISpec.run(["-tsvg", "-pipe"], bg)
      {r.rc, r.stderr.lines[0, 2]}.should eq({200, ["ERROR", "3"]})
      r.stdout.should contain("line 4: skinparam handwritten")
      # A title is drawn since lane-puml-chrome (08 §8.16); a creole one is
      # still refused, at its line.
      CLISpec.run(["-tsvg", "-pipe"], "@startuml\ntitle **T**\nA -> B\n@enduml\n").stderr.lines[1].should eq("1")
      CLISpec.in_dir({"bg.puml" => bg}) do |dir|
        path = File.join(dir, "bg.puml")
        CLISpec.run(["-tsvg", path]).stderr.lines[0].should eq("Error line 4 in file: #{path}")
      end
    end

    it "names the last of several lines setting one skinparam, which is the one that holds" do
      src = "@startuml\nskinparam handwritten true\nA -> B\nskinparam handwritten false\n@enduml\n"
      CLISpec.run(["-tsvg", "-pipe"], src).stderr.lines[1].should eq("3")
    end

    it "counts an unframed source's lines from 1, as the oracle does, and a framed one's from its @startuml" do
      {"no blocks here\n" => "1", "A -> B : m\nfoo bar baz\n" => "2", "@startuml\nfoo bar baz\n@enduml\n" => "1"}.each do |src, line|
        {src, CLISpec.run(["-tsvg", "-pipe"], src).stderr.lines[1]?}.should eq({src, line})
        {src, CLISpec.run(["-syntax"], src).stdout.lines[1]?}.should eq({src, line})
      end
    end
  end

  # Every refusal exits 200 and draws the refusal picture, in pipe and in
  # file mode, whichever part of the shard refuses (Paul, 2026-10-04: "An
  # error SVG + exit 200"). The parser, the layout, text art and the PDF
  # are asserted above; these are the arms that reach the CLI another way.
  # Each example also checks the reason, so a source that stopped reaching
  # its arm fails here instead of passing through another one. The tools
  # that count the drawn share read the exit status alone
  # (`drawn_share_spec.cr`, `tools/svg-judge/judge.sh`, `control.sh`).
  describe "exit 200 for every refusal" do
    {
      "a preprocessor form outside the subset" => {
        "@startuml\n!include nothere.puml\nA -> B : one\n@enduml\n",
        "not in burl's preprocessor subset: an !include of a local file where no files can be read",
      },
      "an activation error the oracle refuses" => {
        "@startuml\nparticipant A\nparticipant B\ncreate C\nA -> B : one\n@enduml\n",
        "not sequence-diagram syntax: create (the reference implementation refuses the diagram here: ",
      },
      "text the width table cannot size" => {
        "@startuml\nA -> B : क\n@enduml\n",
        "not laid out yet: text the measure cannot size: ",
      },
    }.each do |arm, (src, reason)|
      it "exits 200 for #{arm}, piped and as a file" do
        r = CLISpec.run(["-tsvg", "-pipe"], src)
        {r.rc, r.stdout.includes?(%(data-diagram-type="REFUSED")), r.stderr.lines[2]?.try(&.starts_with?(reason))}.should eq({200, true, true})
        CLISpec.in_dir({"r.puml" => src}) do |dir|
          {CLISpec.run(["-tsvg", File.join(dir, "r.puml")]).rc, File.read(File.join(dir, "r.svg")).includes?(%(data-diagram-type="REFUSED"))}.should eq({200, true})
        end
      end
    end

    # A zero-width joiner after a combining mark lays out and draws in SVG,
    # but the PNG and PDF writers cannot shape the run: their own refusal,
    # raised after the layout, is the arm (12 of burl-3a's 25,013 sources,
    # measured 2026-11-06 at ecbcbf2a). The SVG drawing is what shows the
    # source still reaches that arm.
    it "exits 200 when the PNG or the PDF cannot draw what the layout drew, piped and as a file" do
      src = "@startuml\nA -> B : á‍b\n@enduml\n"
      CLISpec.run(["-tsvg", "-pipe"], src).rc.should eq(0)
      {"png" => "PNG", "pdf" => "PDF"}.each do |format, name|
        r = CLISpec.run(["-t#{format}", "-pipe"], src)
        {format, r.rc, r.stderr.lines[2]?}.should eq({format, 200, "not drawn in #{name} yet: a default-ignorable codepoint, U+200D, in a run Java shapes"})
        CLISpec.in_dir({"r.puml" => src}) do |dir|
          {format, CLISpec.run(["-t#{format}", File.join(dir, "r.puml")]).rc, File.exists?(File.join(dir, "r.#{format}"))}.should eq({format, 200, true})
        end
      end
    end

    # The absence control: a diagram that draws exits 0 in both modes, with
    # no refusal picture, so a CLI that answered 200 for everything fails.
    it "exits 0 for a diagram it draws, piped and as a file" do
      src = "@startuml\nA -> B : one\n@enduml\n"
      r = CLISpec.run(["-tsvg", "-pipe"], src)
      {r.rc, r.stdout.includes?("<svg"), r.stdout.includes?("REFUSED"), r.stderr}.should eq({0, true, false, ""})
      CLISpec.in_dir({"d.puml" => src}) do |dir|
        {CLISpec.run(["-tsvg", File.join(dir, "d.puml")]).rc, File.read(File.join(dir, "d.svg")).includes?("REFUSED")}.should eq({0, false})
      end
    end
  end

  # The SVG draws a glyph Noto Sans lacks from the face the oracle uses
  # (formal-spec 10 S14); the PNG and the PDF do not draw one yet, and
  # say so by name, "not drawn in PNG/PDF yet", staged until plan 318's
  # GLYPHS-RASTER (burl-coordinator, 2026-11-06).
  it "draws CJK and emoji in SVG, and refuses them by name in PNG and PDF, not drawn yet" do
    src = "@startuml\nA -> B : 中文 \u{1F600}\n@enduml\n"
    r = CLISpec.run(["-tsvg", "-pipe"], src)
    # The SVG writes the text as character references, at the width the
    # oracle measures: 26 + a space + 16.504.
    {r.rc, r.stdout.includes?(%(textLength="45.8839" x="28.473" y="69.9649">&#20013;&#25991; &#128512;)), r.stdout.includes?("REFUSED")}.should eq({0, true, false})
    {"-tpng" => "PNG", "-tpdf" => "PDF"}.each do |flag, name|
      r = CLISpec.run([flag, "-pipe"], src)
      {flag, r.rc, r.stderr.includes?("not drawn in #{name} yet: a character Noto Sans lacks: U+4E2D")}.should eq({flag, 200, true})
    end
  end
end
