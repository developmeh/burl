require "./ast"

module CodeqlCr
  # Prints crystal.dbscheme. The file in ql/lib is this output, kept in
  # the tree because the queries and the pack read it from there;
  # checks.codeql-cr-dbscheme fails when the two differ.
  module Dbscheme
    # Column names the dbscheme language keeps for itself. GitHub's
    # generator appends `__` to each (RESERVED_KEYWORDS in
    # shared/tree-sitter-extractor/src/node_types.rs, github/codeql
    # 39217b4c, read 2026-12-12), and so does this one.
    RESERVED = %w(boolean case date float int key of order ref string subtype type unique varchar)

    # The tables the CodeQL CLI and its shared libraries expect of any
    # language, and the six tables the slice-2 queries read. These are
    # written out by hand: nothing in the compiler's classes names them.
    FIXED = <<-'DBSCHEME'
      /*- Files and folders -*/

      locations_default(
        unique int id: @location_default,
        int file: @file ref,
        int beginLine: int ref,
        int beginColumn: int ref,
        int endLine: int ref,
        int endColumn: int ref
      );

      files(
        unique int id: @file,
        string name: string ref
      );

      folders(
        unique int id: @folder,
        string name: string ref
      );

      @container = @file | @folder

      containerparent(
        int parent: @container ref,
        unique int child: @container ref
      );

      /*- Source location prefix -*/

      sourceLocationPrefix(string prefix : string ref);

      /*- Diagnostic messages -*/

      diagnostics(
        unique int id: @diagnostic,
        int severity: int ref,
        string error_tag: string ref,
        string error_message: string ref,
        string full_error_message: string ref,
        int location: @location_default ref
      );

      case @diagnostic.severity of
        10 = @diagnostic_debug
      | 20 = @diagnostic_info
      | 30 = @diagnostic_warning
      | 40 = @diagnostic_error
      ;

      /*- Crystal: calls by name -*/

      // A `def` directly in a file's body, bare or under `private`/`protected`.
      top_level_defs(
        unique int id: @top_level_def,
        string name: string ref,
        int location: @location_default ref
      );

      // A method call, syntax only: nothing says which def it reaches.
      // `receiver` is the receiver's source text ("" for none). `scope` is the
      // innermost enclosing def (`A::B.m` or `A::B#m`), class or module.
      calls(
        unique int id: @call,
        string name: string ref,
        string receiver: string ref,
        int arg_count: int ref,
        string scope: string ref,
        int location: @location_default ref
      );

      // The index-th positional argument of a call. kind: 0 a string literal,
      // 1 a string interpolation, 2 anything else.
      call_args(
        unique int id: @call_arg,
        int call: @call ref,
        int index: int ref,
        int kind: int ref,
        string text: string ref,
        int location: @location_default ref
      );

      // A string with #{...} in it, wherever it appears.
      interpolations(
        unique int id: @interpolation,
        int location: @location_default ref
      );

      // The index-th piece of an interpolation. kind: 0 literal text,
      // 1 an expression, with `text` its source.
      interpolation_parts(
        int interpolation: @interpolation ref,
        int index: int ref,
        int kind: int ref,
        string text: string ref
      );

      // An argument that is an interpolation, and which one.
      arg_interpolation(
        unique int arg: @call_arg ref,
        int interpolation: @interpolation ref
      );
      DBSCHEME

    AST_NOTES = <<-'DBSCHEME'
      // One table per class, named crystal_<class>_def, with a column for each
      // field the class always has. A field that may be absent, or holds a list,
      // has a table of its own named crystal_<class>_<field>. A flag is 0 or 1.
      // An enum member is its name. A field that holds a record, such as a hash
      // literal's entry, is one field per member: entries_key, entries_value.
      //
      // Every node has one row in crystal_ast_node_location. `origin` says where
      // the row came from: 0 the parser gave the start and the end; 1 the parser
      // gave no end, and the start is written as the end; 2 the parser gave no
      // location, and the row is the nearest ancestor's that has one (line 0 of
      // the file for a root with none).
      //
      // Every node but a file's root has one row in crystal_ast_node_parent.
      // `parent_index` counts the parent's children in the order the compiler's
      // class declares its fields, which is not always source order.
      DBSCHEME

    def self.column(name : String) : String
      RESERVED.includes?(name) ? "#{name}__" : name
    end

    def self.db_type(target : String) : String
      target == "ASTNode" ? "@crystal_ast_node" : "@#{Ast.table(target)}"
    end

    # One table: its name, a keyset or nil, and its columns as written.
    record Table, name : String, keyset : Array(String)?, columns : Array({String, String}) do
      def to_s(io : IO) : Nil
        keyset.try { |k| io << "#keyset[" << k.join(", ") << "]\n" }
        io << name << "(\n"
        columns.each_with_index do |(column, type), i|
          io << "  " << type.sub("%", column) << (i == columns.size - 1 ? "\n" : ",\n")
        end
        io << ");\n"
      end
    end

    # The generated tables of one class: `_def` first, then one per
    # optional or list field, in the order the compiler declares them.
    def self.tables(klass : Ast::NodeClass) : Array(Table)
      owner = klass.table
      own = "@#{owner}"
      definition = [{"id", "unique int %: #{own}"}]
      others = [] of Table
      klass.fields.each do |field|
        name = column(field.name)
        value = case field.content
                in .node?     then "int %: #{db_type(field.target)} ref"
                in .text?     then "string %: string ref"
                in .number?   then "int %: int ref"
                in .flag?     then "int %: int ref"
                in .position? then "int %: @location_default ref"
                end
        unique_value = field.content.node? ? "unique #{value}" : value
        case field.shape
        in .one?
          definition << {name, value}
        in .optional?
          others << Table.new("#{owner}_#{field.name}", nil,
            [{owner, "unique int %: #{own} ref"}, {name, unique_value}])
        in .list?, .keyed?
          others << Table.new("#{owner}_#{field.name}", [owner, "index"],
            [{owner, "int %: #{own} ref"}, {"index", "int %: int ref"}, {name, unique_value}])
        end
      end
      [Table.new("#{owner}_def", nil, definition)] + others
    end

    # Every generated table, with the two that hold every node first.
    # Raises when two tables share a name or a table repeats a column, so
    # a class or field name that collides stops here and not in the CLI.
    def self.ast_tables(classes : Array(Ast::NodeClass)) : Array(Table)
      all = [
        Table.new("crystal_ast_node_location", nil, [
          {"node", "unique int %: @crystal_ast_node ref"},
          {"loc", "int %: @location_default ref"},
          {"origin", "int %: int ref"},
        ]),
        Table.new("crystal_ast_node_parent", ["parent", "parent_index"], [
          {"node", "unique int %: @crystal_ast_node ref"},
          {"parent", "int %: @crystal_ast_node ref"},
          {"parent_index", "int %: int ref"},
        ]),
      ]
      classes.reject(&.abstract).each { |klass| all.concat(tables(klass)) }
      all.group_by(&.name).each do |name, same|
        raise "codeql-cr: two generated tables are named #{name}" if same.size > 1
      end
      all.each do |table|
        names = table.columns.map(&.[0])
        raise "codeql-cr: #{table.name} repeats a column (#{names.join(", ")})" unless names.uniq.size == names.size
      end
      all
    end

    # `@crystal_<abstract class> = ` its concrete subclasses, nearest first
    # in name order. An abstract class with none has no union.
    def self.unions(classes : Array(Ast::NodeClass)) : Array(String)
      concrete = classes.reject(&.abstract)
      lines = ["@crystal_ast_node = #{concrete.map { |c| "@#{c.table}" }.join(" | ")}"]
      classes.select(&.abstract).each do |klass|
        members = concrete.select { |c| inherits?(c, klass.name, classes) }
        lines << "@#{klass.table} = #{members.map { |c| "@#{c.table}" }.join(" | ")}" unless members.empty?
      end
      lines
    end

    def self.inherits?(klass : Ast::NodeClass, ancestor : String, classes : Array(Ast::NodeClass)) : Bool
      parent = klass.parent
      while parent != "ASTNode"
        return true if parent == ancestor
        parent = classes.find!(&.name.==(parent)).parent
      end
      false
    end

    def self.text(classes : Array(Ast::NodeClass) = Ast.classes) : String
      String.build do |io|
        io << "// CodeQL database schema for Crystal.\n"
        io << "// Generated by `codeql-cr-extractor dbscheme`, built with Crystal " << Crystal::VERSION << ".\n"
        io << "// Do not edit: `just codeql-cr-generate` rewrites it, and\n"
        io << "// checks.codeql-cr-dbscheme compares it with what the extractor prints.\n\n"
        io << FIXED << "\n\n"
        io << "/*- Crystal AST: one table per Crystal::ASTNode subclass of Crystal " << Crystal::VERSION << " -*/\n\n"
        io << AST_NOTES << "\n\n"
        unions(classes).each { |line| io << line << "\n\n" }
        ast_tables(classes).each { |table| io << table << "\n" }
      end.rchop + "\n"
    end
  end
end
