require "./spec_helper"

private LINUX = Muta::Sites::Flags.new(["linux"], ["darwin"])

private def site_ids(source : String, flags = LINUX) : Array(String)
  Muta::Sites::Finder.sites("f.cr", source, flags).map { |s| "#{s.line}:#{s.token}" }
end

private def fixture_ids(name : String) : String
  path = File.join(SpecSupport::FIXTURES, "sites", name)
  site_ids(File.read(path)).join(" ")
end

private def site(text : String) : Muta::Sites::Site
  Muta::Sites::Site.parse(text)
end

describe Muta::Sites::Finder do
  # Each fixture's sites, checked by hand against its source. Where the
  # bash tool lists other rows, spec/fixtures/sites/awk-parity.tsv names
  # the awk defect and checks.muta-cr-sites-parity compares the two.
  it "lists the sites of each fixture" do
    fixture_ids("literals.cr").should eq "5:< 5:if 6:== 6:!= 6:&& 7:== 8:<= 8:> 8:|| 9:>= 9:&& 10:== 15:!= 16:== 16:< 16:||"
    fixture_ids("tokens.cr").should eq "7:false 12:> 13:== 13:if 14:< 14:<#2 14:<#3 14:|| 14:||#2 17:const"
    fixture_ids("gates.cr").should eq "5:if 14:<= 18:if 19:const 25:>"
    fixture_ids("compound_gate.cr").should eq "6:unless 9:&& 9:if 12:=="
    fixture_ids("inline_gate.cr").should eq "5:> 5:if"
    fixture_ids("percent_after_keyword.cr").should eq "5:if 5:guard"
    fixture_ids("char_in_interpolation.cr").should eq "10:== 10:|| 15:< 15:if 15:false 15:guard 16:true"
    fixture_ids("heredoc_interpolation.cr").should eq "7:< 9:>"
    fixture_ids("quoted_heredoc.cr").should eq "12:>"
    fixture_ids("macro_over_lines.cr").should eq "15:> 26:<"
  end

  it "writes ids in the bash tool's format, the k-th occurrence as tok#k" do
    sites = Muta::Sites::Finder.sites("src/a.cr", "def f(a, b)\n  a < b || b < a\nend\n")
    sites.map(&.to_s).should eq ["src/a.cr:2:CMP_BOUNDARY:<", "src/a.cr:2:CMP_BOUNDARY:<#2", "src/a.cr:2:BOOL_CONNECTOR:||"]
  end

  it "lists both branches of a condition the flags do not decide" do
    src = "def f(a, b)\n  {% if env(\"X\") %}\n    a < b\n  {% else %}\n    a > b\n  {% end %}\nend\n"
    site_ids(src).should eq ["2:if", "3:<", "5:>"]
  end

  it "decides an elsif chain branch by branch" do
    src = "def f(a, b)\n  {% if flag?(:darwin) %}\n    a < b\n  {% elsif flag?(:linux) %}\n    a > b\n  {% else %}\n    a == b\n  {% end %}\nend\n"
    site_ids(src).should eq ["2:if", "5:>"]
  end

  it "reads a branch holding a comment, whose piece the parser locates a line late" do
    src = "def f(a, b)\n  {% unless flag?(:bits64) %}\n    return nil # a < b\n  {% end %}\n  a > b\nend\n"
    site_ids(src).should eq ["2:unless", "3:guard", "5:>"]
  end

  it "masks every line of a dead branch, nested control included" do
    src = "{% if flag?(:darwin) %}\n  {% if flag?(:x) %}\n    A = 1 < 2\n  {% end %}\n{% end %}\nB = 3 > 2\n"
    site_ids(src).should eq ["1:if", "6:const", "6:>"]
  end

  it "reads a top-level `{% for %}` body and a `{{ }}` as code" do
    src = "{% for n in [1, 2] %}\n  def f{{n}}(a) a < {{n}} end\n{% end %}\n"
    site_ids(src).should eq ["2:<"]
  end

  # What follows the last line goes on with the expression, so a name on the
  # first line must reach it: `x` and then `+ b` on a line of its own are two
  # statements, which a call's arguments refuse.
  it "reads a `{{ }}` over several lines as one name, whatever follows it" do
    ["", ".abs", " + b", " - b", " * b", "[0]", " ? b : a"].each do |rest|
      site_ids("def f(a, b)\n  a < 1\n  f({{ A\n    .b\n  }}#{rest}, 1)\n  a > b\nend\n").should eq ["2:<", "6:>"]
    end
    site_ids("X = f(1, {{ A\n  .b }} + 2, 3 < 4)\n").should eq ["2:<"]
  end

  it "does not read a `macro` definition's body" do
    site_ids("macro m(a)\n  {{a}} < 1\nend\n").should be_empty
  end

  it "refuses a file the parser refuses, rather than listing nothing" do
    expect_raises(Muta::Sites::Unparsable, /f\.cr/) { site_ids("def f(\n") }
  end
end

describe Muta::Sites::MacroCondition do
  it "decides flag?, !, && and || in three values" do
    flags = Muta::Sites::Flags.new(["linux"], ["darwin"])
    eval = ->(text : String) { Muta::Sites::MacroCondition.eval(Crystal::Parser.parse(text), flags) }
    eval.call("flag?(:linux)").should be_true
    eval.call("flag?(:darwin)").should be_false
    eval.call("flag?(:freebsd)").should be_nil
    eval.call("!flag?(:darwin)").should be_true
    eval.call("flag?(:darwin) && flag?(:freebsd)").should be_false
    eval.call("flag?(:linux) || flag?(:freebsd)").should be_true
    eval.call("flag?(:linux) && flag?(:freebsd)").should be_nil
    eval.call("env(\"X\")").should be_nil
  end
end

describe Muta::Sites::Apply do
  src = "LIMIT = 1_000\ndef f(a, b)\n  return 0 if a < b\n  a < b || b < a\nend\n"

  it "applies each operator on its own line" do
    Muta::Sites::Apply.apply(src, site("f.cr:4:CMP_BOUNDARY:<#2")).lines[3].should eq "  a < b || b <= a"
    Muta::Sites::Apply.apply(src, site("f.cr:4:BOOL_CONNECTOR:||")).lines[3].should eq "  a < b && b < a"
    Muta::Sites::Apply.apply(src, site("f.cr:3:COND_INVERT:if")).lines[2].should eq "  return 0 unless a < b"
    Muta::Sites::Apply.apply(src, site("f.cr:1:NUM_LITERAL:const")).lines[0].should eq "LIMIT = 1001"
    Muta::Sites::Apply.apply(src, site("f.cr:3:EARLY_EXIT:guard")).lines.size.should eq 4
  end

  it "refuses a token that is not on the line as code" do
    expect_raises(Muta::Sites::NotApplied, /not found/) do
      Muta::Sites::Apply.apply("x = \"a < b\"\n", site("f.cr:1:CMP_BOUNDARY:<"))
    end
  end

  it "applies every site it lists, each on its own line" do
    path = File.join(SpecSupport::FIXTURES, "sites", "literals.cr")
    text = File.read(path)
    Muta::Sites::Finder.sites("f.cr", text, LINUX).each do |s|
      Muta::Sites::Apply.not_landed(text, Muta::Sites::Apply.apply(text, s, LINUX), s).should be_nil
    end
  end
end

describe "Muta::Sites::Apply.not_landed" do
  before = "a\nb\nc\n"

  it "reads the line off the old side of the change" do
    Muta::Sites::Apply.not_landed(before, "a\nB\nc\n", site("f.cr:2:CMP_BOUNDARY:<")).should be_nil
    Muta::Sites::Apply.not_landed(before, "a\nc\n", site("f.cr:2:EARLY_EXIT:guard")).should be_nil
  end

  it "refuses an edit on another line, the wrong shape, or none" do
    Muta::Sites::Apply.not_landed(before, "a\nB\nc\n", site("f.cr:3:CMP_BOUNDARY:<")).should eq "NO-line:2"
    Muta::Sites::Apply.not_landed(before, "a\nc\n", site("f.cr:2:CMP_BOUNDARY:<")).should eq "NO-shape:0/1"
    Muta::Sites::Apply.not_landed(before, before, site("f.cr:2:CMP_BOUNDARY:<")).should eq "NO-files:0"
  end

  it "takes the deletion of any line of an identical run as the same edit" do
    Muta::Sites::Apply.not_landed("x\nr\nr\ny\n", "x\nr\ny\n", site("f.cr:2:EARLY_EXIT:guard")).should be_nil
    Muta::Sites::Apply.not_landed("x\nr\nr\ny\n", "x\nr\ny\n", site("f.cr:1:EARLY_EXIT:guard")).should eq "NO-line:3"
  end
end

describe "muta-cr sites" do
  it "stamps the tree and refuses a file the parser refuses" do
    SpecSupport.with_fixture("sites") do |dir|
      File.write(File.join(dir, "muta-cr.yml"), "version: 1\nroots:\n  - name: f\n    dir: .\n    src: .\nmacro_flags:\n  set: [linux]\n  unset: [darwin]\n")
      printed = IO::Memory.new
      err = IO::Memory.new
      Dir.cd(dir) do
        Muta::CLI.run(["sites", "--rev", "abc", "--check-landed", "gates.cr"], printed, err).should eq 0
        printed.to_s.lines.should eq ["#rev abc", "gates.cr:5:COND_INVERT:if", "gates.cr:14:CMP_BOUNDARY:<=",
                                      "gates.cr:18:COND_INVERT:if", "gates.cr:19:NUM_LITERAL:const", "gates.cr:25:CMP_BOUNDARY:>"]
        File.write("broken.cr", "def f(\n")
        Muta::CLI.run(["sites", "--rev", "abc", "broken.cr"], IO::Memory.new, err).should eq 5
        Muta::CLI.run(["apply", "gates.cr:25:CMP_BOUNDARY:<"], IO::Memory.new, err).should eq 6
      end
    end
  end
end
