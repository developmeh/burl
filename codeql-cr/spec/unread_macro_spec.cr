require "./spec_helper"

private def unread(source : String) : Array(CodeqlCr::UnreadMacro)
  walker = CodeqlCr::UnreadMacroWalker.new
  CodeqlCr.parse(source, "unread.cr").accept(walker)
  walker.found
end

private def summary(*sources : String) : String
  total = CodeqlCr::Unread.new
  sources.each { |source| total.add(unread(source)) }
  total.summary
end

ONE_BLOCK = <<-CR
  def home
    {% if flag?(:darwin) %}
      "/Users"
    {% else %}
      "/home"
    {% end %}
  end
  CR

NESTED = <<-CR
  {% for name in %w(a b) %}
    {% if flag?(:linux) %}
      def {{name.id}}; end
    {% end %}
  {% end %}
  CR

ONLY_DEFINITION = <<-CR
  macro shout(text)
    puts {{text}}.upcase
  end
  shout "x"
  CR

NO_MACRO = <<-CR
  def plain
    1
  end
  CR

describe CodeqlCr::UnreadMacroWalker do
  it "lists a block with its first and last line" do
    found = unread(ONE_BLOCK)
    found.map(&.kind).should eq [CodeqlCr::UNREAD_BLOCK]
    {found[0].line, found[0].end_line, found[0].lines}.should eq({2, 6, 5})
  end

  it "lists a block inside a block once, as the outer one" do
    found = unread(NESTED)
    found.size.should eq 1
    {found[0].line, found[0].end_line}.should eq({1, 5})
  end

  it "lists a macro definition apart from a block, and not the call of it" do
    found = unread(ONLY_DEFINITION)
    found.map(&.kind).should eq [CodeqlCr::UNREAD_DEFINITION]
    found[0].lines.should eq 3
  end

  it "does not list a lone macro expression" do
    unread("X = {{ 1 + 1 }}\n{% y = 2 %}\n").should be_empty
  end

  it "lists nothing in a file with no macro code" do
    unread(NO_MACRO).should be_empty
  end
end

describe CodeqlCr::Unread do
  it "counts blocks, their lines and their files, and definitions apart, with no branch read" do
    summary(ONE_BLOCK, NESTED, ONLY_DEFINITION, NO_MACRO).should eq(
      "2 macro block(s) of 10 line(s) in 2 file(s) not read, " \
      "1 macro definition(s) of 3 line(s) not read, " \
      "0 macro block(s) of 0 line(s) read branch by branch")
  end

  it "says so when nothing was left unread" do
    summary(NO_MACRO).should eq(
      "0 macro block(s) of 0 line(s) in 0 file(s) not read, " \
      "0 macro definition(s) of 0 line(s) not read, " \
      "0 macro block(s) of 0 line(s) read branch by branch")
  end
end

describe "CodeqlCr.extract" do
  it "writes a warning row at each unread block's lines, none for a block read branch by branch, and names the file once" do
    work = File.tempname("codeql-cr-spec")
    begin
      Dir.mkdir_p(work)
      path = File.join(work, "blocks.cr")
      File.write(path, ONE_BLOCK + "\n" + NESTED + "\n" + ONLY_DEFINITION + "\n")
      diag = IO::Memory.new
      total = CodeqlCr::Unread.new
      CodeqlCr.extract([path], File.join(work, "archive"), File.join(work, "trap"), diag, total).should eq 0
      trap = File.read(File.join(work, "trap", path + ".trap"))
      rows = CodeqlCrSpecHelper.tuples(trap, "diagnostics")
      rows.map { |r| {r[1], r[2]} }.should eq [
        {30_i64, CodeqlCr::UNREAD_BLOCK}, {30_i64, CodeqlCr::UNREAD_DEFINITION},
      ]
      rows[0][4].as(String).should match(/\A#{Regex.escape(path)}:8:\d+: macro block of 5 line\(s\) is not read\z/)
      total.blocks.should eq 1
      {total.read_blocks, total.read_lines}.should eq({1, 5})
      diag.to_s.lines.size.should eq 1
      diag.to_s.should contain "1 macro block(s) of 5 line(s) not read, at lines 8-12"
      diag.to_s.should contain %("cliSummaryTable":false)
    ensure
      FileUtils.rm_rf(work)
    end
  end

  it "writes no diagnostic for a file with no macro code" do
    trap = CodeqlCrSpecHelper.extracted(File.join(Dir.current, "fixtures/basic/greet.cr"))
    CodeqlCrSpecHelper.tuples(trap, "diagnostics").should be_empty
  end
end
