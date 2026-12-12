require "./spec_helper"

private def differences(path : String, trap : String) : Array(String)
  AstControl.compare(path, File.read(path), trap, CodeqlCrSpecHelper.def_tables, AstControl::Tally.new)
end

# `trap` without its first line that starts with `start`.
private def without(trap : String, start : String) : String
  lines = trap.lines(chomp: false)
  lines.delete_at(lines.index!(&.starts_with?(start)))
  lines.join
end

describe AstControl do
  inputs = Dir.glob("fixtures/**/*.cr", "demo/app/src/**/*.cr", "demo/broken/*.cr").sort

  inputs.each do |path|
    it "finds the extractor's TRAP of #{path} equal to the control walk" do
      differences(path, CodeqlCrSpecHelper.extracted(path)).first(5).should be_empty
    end
  end

  it "counts what it compared" do
    tally = AstControl::Tally.new
    path = "fixtures/ast/every_node.cr"
    AstControl.compare(path, File.read(path), CodeqlCrSpecHelper.extracted(path), CodeqlCrSpecHelper.def_tables, tally)
    tally.files.should eq 1
    # Every concrete class has a node in this fixture.
    tally.counts.size.should eq 95
    tally.origins.keys.sort.should eq [0, 1, 2]
    tally.counts.values.sum.should eq tally.origins.values.sum
  end

  path = "fixtures/basic/main.cr"
  trap = CodeqlCrSpecHelper.extracted(path)

  it "refuses a TRAP that lacks one node's _def row" do
    found = differences(path, without(trap, "crystal_string_literal_def("))
    found.should contain "#{path}: StringLiteral: the control walker saw 1 nodes, and the extractor wrote 0"
    found.join("\n").should contain "has a location row and no _def row"
  end

  it "refuses a TRAP that lacks one node's location row" do
    id = CodeqlCrSpecHelper.tuples(trap, "crystal_require_def")[0][0].as(TrapReader::Ref).name
    found = differences(path, without(trap, "crystal_ast_node_location(#{id},"))
    found.should contain "#{path}: #{id} (Require) has no location row"
  end

  it "refuses a node written twice" do
    line = trap.lines.find!(&.starts_with?("crystal_require_def("))
    differences(path, trap + line + "\n").join("\n").should contain "has two _def rows"
    line = trap.lines.find!(&.starts_with?("crystal_ast_node_location("))
    differences(path, trap + line + "\n").join("\n").should contain "has two location rows"
  end

  it "refuses a node at another place" do
    row = CodeqlCrSpecHelper.tuples(trap, "crystal_ast_node_location").find!(&.[2].==(0_i64))
    place = row[1].as(TrapReader::Ref).name
    line = trap.lines.find!(&.starts_with?("locations_default(#{place},"))
    moved = line.sub(/,(\d+)\)$/) { ",#{$1.to_i + 1})" }
    moved.should_not eq line
    differences(path, trap.sub(line, moved)).join("\n").should match(/the control walker has a node at [\d:]+ origin 0, and the extractor wrote [\d:]+ origin 0/)
  end

  it "refuses a location row with another origin" do
    line = trap.lines.find!(&.matches?(/^crystal_ast_node_location\(.*,0\)$/))
    wrong = line.sub(/,0\)$/, ",1)")
    differences(path, trap.sub(line, wrong)).join("\n").should match(/origin 0, and the extractor wrote [\d:]+ origin 1/)
  end

  it "refuses a node cut loose from the tree" do
    found = differences(path, without(trap, "crystal_ast_node_parent("))
    found.should contain "#{path}: 2 nodes have no parent, and a file has one root"
  end

  it "refuses two children in one slot of a parent" do
    lines = trap.lines.select(&.starts_with?("crystal_ast_node_parent("))
    second = lines.find!(&.ends_with?(",1)"))
    clash = second.sub(/,1\)$/, ",0)")
    differences(path, trap.sub(second, clash)).join("\n").should match(/two children of #[0-9a-f]+ have index 0/)
  end

  it "wants one diagnostic and no AST of a file that does not parse" do
    broken = "fixtures/broken/bad.cr"
    good = CodeqlCrSpecHelper.extracted(broken)
    differences(broken, good).should be_empty
    differences(broken, without(good, "diagnostics(")).should eq ["#{broken}: does not parse, and its TRAP holds 0 diagnostics"]
    differences(broken, trap).first(5).join("\n").should match(/does not parse, and its TRAP holds \d+ AST nodes/)
  end

  it "sees the seven fields the compiler's Visitor passes over" do
    source = "class A::B; end\nmodule C; end\nenum D; E; end\nlib F; end\nannotation G; end\nalias H = I\ndef j(@[K] l); end\n"
    walker = AstControl::Walker.new
    Crystal::Parser.new(source).parse.accept(walker)
    # A, C, D, F, G, H as names, and I and K, which the Visitor does reach.
    walker.nodes.count(&.klass.==("Path")).should eq 8
    walker.nodes.count(&.klass.==("Annotation")).should eq 1
  end
end
