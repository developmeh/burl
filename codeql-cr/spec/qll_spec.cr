require "./spec_helper"

private def klass(name : String) : CodeqlCr::Ast::NodeClass
  CodeqlCr::Ast.classes.find!(&.name.==(name))
end

private def field(class_name : String, name : String) : CodeqlCr::Ast::Field
  klass(class_name).fields.find!(&.name.==(name))
end

# The body of `class NAME ... { ... }` in the generated library.
private def ql_class(name : String) : String
  text = CodeqlCr::Qll.text
  from = text.index!("\nclass #{name} extends ")
  text[from..text.index!("\n}\n", from)]
end

# Every `crystal_...(...)` atom of the library, as table name and arguments.
private def atoms(all : Bool = false) : Array({String, Array(String)})
  CodeqlCr::Qll.text(all: all).scan(/\b(crystal_[a-z0-9_]+)\(([^)]*)\)/).map do |m|
    {m[1], m[2].split(",").map(&.strip)}
  end
end

# table => number of columns, for the AST tables and the tables of
# expanded code, which the dbscheme declares as text.
private def declared_tables : Hash(String, Int32)
  tables = CodeqlCr::Dbscheme.ast_tables(CodeqlCr::Ast.classes).to_h { |t| {t.name, t.columns.size} }
  CodeqlCr::Dbscheme::EXPANSIONS.scan(/^(crystal_[a-z0-9_]+)\(\n(.*?)\n\);/m) do |m|
    tables[m[1]] = m[2].lines.size
  end
  tables
end

describe CodeqlCr::Qll do
  it "is the file in ql/lib, byte for byte" do
    path = File.join("ql", "lib", "Ast.qll")
    File.write(path, CodeqlCr::Qll.text) if ENV["CODEQL_CR_RECORD"]? == "1"
    CodeqlCrSpecHelper.first_difference(File.read(path), CodeqlCr::Qll.text).should be_nil
  end

  it "prints AllAst.qll as the file in ql/lib, byte for byte" do
    path = File.join("ql", "lib", "AllAst.qll")
    text = CodeqlCr::Qll.text(all: true)
    File.write(path, text) if ENV["CODEQL_CR_RECORD"]? == "1"
    CodeqlCrSpecHelper.first_difference(File.read(path), text).should be_nil
  end

  it "leaves expanded code out of Ast.qll's nodes, and keeps it in AllAst.qll's" do
    written = CodeqlCr::Qll.text
    all = CodeqlCr::Qll.text(all: true)
    charpred = "  AstNode() { not crystal_expanded_node(this, _) }\n"
    written.scan(charpred).size.should eq 1
    all.should_not contain("AstNode() {")
    written.should_not contain("isExpanded")
    all.should contain("  predicate isExpanded() { crystal_expanded_node(this, _) }\n")
    all.should contain("  int getTextStartLine() { crystal_expanded_node_position(this, result, _, _, _) }\n")
    # Past the root class, the two files are the same classes.
    rest = ->(text : String) { text[text.index!("\n/** A `Crystal::Alias` node. */")..] }
    rest.call(all).should eq rest.call(written)
    written.scan(/^class /m).size.should eq all.scan(/^class /m).size
  end

  it "names a member after the field, and a flag as a predicate" do
    CodeqlCr::Qll.signature(field("Call", "name")).should eq "string getName()"
    CodeqlCr::Qll.signature(field("Call", "obj")).should eq "AstNode getObj()"
    CodeqlCr::Qll.signature(field("Call", "args")).should eq "AstNode getArgs(int index)"
    CodeqlCr::Qll.signature(field("Call", "block")).should eq "Block getBlock()"
    CodeqlCr::Qll.signature(field("Call", "name_location")).should eq "Location getNameLocation()"
    CodeqlCr::Qll.signature(field("Block", "unpacks")).should eq "Expressions getUnpacks(int index)"
    CodeqlCr::Qll.signature(field("Block", "splat_index")).should eq "int getSplatIndex()"
    CodeqlCr::Qll.signature(field("Call", "global")).should eq "predicate isGlobal()"
    CodeqlCr::Qll.signature(field("Call", "has_parentheses")).should eq "predicate hasParentheses()"
    CodeqlCr::Qll.signature(field("Def", "calls_super")).should eq "predicate callsSuper()"
  end

  it "reads a field from the table and column the dbscheme gives it" do
    call = klass("Call")
    CodeqlCr::Qll.atom(call, field("Call", "name")).should eq "crystal_call_def(this, result, _, _, _, _, _)"
    CodeqlCr::Qll.atom(call, field("Call", "has_parentheses")).should eq "crystal_call_def(this, _, _, _, _, _, 1)"
    CodeqlCr::Qll.atom(call, field("Call", "obj")).should eq "crystal_call_obj(this, result)"
    CodeqlCr::Qll.atom(call, field("Call", "args")).should eq "crystal_call_args(this, index, result)"
  end

  it "uses only tables the dbscheme declares, with as many columns" do
    declared = declared_tables
    declared["crystal_expanded_node_position"].should eq 5
    [false, true].each do |all|
      used = atoms(all)
      used.size.should be > 250
      wrong = used.reject { |(name, args)| declared[name]? == args.size }
      wrong.map { |(name, args)| "#{name}/#{args.size}" }.uniq.should eq [] of String
    end
  end

  it "has a member for every field of every class" do
    declared = CodeqlCr::Dbscheme.ast_tables(CodeqlCr::Ast.classes).sum { |t| t.name.ends_with?("_def") ? t.columns.size - 1 : 1 }
    # The two tables of every node are read by AstNode's five atoms, and
    # a sixth leaves expanded code out. Each other column or field table
    # is read by one atom, and a field an abstract class shares is read
    # there for each class under it. AllAst.qll has no sixth, and five of
    # its own for what an expanded node has more.
    fields = CodeqlCr::Ast.classes.sum(&.fields.size)
    (atoms.size - 6).should eq fields
    (atoms(all: true).size - 10).should eq fields
    # Three tables belong to no class: location, parent and macro branch code.
    declared.should eq fields + 3
  end

  it "gives a shared field to the abstract class, and not again to each class under it" do
    ql_class("UnaryExpression").should contain "AstNode getExp() {\n    crystal_align_of_def(this, result) or\n"
    ql_class("UnaryExpression").should contain "    crystal_splat_def(this, result)\n  }"
    ql_class("Not").should_not contain "getExp"
    ql_class("Not").should contain "class Not extends UnaryExpression, @crystal_not {"
    # Return's `exp` may be absent, so it is a table of its own.
    ql_class("ControlExpression").should contain "crystal_return_exp(this, result)"
    ql_class("BinaryOp").should contain "crystal_or_def(this, _, result)"
  end

  it "gives an abstract class only the fields all its classes share" do
    shared = CodeqlCr::Ast::Field.new("exp", :one, :node, "ASTNode")
    only = CodeqlCr::Ast::Field.new("extra", :one, :text, "")
    text = CodeqlCr::Qll.text([
      CodeqlCr::Ast::NodeClass.new("Wrap", "ASTNode", true, [] of CodeqlCr::Ast::Field),
      CodeqlCr::Ast::NodeClass.new("WrapWide", "Wrap", false, [shared, only]),
      CodeqlCr::Ast::NodeClass.new("WrapPlain", "Wrap", false, [shared]),
    ])
    text.should contain <<-QLL
      class Wrap extends AstNode, @crystal_wrap {
        AstNode getExp() {
          crystal_wrap_wide_def(this, result, _) or
          crystal_wrap_plain_def(this, result)
        }
      }
      QLL
    text.should contain <<-QLL
      class WrapWide extends Wrap, @crystal_wrap_wide {
        override string getNodeClass() { result = "WrapWide" }

        string getExtra() { crystal_wrap_wide_def(this, _, result) }
      }
      QLL
  end

  it "says which class a node is, for every concrete class" do
    names = CodeqlCr::Qll.text.scan(/override string getNodeClass\(\) \{ result = "(\w+)" \}/).map(&.[1])
    names.should eq CodeqlCr::Ast.classes.reject(&.abstract).map(&.name)
  end

  it "stops when two fields would get one member name" do
    twice = CodeqlCr::Ast::NodeClass.new("Twice", "ASTNode", false, [
      CodeqlCr::Ast::Field.new("abstract", :one, :flag, ""),
      CodeqlCr::Ast::Field.new("is_abstract", :one, :flag, ""),
    ])
    expect_raises(Exception, "two fields of Twice get the same member name") do
      CodeqlCr::Qll.text([twice])
    end
  end

  it "stops when a field would hide a member every node has" do
    hides = CodeqlCr::Ast::NodeClass.new("Hides", "ASTNode", false, [
      CodeqlCr::Ast::Field.new("parent", :optional, :node, "ASTNode"),
    ])
    expect_raises(Exception, "Hides's field would hide AstNode.getParent") do
      CodeqlCr::Qll.text([hides])
    end
  end

  it "stops when a node class has the name of a class the library needs" do
    location = CodeqlCr::Ast::NodeClass.new("Location", "ASTNode", false, [] of CodeqlCr::Ast::Field)
    expect_raises(Exception, "the node class Location would hide a class Ast.qll needs") do
      CodeqlCr::Qll.text([location])
    end
  end
end
