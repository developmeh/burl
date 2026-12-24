require "./spec_helper"

private def read(source : String) : {Crystal::ASTNode, CodeqlCr::Branches::Result}
  CodeqlCr::Branches.read(CodeqlCr.parse(source, "branches.cr"), "branches.cr")
end

# How many nodes of each class a tree holds.
private class BranchSpecTally < Crystal::Visitor
  getter counts = Hash(String, Int32).new(0)

  def visit(node : Crystal::ASTNode) : Bool
    @counts[node.class.name] += 1
    true
  end
end

private def node_counts(root : Crystal::ASTNode) : Hash(String, Int32)
  tally = BranchSpecTally.new
  root.accept(tally)
  tally.counts
end

LISTS_AFTER_A_BLOCK = <<-CR
  {% if flag?(:unix) %}
    width = 1
  {% else %}
    width = 2
  {% end %}
  total = (width; (width))
  table = {"a" => [total, {b: total}]}
  CR

# Each branch read, as {branch, condition, the code's class or nil, its first line or nil}.
private def branches(source : String) : Array({Int32, String, String?, Int32?})
  read(source)[1].read.map do |branch|
    code = branch.root
    {branch.index, branch.condition, code.try(&.class.name.lchop("Crystal::")), code.try(&.location.try(&.line_number))}
  end
end

private def extracted(source : String) : String
  work = File.tempname("codeql-cr-spec")
  begin
    Dir.mkdir_p(work)
    path = File.join(work, "branches.cr")
    File.write(path, source)
    CodeqlCr.extract([path], File.join(work, "archive"), File.join(work, "trap"), nil).should eq 0
    File.read(File.join(work, "trap", path + ".trap"))
  ensure
    FileUtils.rm_rf(work)
  end
end

TWO_BRANCHES = <<-CR
  def home
    {% if flag?(:darwin) %}
      "/Users"
    {% else %}
      "/home"
    {% end %}
  end
  CR

UNLESS_BLOCK = <<-CR
  {% unless flag?(:win32) %}
    require "socket"
  {% end %}
  CR

BEGIN_BLOCK = <<-CR
  {% begin %}
    LIMIT = 4096
  {% end %}
  CR

PASTED_VALUE = <<-CR
  {% if flag?(:linux) %}
    LIMIT = {{ 4 * 1024 }}
  {% end %}
  CR

HALF_OF_A_METHOD = <<-CR
  {% if flag?(:unix) %}
    def tool
  {% end %}
  {% if flag?(:unix) %}
    end
  {% end %}
  CR

BLOCK_IN_A_BLOCK = <<-CR
  {% if flag?(:unix) %}
    A = 1
    {% if flag?(:darwin) %}
      B = 2
    {% end %}
    C = 3
  {% end %}
  CR

READS_A_PARAMETER = <<-CR
  def open(name)
    {% if flag?(:darwin) %}
      system("open \#{name}")
    {% end %}
  end
  CR

GIVES_A_LOCAL = <<-CR
  def tool
    found
    {% if flag?(:darwin) %}
      found = "open"
    {% else %}
      found = "xdg-open"
    {% end %}
    found
  end
  CR

INSIDE_A_FOR = <<-CR
  {% for name in %w(a b) %}
    {% if flag?(:linux) %}
      X = 1
    {% end %}
  {% end %}
  CR

describe CodeqlCr::Branches do
  it "reads both branches of a block, each at its own line, with the condition it is taken on" do
    branches(TWO_BRANCHES).should eq [
      {0, "flag?(:darwin)", "StringLiteral", 3},
      {1, "not (flag?(:darwin))", "StringLiteral", 5},
    ]
  end

  it "keeps branch 0 for the code compiled when the condition holds, so unless has its code in branch 1" do
    branches(UNLESS_BLOCK).should eq [
      {0, "flag?(:win32)", nil, nil},
      {1, "not (flag?(:win32))", "Require", 2},
    ]
  end

  it "reads a begin block as a block whose one branch is always compiled" do
    branches(BEGIN_BLOCK).should eq [
      {0, "true", "Assign", 2},
      {1, "not (true)", nil, nil},
    ]
  end

  it "leaves a branch with a pasted value as text, and its block is not read" do
    root, result = read(PASTED_VALUE)
    result.read.map(&.index).should eq [1]
    block = root.as(Crystal::MacroIf)
    result.whole?(block).should be_false
  end

  it "leaves a branch that does not parse alone as text" do
    result = read(HALF_OF_A_METHOD)[1]
    result.unread.size.should eq 2
    result.read.compact_map(&.root).should be_empty
  end

  it "reads a block inside a block by itself, and the outer branch around it" do
    found = branches(BLOCK_IN_A_BLOCK)
    found.map { |f| {f[0], f[1], f[2]} }.should contain({0, "flag?(:unix)", "Expressions"})
    found.should contain({0, "flag?(:darwin)", "Assign", 4})
    root, result = read(BLOCK_IN_A_BLOCK)
    result.whole?(root.as(Crystal::MacroIf)).should be_true
  end

  it "reads a name the method has as a local as that local" do
    code = read(READS_A_PARAMETER)[1].read.first.root.as(Crystal::Call)
    piece = code.args.first.as(Crystal::StringInterpolation).expressions.find!(&.is_a?(Crystal::Var))
    piece.as(Crystal::Var).name.should eq "name"
  end

  it "reads a name a branch gives a value as a local after the block, and as a call before it" do
    root, result = read(GIVES_A_LOCAL)
    body = root.as(Crystal::Def).body.as(Crystal::Expressions).expressions
    body.first.should be_a(Crystal::Call)
    body.last.should be_a(Crystal::Var)
    result.locals_from_calls.should eq Set{body.last.object_id}
  end

  it "does not look inside a for block" do
    root, result = read(INSIDE_A_FOR)
    result.read.should be_empty
    result.unread.should be_empty
  end
end

describe "CodeqlCr.extract" do
  it "stores a branch's code under its block, with origin 5 and a row naming its branch and condition" do
    trap = extracted(TWO_BRANCHES)
    rows = CodeqlCrSpecHelper.tuples(trap, "crystal_macro_branch_code")
    rows.map { |r| {r[1], r[2]} }.should eq [{0_i64, "flag?(:darwin)"}, {1_i64, "not (flag?(:darwin))"}]
    block = CodeqlCrSpecHelper.tuples(trap, "crystal_macro_if_def").first[0]
    rows.each do |row|
      CodeqlCrSpecHelper.tuples(trap, "crystal_ast_node_parent").find!(&.[0].==(row[0]))[1].should eq block
      CodeqlCrSpecHelper.tuples(trap, "crystal_ast_node_location").find!(&.[0].==(row[0]))[2].should eq 5_i64
    end
    CodeqlCrSpecHelper.tuples(trap, "crystal_string_literal_def").map(&.[1]).should eq ["/Users", "/home"]
  end

  it "gives a read that the parser took for a call origin 8" do
    trap = extracted(GIVES_A_LOCAL)
    origins = CodeqlCrSpecHelper.tuples(trap, "crystal_ast_node_location").map(&.[2])
    origins.count(8_i64).should eq 1
  end

  it "counts a block read branch by branch apart from one left as text" do
    total = CodeqlCr::Unread.new
    [TWO_BRANCHES, PASTED_VALUE].each do |source|
      root, result = read(source)
      walker = CodeqlCr::UnreadMacroWalker.new(result)
      root.accept(walker)
      total.add(walker.found)
    end
    total.summary.should eq(
      "1 macro block(s) of 3 line(s) in 1 file(s) not read, " \
      "0 macro definition(s) of 0 line(s) not read, " \
      "1 macro block(s) of 5 line(s) read branch by branch")
  end

  it "leaves the written code as the parser gave it, node for node, but for the calls it reads as locals" do
    parsed = node_counts(CodeqlCr.parse(LISTS_AFTER_A_BLOCK, "branches.cr"))
    parsed["Crystal::Expressions"].should eq 3
    root, result = read(LISTS_AFTER_A_BLOCK)
    result.locals_from_calls.size.should eq 2
    parsed["Crystal::Call"] -= 2
    parsed["Crystal::Var"] += 2
    node_counts(root).should eq parsed
  end
end
