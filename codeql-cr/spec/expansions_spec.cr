require "./spec_helper"

private alias Value = TrapReader::Value
private alias Expansions = CodeqlCr::Expansions

# The control program of ql/test/macros and the two runs recorded for it.
private ROOT = File.expand_path(File.join("ql", "test", "macros")) + "/"
private RUNS = ["linux.expansions.jsonl", "darwin.expansions.jsonl"]

private def read(name : String) : {Expansions::Run, Array(Expansions::Record)}
  File.open(File.join(ROOT, name)) { |io| Expansions.read(io, name) }
end

# The TRAP for `inputs`, with how many expansions were left out.
private def trap_of(inputs, known : Set(String)? = nil) : {String, Int32}
  expansions, left_out = Expansions.merge(inputs, ROOT, known)
  trap = CodeqlCr::Trap.new
  Expansions.write(trap, inputs.map(&.[0]), expansions, ROOT, known)
  {trap.io.to_s, left_out}
end

private CONTROL = trap_of(RUNS.map { |name| read(name) })[0]

private def rows(trap : String, table : String) : Array(Array(Value))
  CodeqlCrSpecHelper.tuples(trap, table)
end

# The expansion rows of `trap` whose macro is `name`.
private def expansions(trap : String, name : String) : Array(Array(Value))
  rows(trap, "crystal_macro_expansions").select(&.[2].==(name))
end

private def span(trap : String, location : Value) : Array(Value)
  rows(trap, "locations_default").find!(&.[0].==(location))[2..5]
end

private def numbers(*values : Int32) : Array(Value)
  values.map { |v| v.to_i64.as(Value) }.to_a
end

# One run with one expansion, by hand. The header is the tool's.
private def by_hand(text : String, mode : String = "normal", file : String? = "src:program.cr",
                    pragmas = [] of Nil) : {Expansions::Run, Array(Expansions::Record)}
  header = %({"codeql_cr_expansions":1,"crystal":"#{Crystal::VERSION}","entry":"src:program.cr","target":"x86_64-unknown-linux-gnu","flags":["one","two"]})
  record = {id: 1, parent: nil, kind: "call", name: "made_up", node: "Call", file: file, line: 20,
            column: 3, end_line: 20, end_column: 13, macro: "lib:other/src/other.cr", macro_line: 4,
            macro_column: 1, text: text, vars: [] of String, def_nest: 0, fun_nest: 0, type_nest: 0,
            mode: mode, visibility: "Public", pragmas: pragmas, count: 1}
  Expansions.read(IO::Memory.new("#{header}\n#{record.to_json}\n"), "by hand")
end

describe CodeqlCr::Expansions do
  it "writes one expansion for the same expansion in two runs, and one each where they differ" do
    runs = rows(CONTROL, "crystal_macro_expansion_runs")
    runs.map(&.[2]).should eq ["x86_64-unknown-linux-gnu", "aarch64-apple-darwin"]
    all = rows(CONTROL, "crystal_macro_expansions")
    # 19 in each run: 18 the same in both, and the `{% if flag?(:darwin) %}`
    # that came out as two texts.
    all.size.should eq 20
    in_run = rows(CONTROL, "crystal_macro_expansion_in_run")
    in_run.size.should eq 38
    one_run = all.select { |e| in_run.count(&.[0].==(e[0])) == 1 }
    one_run.map(&.[3]).should eq ["MacroIf", "MacroIf"]
    one_run.map { |e| e[4].as(String).includes?(%("xdg-open")) }.should eq [true, false]
    one_run.map { |e| in_run.find!(&.[0].==(e[0]))[1] }.should eq runs.map(&.[0])
  end

  it "adds up how many times the compiler made an expansion, over the runs" do
    described = rows(CONTROL, "crystal_macro_expansions").find!(&.[4].==(%("described")))
    described[6].should eq 4
    expansions(CONTROL, "getter").map(&.[6]).should eq numbers(2, 2, 2)
  end

  it "takes two records for one expansion when only the compiler's own variable numbers differ" do
    first = by_hand("__temp_12 = 1\n__temp_14 = __temp_12\n")
    again = by_hand("__temp_31 = 1\n__temp_37 = __temp_31\n")
    trap, _ = trap_of([first, again])
    made = rows(trap, "crystal_macro_expansions")
    made.size.should eq 1
    made[0][4].should eq "__temp_12 = 1\n__temp_14 = __temp_12\n"
    made[0][6].should eq 2
    rows(trap, "crystal_macro_expansion_in_run").size.should eq 2
    # Other variables, or the same ones used another way, are another expansion.
    trap, _ = trap_of([first, by_hand("__temp_31 = 1\n__temp_37 = __temp_37\n")])
    rows(trap, "crystal_macro_expansions").size.should eq 2
    trap, _ = trap_of([first, by_hand("other_12 = 1\nother_14 = other_12\n")])
    rows(trap, "crystal_macro_expansions").size.should eq 2
    # A number with more digits moves what follows it on the line, so the
    # two are kept apart: a node's column is not the same in both.
    trap, _ = trap_of([by_hand("__temp_9 = 1\n"), by_hand("__temp_10 = 1\n")])
    rows(trap, "crystal_macro_expansions").size.should eq 2
  end

  it "writes the kind as a number, and the site as a place in the written file" do
    kinds = rows(CONTROL, "crystal_macro_expansions").map(&.[1]).uniq
    kinds.should eq numbers(0, 1, 2, 3)
    record = expansions(CONTROL, "record")[0]
    span(CONTROL, record[5]).should eq numbers(16, 1, 16, 34)
    file = rows(CONTROL, "locations_default").find!(&.[0].==(record[5]))[1]
    rows(CONTROL, "files").find!(&.[0].==(file))[1].should eq ROOT + "program.cr"
  end

  it "names the macro's file as the database does when it is under the root, and as recorded when not" do
    macros = rows(CONTROL, "crystal_macro_expansion_macro")
    named = expansions(CONTROL, "named")[0]
    macros.find!(&.[0].==(named[0]))[1..].should eq [ROOT + "macros.cr", 5_i64, 1_i64]
    getter = expansions(CONTROL, "getter")[0]
    macros.find!(&.[0].==(getter[0]))[1].should eq "std:object/properties.cr"
    inline = rows(CONTROL, "crystal_macro_expansions").select(&.[1].==(1_i64))
    inline.size.should eq 6
    inline.each { |e| macros.find(&.[0].==(e[0])).should be_nil }
  end

  it "marks every node it writes as expanded, once, with its expansion" do
    defs = [] of Value
    CodeqlCrSpecHelper.def_tables.each_key { |table| defs.concat(rows(CONTROL, table).map(&.[0])) }
    marked = rows(CONTROL, "crystal_expanded_node")
    defs.size.should eq 130
    marked.map(&.[0]).uniq.size.should eq marked.size
    (defs - marked.map(&.[0])).first(5).should be_empty
    (marked.map(&.[0]) - defs).first(5).should be_empty
    known = rows(CONTROL, "crystal_macro_expansions").map(&.[0])
    (marked.map(&.[1]).uniq - known).should be_empty
  end

  it "gives one root to each expansion, a node of that expansion with no parent" do
    roots = rows(CONTROL, "crystal_macro_expansion_root")
    roots.size.should eq 20
    roots.map(&.[1]).uniq.size.should eq 20
    marked = rows(CONTROL, "crystal_expanded_node")
    children = rows(CONTROL, "crystal_ast_node_parent").map(&.[0])
    roots.each do |row|
      marked.find!(&.[0].==(row[1]))[1].should eq row[0]
      children.should_not contain(row[1])
    end
    rows(CONTROL, "crystal_macro_expansion_unparsed").should be_empty
  end

  it "puts a node of generated text at the expansion's site, origin 3, with its place in the text beside it" do
    named = expansions(CONTROL, "named").find!(&.[4].as(String).includes?("def plain"))
    plain = rows(CONTROL, "crystal_def_def").find!(&.[1].==("plain"))[0]
    rows(CONTROL, "crystal_expanded_node").find!(&.[0].==(plain))[1].should eq named[0]
    CodeqlCrSpecHelper.located(CONTROL, plain).should eq numbers(20, 3, 20, 13, 3)
    rows(CONTROL, "crystal_expanded_node_position").find!(&.[0].==(plain))[1..].should eq numbers(1, 3, 3, 5)
  end

  it "puts code the compiler pasted in where it was written, origin 4, start only" do
    twice = expansions(CONTROL, "twice")[0]
    of_twice = rows(CONTROL, "crystal_expanded_node").select(&.[1].==(twice[0])).map(&.[0])
    pasted = rows(CONTROL, "crystal_assign_def").map(&.[0]).select { |id| of_twice.includes?(id) }
    # `twice` pastes its block two times: `total += 1`, written at 26:7.
    pasted.size.should eq 2
    pasted.each do |id|
      CodeqlCrSpecHelper.located(CONTROL, id).should eq numbers(26, 7, 26, 7, 4)
      rows(CONTROL, "crystal_expanded_node_position").find(&.[0].==(id)).should be_nil
    end
    # The `begin` around each paste is the macro's own text.
    wrapper = rows(CONTROL, "crystal_ast_node_parent").find!(&.[0].==(pasted[0]))[1]
    CodeqlCrSpecHelper.located(CONTROL, wrapper)[4].should eq 3
  end

  it "links an expansion inside another to its parent and to the node that was expanded" do
    record = expansions(CONTROL, "record")[0]
    parents = rows(CONTROL, "crystal_macro_expansion_parent")
    parents.size.should eq 4
    inside = parents.select(&.[1].==(record[0]))
    inside.map(&.[2..]).should eq [numbers(8, 11, 8, 11), numbers(15, 11, 15, 11)]
    nodes = rows(CONTROL, "crystal_macro_expansion_node")
    nodes.size.should eq 4
    inside.each do |row|
      node = nodes.find!(&.[0].==(row[0]))[1]
      rows(CONTROL, "crystal_call_def").find!(&.[0].==(node))[1].should eq "getter"
      rows(CONTROL, "crystal_expanded_node").find!(&.[0].==(node))[1].should eq record[0]
      rows(CONTROL, "crystal_expanded_node_position").find!(&.[0].==(node))[1].should eq row[2]
      # The inner expansion's site is the outer one's: the written call.
      rows(CONTROL, "crystal_macro_expansions").find!(&.[0].==(row[0]))[5].should eq record[5]
    end
  end

  it "parses method_missing's text as a method body" do
    missing = expansions(CONTROL, "method_missing")[0]
    root = rows(CONTROL, "crystal_macro_expansion_root").find!(&.[0].==(missing[0]))[1]
    rows(CONTROL, "crystal_string_literal_def").find!(&.[0].==(root))[1].should eq "whatever"
    # A method cannot be defined in a method's body, and can anywhere else.
    trap, _ = trap_of([by_hand("def inner\nend\n", mode: "def_body")])
    rows(trap, "crystal_macro_expansion_unparsed")[0][1].as(String).should contain "can't define def inside def"
    trap, _ = trap_of([by_hand("def inner\nend\n")])
    rows(trap, "crystal_macro_expansion_unparsed").should be_empty
  end

  it "parses text recorded in a lib as the compiler does" do
    trap, _ = trap_of([by_hand("fun made_up(x : Int32) : Int32\n", mode: "lib")])
    rows(trap, "crystal_fun_def_def").size.should eq 1
    expect_raises(Expansions::Malformed, /mode "sideways"/) do
      trap_of([by_hand("1\n", mode: "sideways")])
    end
  end

  it "keeps the text of an expansion it cannot parse, with the parser's message and no tree" do
    trap, left_out = trap_of([by_hand("def broken(\n")])
    left_out.should eq 0
    expansion = rows(trap, "crystal_macro_expansions")
    expansion.size.should eq 1
    expansion[0][4].should eq "def broken(\n"
    unparsed = rows(trap, "crystal_macro_expansion_unparsed")
    unparsed.size.should eq 1
    unparsed[0][0].should eq expansion[0][0]
    unparsed[0][1].as(String).should start_with "2:1: "
    rows(trap, "crystal_macro_expansion_root").should be_empty
    rows(trap, "crystal_expanded_node").should be_empty
    rows(trap, "crystal_macro_expansion_runs")[0][1..].should eq ["src:program.cr", "x86_64-unknown-linux-gnu", "one two", Crystal::VERSION]
    rows(trap, "crystal_macro_expansion_macro")[0][1..].should eq ["lib:other/src/other.cr", 4_i64, 1_i64]
  end

  it "leaves out an expansion that does not start in a file of the database, and what is inside it" do
    inputs = RUNS.map { |name| read(name) }
    only_macros = Set{ROOT + "macros.cr"}
    trap, left_out = trap_of(inputs, only_macros)
    left_out.should eq 38
    rows(trap, "crystal_macro_expansions").should be_empty
    rows(trap, "files").should be_empty
    _, left_out = trap_of(inputs, Set{ROOT + "program.cr"})
    left_out.should eq 0
    _, left_out = trap_of([by_hand("1\n", file: "std:object.cr")])
    left_out.should eq 1
    _, left_out = trap_of([by_hand("1\n", file: nil)])
    left_out.should eq 1
  end

  it "names a pasted place only in a file of the database" do
    # By hand: the compiler says the `1` of this text was written at 7:9 of macros.cr.
    pasted = [{0, [["set", "src:macros.cr", 7, 9]]}]
    trap, _ = trap_of([by_hand("1\n", pragmas: pasted)], Set{ROOT + "program.cr", ROOT + "macros.cr"})
    one = rows(trap, "crystal_number_literal_def")[0][0]
    CodeqlCrSpecHelper.located(trap, one).should eq numbers(7, 9, 7, 9, 4)
    rows(trap, "files").map(&.[1].to_s).sort.should eq [ROOT + "macros.cr", ROOT + "program.cr"]
    # With macros.cr not in the database, the node is at the expansion's site.
    trap, _ = trap_of([by_hand("1\n", pragmas: pasted)], Set{ROOT + "program.cr"})
    one = rows(trap, "crystal_number_literal_def")[0][0]
    CodeqlCrSpecHelper.located(trap, one).should eq numbers(20, 3, 20, 13, 3)
    rows(trap, "files").map(&.[1]).should eq [ROOT + "program.cr"]
    expect_raises(Expansions::Malformed, /a pragma that is not push, pop or set/) do
      trap_of([by_hand("1\n", pragmas: [{0, [["sideways"]]}])])
    end
  end

  it "refuses input that is not what expansions.cr prints" do
    expect_raises(Expansions::Malformed, /empty/) { Expansions.read(IO::Memory.new(""), "x") }
    expect_raises(Expansions::Malformed, /first line is not the header/) do
      Expansions.read(IO::Memory.new("{}\n"), "x")
    end
    header = File.read_lines(File.join(ROOT, RUNS[0]))[0]
    expect_raises(Expansions::Malformed, /format 2, and this extractor reads format 1/) do
      Expansions.read(IO::Memory.new(header.sub(%("codeql_cr_expansions":1), %("codeql_cr_expansions":2))), "x")
    end
    expect_raises(Expansions::Malformed, /x:2: not an expansion/) do
      Expansions.read(IO::Memory.new("#{header}\n{\"id\":1}\n"), "x")
    end
    lines = File.read_lines(File.join(ROOT, RUNS[0]))
    inside = lines.find!(&.includes?(%("parent":3)))
    orphan = Expansions.read(IO::Memory.new("#{header}\n#{inside}\n"), "x")
    expect_raises(Expansions::Malformed, /is inside 3, which is not above it/) { trap_of([orphan]) }
  end

  it "writes, with the command, one TRAP file and the counts" do
    dir = File.tempname("codeql-cr-expansions")
    begin
      list = File.join(dir, "list")
      Dir.mkdir_p(dir)
      File.write(list, "#{ROOT}program.cr\n#{ROOT}macros.cr\n")
      status = Expansions.main(RUNS.map { |name| File.join(ROOT, name) }, ROOT.rchop("/"), list, File.join(dir, "trap"))
      status.should eq 0
      Dir.children(File.join(dir, "trap")).should eq ["codeql-cr-expansions.trap"]
      File.read(File.join(dir, "trap", "codeql-cr-expansions.trap")).should eq CONTROL
      # The list is the database's files: with program.cr not in it, nothing is written.
      File.write(list, "#{ROOT}macros.cr\n")
      Expansions.main([File.join(ROOT, RUNS[0])], ROOT, list, File.join(dir, "none")).should eq 0
      rows(File.read(File.join(dir, "none", "codeql-cr-expansions.trap")), "crystal_macro_expansions").should be_empty
      File.write(File.join(dir, "bad.jsonl"), "{}\n")
      Expansions.main([File.join(dir, "bad.jsonl")], ROOT, nil, File.join(dir, "trap2")).should eq 1
      Dir.exists?(File.join(dir, "trap2")).should be_false
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "refuses the expansions command without both options and an input, and runs with them" do
    dir = File.tempname("codeql-cr-expansions-argv")
    begin
      root = ROOT.rchop("/")
      trap = File.join(dir, "trap")
      run = File.join(ROOT, RUNS[0])
      CodeqlCr.main(["expansions", "--source-root", root, "--output-dir", trap]).should eq 2
      CodeqlCr.main(["expansions", "--output-dir", trap, run]).should eq 2
      CodeqlCr.main(["expansions", "--source-root", root, run]).should eq 2
      # An option after the first input is read as an input, and refused.
      CodeqlCr.main(["expansions", "--source-root", root, "--output-dir", trap, run, "--file-list", run]).should eq 2
      Dir.exists?(trap).should be_false
      CodeqlCr.main(["expansions", "--source-root", root, "--output-dir", trap, run]).should eq 0
      Dir.children(trap).should eq ["codeql-cr-expansions.trap"]
    ensure
      FileUtils.rm_rf(dir)
    end
  end

  it "keeps the other commands' refusals: an unknown command, an option with no value, a missing option" do
    CodeqlCr.main([] of String).should eq 2
    CodeqlCr.main(["expand"]).should eq 2
    CodeqlCr.main(["extract", "--file-list"]).should eq 2
    CodeqlCr.main(["extract", "--file-list", "list", "--output-dir", "trap"]).should eq 2
    CodeqlCr.main(["expansions", "--source-root"]).should eq 2
  end
end

describe "the extractor without expansions" do
  it "writes none of the expansion tables for a file as written" do
    trap = CodeqlCrSpecHelper.ast(File.read(File.join(ROOT, "program.cr")), ROOT + "program.cr")
    tables = [] of String
    TrapReader.each(trap) { |name, _| tables << name }
    tables.uniq.select { |name| name.includes?("expan") }.should be_empty
    rows(trap, "crystal_macro_def").size.should eq 4
  end
end
