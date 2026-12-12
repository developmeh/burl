require "./spec_helper"

private def klass(name : String) : CodeqlCr::Ast::NodeClass
  CodeqlCr::Ast.classes.find!(&.name.==(name))
end

private def field(class_name : String, name : String) : CodeqlCr::Ast::Field
  klass(class_name).fields.find!(&.name.==(name))
end

describe CodeqlCr::Ast do
  it "describes every ASTNode subclass of this compiler once" do
    classes = CodeqlCr::Ast.classes
    classes.map(&.name).uniq.size.should eq classes.size
    # Crystal 1.21.0: 95 concrete classes and 3 abstract ones. A Crystal
    # that adds or drops a class changes these, and the dbscheme with them.
    classes.count(&.abstract).should eq 3
    classes.reject(&.abstract).size.should eq 95
    classes.select(&.abstract).map(&.name).should eq %w(BinaryOp ControlExpression UnaryExpression)
  end

  it "reads a field's shape and content off the instance variable's type" do
    field("Call", "name").should eq CodeqlCr::Ast::Field.new("name", :one, :text, "")
    field("Call", "obj").should eq CodeqlCr::Ast::Field.new("obj", :optional, :node, "ASTNode")
    field("Call", "args").should eq CodeqlCr::Ast::Field.new("args", :list, :node, "ASTNode")
    field("Call", "block").should eq CodeqlCr::Ast::Field.new("block", :optional, :node, "Block")
    field("Call", "global").should eq CodeqlCr::Ast::Field.new("global", :one, :flag, "")
    field("Call", "visibility").should eq CodeqlCr::Ast::Field.new("visibility", :one, :text, "")
    field("Call", "name_location").should eq CodeqlCr::Ast::Field.new("name_location", :optional, :position, "")
    field("Block", "unpacks").should eq CodeqlCr::Ast::Field.new("unpacks", :keyed, :node, "Expressions")
    field("Block", "splat_index").should eq CodeqlCr::Ast::Field.new("splat_index", :optional, :number, "")
    field("Path", "names").should eq CodeqlCr::Ast::Field.new("names", :list, :text, "")
    field("StringInterpolation", "heredoc_indent").should eq CodeqlCr::Ast::Field.new("heredoc_indent", :one, :number, "")
    field("CharLiteral", "value").should eq CodeqlCr::Ast::Field.new("value", :one, :text, "")
  end

  it "flattens a record into one field per member" do
    klass("HashLiteral").fields.map(&.name).should eq %w(entries_key entries_value of_key of_value name)
    field("HashLiteral", "entries_key").should eq CodeqlCr::Ast::Field.new("entries_key", :list, :node, "ASTNode")
    field("HashLiteral", "of_value").should eq CodeqlCr::Ast::Field.new("of_value", :optional, :node, "ASTNode")
    field("NamedTupleLiteral", "entries_key").should eq CodeqlCr::Ast::Field.new("entries_key", :list, :text, "")
  end

  it "stores no location, back pointer or cache as a field" do
    klass("Call").fields.map(&.name).should_not contain "name_size"
    klass("Block").fields.map(&.name).should_not contain "call"
    CodeqlCr::Ast.classes.flat_map(&.fields.map(&.name)).should_not contain "location"
    CodeqlCr::Ast.classes.flat_map(&.fields.map(&.name)).should_not contain "end_location"
  end

  it "gives an inherited field to each subclass" do
    %w(Not Splat Out).each { |name| klass(name).fields.map(&.name).should eq ["exp"] }
    klass("Return").fields.should eq [CodeqlCr::Ast::Field.new("exp", :optional, :node, "ASTNode")]
  end
end

describe CodeqlCr::Dbscheme do
  it "is the file in ql/lib, byte for byte" do
    path = File.join("ql", "lib", "crystal.dbscheme")
    File.write(path, CodeqlCr::Dbscheme.text) if ENV["CODEQL_CR_RECORD"]? == "1"
    CodeqlCrSpecHelper.first_difference(File.read(path), CodeqlCr::Dbscheme.text).should be_nil
  end

  it "puts an always-present field in the _def table and gives the others a table each" do
    tables = CodeqlCr::Dbscheme.tables(klass("Call")).map(&.to_s)
    tables.first.should eq <<-DBSCHEME + "\n"
      crystal_call_def(
        unique int id: @crystal_call,
        string name: string ref,
        int global: int ref,
        string visibility: string ref,
        int expansion: int ref,
        int args_in_brackets: int ref,
        int has_parentheses: int ref
      );
      DBSCHEME
    tables.should contain <<-DBSCHEME + "\n"
      crystal_call_obj(
        unique int crystal_call: @crystal_call ref,
        unique int obj: @crystal_ast_node ref
      );
      DBSCHEME
    tables.should contain <<-DBSCHEME + "\n"
      #keyset[crystal_call, index]
      crystal_call_args(
        int crystal_call: @crystal_call ref,
        int index: int ref,
        unique int args: @crystal_ast_node ref
      );
      DBSCHEME
    tables.should contain <<-DBSCHEME + "\n"
      crystal_call_name_location(
        unique int crystal_call: @crystal_call ref,
        int name_location: @location_default ref
      );
      DBSCHEME
  end

  it "appends __ to a column name the dbscheme language reserves" do
    CodeqlCr::Dbscheme.column("of").should eq "of__"
    CodeqlCr::Dbscheme.column("string").should eq "string__"
    CodeqlCr::Dbscheme.column("else").should eq "else"
    CodeqlCr::Dbscheme.tables(klass("ArrayLiteral")).map(&.to_s).should contain <<-DBSCHEME + "\n"
      crystal_array_literal_of(
        unique int crystal_array_literal: @crystal_array_literal ref,
        unique int of__: @crystal_ast_node ref
      );
      DBSCHEME
    CodeqlCr::Dbscheme.tables(klass("Require")).first.to_s.should contain "string string__: string ref"
  end

  it "names a field's class where the compiler declares one" do
    CodeqlCr::Dbscheme.tables(klass("ClassDef")).first.to_s.should contain "int name: @crystal_path ref"
    CodeqlCr::Dbscheme.tables(klass("Case")).map(&.to_s).join.should contain "unique int whens: @crystal_when ref"
  end

  it "makes a union of every concrete class, and one per abstract class" do
    unions = CodeqlCr::Dbscheme.unions(CodeqlCr::Ast.classes)
    unions.size.should eq 4
    unions.first.split(" | ").size.should eq 95
    unions.should contain "@crystal_binary_op = @crystal_and | @crystal_or"
    unions.should contain "@crystal_control_expression = @crystal_break | @crystal_next | @crystal_return"
  end

  it "refuses two classes whose tables would share a name" do
    twice = [klass("Var"), klass("Var")]
    expect_raises(Exception, "two generated tables are named crystal_var_def") do
      CodeqlCr::Dbscheme.ast_tables(twice)
    end
  end

  it "refuses a field named like another column of its table" do
    clash = CodeqlCr::Ast::NodeClass.new("Odd", "ASTNode", false,
      [CodeqlCr::Ast::Field.new("index", :list, :text, "")])
    expect_raises(Exception, "crystal_odd_index repeats a column") do
      CodeqlCr::Dbscheme.ast_tables([clash])
    end
  end
end
