require "./spec_helper"

private alias Value = TrapReader::Value

private def ast(source : String) : String
  CodeqlCrSpecHelper.ast(source)
end

private def rows(trap : String, table : String) : Array(Array(Value))
  CodeqlCrSpecHelper.tuples(trap, table)
end

# The one row of `table` in `trap`.
private def row(trap : String, table : String) : Array(Value)
  found = rows(trap, table)
  found.size.should eq 1
  found[0]
end

private def at(trap : String, id : Value) : Array(Value)
  CodeqlCrSpecHelper.located(trap, id)
end

private def numbers(*values : Int32) : Array(Value)
  values.map { |v| v.to_i64.as(Value) }.to_a
end

describe CodeqlCr::AstWalker do
  it "writes one _def row and one location row for every node" do
    trap = ast(File.read("fixtures/ast/every_node.cr"))
    defs = [] of Value
    CodeqlCrSpecHelper.def_tables.each_key { |table| defs.concat(rows(trap, table).map(&.[0])) }
    located = rows(trap, "crystal_ast_node_location").map(&.[0])
    defs.size.should be > 500
    defs.uniq.size.should eq defs.size
    # Compared as what is missing on each side, so a failure names a few
    # labels and not two lists of 800.
    (defs - located).first(5).should be_empty
    (located - defs).first(5).should be_empty
    located.size.should eq defs.size
  end

  it "gives every node but the root one parent row, with indexes that count from 0" do
    trap = ast("a = 1\nb(a, 2) { 3 }\n")
    defs = [] of Value
    CodeqlCrSpecHelper.def_tables.each_key { |table| defs.concat(rows(trap, table).map(&.[0])) }
    parents = rows(trap, "crystal_ast_node_parent")
    root = row(trap, "crystal_expressions_def")[0]
    parents.map(&.[0].to_s).sort.should eq (defs - [root]).map(&.to_s).sort
    parents.size.should eq 8
    parents.group_by(&.[1]).each_value do |children|
      children.map(&.[2]).should eq (0...children.size).map(&.to_i64.as(Value))
    end
  end

  it "writes the parser's start and end with origin 0" do
    trap = ast("foo(1, 22)\n")
    at(trap, row(trap, "crystal_call_def")[0]).should eq numbers(1, 1, 1, 10, 0)
    at(trap, rows(trap, "crystal_number_literal_def")[1][0]).should eq numbers(1, 8, 1, 9, 0)
  end

  it "writes a start with no end as the end, with origin 1" do
    trap = ast("def f(a, bb)\nend\n")
    args = rows(trap, "crystal_arg_def")
    args.map(&.[1]).should eq ["a", "bb"] of Value
    at(trap, args[0][0]).should eq numbers(1, 7, 1, 7, 1)
    at(trap, args[1][0]).should eq numbers(1, 10, 1, 10, 1)
  end

  it "gives a node with no location its nearest located ancestor's, with origin 2" do
    trap = ast(%("ab\#{x}c"\n))
    whole = row(trap, "crystal_string_interpolation_def")[0]
    at(trap, whole).should eq numbers(1, 1, 1, 9, 0)
    pieces = rows(trap, "crystal_string_literal_def")
    pieces.map(&.[1]).should eq ["ab", "c"] of Value
    pieces.each { |piece| at(trap, piece[0]).should eq numbers(1, 1, 1, 9, 2) }
    # The row is the ancestor's own, not a copy of it.
    labels = rows(trap, "crystal_ast_node_location").select { |r| [whole, pieces[0][0]].includes?(r[0]) }
    labels.map(&.[1]).uniq.size.should eq 1
  end

  it "gives a root with no location line 0 of the file, with origin 2" do
    trap = ast("")
    at(trap, row(trap, "crystal_nop_def")[0]).should eq numbers(0, 0, 0, 0, 2)
  end

  it "counts columns in characters, whatever the bytes" do
    trap = ast(File.read("fixtures/ast/other.cr"))
    calls = rows(trap, "crystal_call_def")
    place = ->(name : String) { at(trap, calls.find!(&.[1].==(name))[0]) }
    # Lines 4 to 6 read `"é"; two_bytes` and the like: the string before
    # each call is 2, 6 and 4 bytes long, and 1, 2 and 1 characters.
    place.call("two_bytes").should eq numbers(4, 6, 4, 14, 0)
    place.call("three_bytes").should eq numbers(5, 7, 5, 17, 0)
    place.call("four_bytes").should eq numbers(6, 6, 6, 15, 0)
  end

  it "writes a flag as 0 or 1 and an enum member as its name" do
    trap = ast("private def f\nend\n::g()\n")
    # The parser leaves the def's own visibility Public and wraps the def.
    row(trap, "crystal_def_def")[1..].should eq [
      "f", row(trap, "crystal_nop_def")[0], 0_i64, 0_i64, "Public", 0_i64, 0_i64, 0_i64, 0_i64, 0_i64,
    ] of Value
    row(trap, "crystal_call_def")[1..].should eq ["g", 1_i64, "Public", 0_i64, 0_i64, 1_i64] of Value
    row(trap, "crystal_visibility_modifier_def")[1].should eq "Private"
  end

  it "writes an optional field only when it is there" do
    trap = ast("a.b\nc\n")
    calls = rows(trap, "crystal_call_def")
    calls.map(&.[1]).should eq ["a", "b", "c"] of Value
    objs = rows(trap, "crystal_call_obj")
    objs.size.should eq 1
    objs[0].should eq [calls[1][0], calls[0][0]] of Value
  end

  it "writes a list with one row per element, indexed from 0" do
    trap = ast("f(1, 2, 3)\n")
    call = row(trap, "crystal_call_def")[0]
    literals = rows(trap, "crystal_number_literal_def")
    rows(trap, "crystal_call_args").should eq [
      [call, 0_i64, literals[0][0]] of Value,
      [call, 1_i64, literals[1][0]] of Value,
      [call, 2_i64, literals[2][0]] of Value,
    ]
    trap = ast("A::B::C\n")
    path = row(trap, "crystal_path_def")
    rows(trap, "crystal_path_names").should eq [
      [path[0], 0_i64, "A"] of Value, [path[0], 1_i64, "B"] of Value, [path[0], 2_i64, "C"] of Value,
    ]
  end

  it "writes a record's members as lists that share an index" do
    trap = ast(%(h = {1 => "one", 2 => "two"}\n))
    hash = row(trap, "crystal_hash_literal_def")[0]
    keys = rows(trap, "crystal_hash_literal_entries_key")
    values = rows(trap, "crystal_hash_literal_entries_value")
    keys.map(&.[0..1]).should eq [[hash, 0_i64], [hash, 1_i64]] of Array(Value)
    values.map(&.[0..1]).should eq [[hash, 0_i64], [hash, 1_i64]] of Array(Value)
    rows(trap, "crystal_number_literal_def").map(&.[0]).should eq keys.map(&.[2])
    rows(trap, "crystal_string_literal_def").map(&.[0]).should eq values.map(&.[2])
  end

  it "writes a keyed field under the compiler's key, not a running index" do
    trap = ast("f { |a, (b, c)| }\n")
    block = row(trap, "crystal_block_def")[0]
    unpacks = rows(trap, "crystal_block_unpacks")
    unpacks.size.should eq 1
    unpacks[0][0..1].should eq [block, 1_i64] of Value
  end

  it "writes a position as a location of one character" do
    trap = ast("  foo.bar(1)\n")
    bar = rows(trap, "crystal_call_def").find!(&.[1].==("bar"))[0]
    place = rows(trap, "crystal_call_name_location").find!(&.[0].==(bar))[1]
    rows(trap, "locations_default").find!(&.[0].==(place))[2..5].should eq numbers(1, 7, 1, 7)
  end

  it "keeps the doc comment above a definition" do
    trap = ast("# Adds one.\ndef inc(x)\nend\n")
    row(trap, "crystal_def_doc")[1].should eq "Adds one."
  end

  it "writes valid UTF-8 for a string literal whose bytes are not" do
    trap = ast(%q(x = "a\xffb") + "\n")
    trap.valid_encoding?.should be_true
    row(trap, "crystal_string_literal_def")[1].should eq "a\uFFFDb"
  end

  it "does not follow a block's pointer back to its call" do
    trap = ast("f { 1 }\n")
    rows(trap, "crystal_call_def").size.should eq 1
    rows(trap, "crystal_block_def").size.should eq 1
  end

  it "refuses a tree deeper than MAX_DEPTH" do
    deep = "!" * (CodeqlCr::Ast::MAX_DEPTH + 10) + "x\n"
    expect_raises(CodeqlCr::Ast::TooDeep, "more than 2000 nodes deep") { ast(deep) }
    ast("!" * 500 + "x\n").lines.size.should be > 2000
  end
end

describe "CodeqlCr.extract" do
  it "writes one diagnostic and no AST row for a tree that is too deep" do
    work = File.tempname("codeql-cr-spec")
    begin
      Dir.mkdir_p(work)
      path = File.join(work, "deep.cr")
      File.write(path, "!" * (CodeqlCr::Ast::MAX_DEPTH + 10) + "x\n")
      diag = IO::Memory.new
      failed = CodeqlCr.extract([path], File.join(work, "archive"), File.join(work, "trap"), diag)
      failed.should eq 1
      diag.to_s.should contain "ast-too-deep"
      trap = File.read(File.join(work, "trap", path + ".trap"))
      rows(trap, "diagnostics").size.should eq 1
      rows(trap, "diagnostics")[0][2].should eq "ast-too-deep"
      trap.should_not contain "crystal_"
      rows(trap, "calls").should be_empty
    ensure
      FileUtils.rm_rf(work)
    end
  end

  it "writes the slice-2 rows first and the AST after them" do
    trap = CodeqlCrSpecHelper.extracted("fixtures/basic/main.cr")
    lines = trap.lines
    first_ast = lines.index!(&.starts_with?("crystal_"))
    last_call = lines.rindex! { |l| l.starts_with?("calls(") || l.starts_with?("call_args(") }
    last_call.should be < first_ast
  end
end
