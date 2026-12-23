require "./ast"
require "./dbscheme"

module CodeqlCr
  # Prints Ast.qll, the QL classes over the AST tables: one class per
  # `Crystal::ASTNode` subclass, with a member for each field. It reads the
  # same `Ast.classes` as `Dbscheme`, so a class in the library always has
  # its table, and a member always has its column. The file in ql/lib is
  # this output; checks.codeql-cr-dbscheme fails when the two differ.
  #
  # Crystal.qll imports the file under the name `Ast`, so in a query
  # `Ast::Call` is a call node and `Call` stays the calls-by-name class of
  # Crystal.qll.
  module Qll
    # A flag whose name already starts with one of these reads as a
    # predicate as it is: `has_parentheses` is `hasParentheses()`. Any
    # other flag gets `is` in front: `abstract` is `isAbstract()`.
    FLAG_VERBS = %w(has is calls uses assigns)

    # Members every node has, written by hand in `HEAD`. A field of the
    # same name would hide one of them, so it stops the build.
    NODE_MEMBERS = %w(getNodeClass getLocation getLocationOrigin getParent getParentIndex getAChild toString
      isExpanded getTextStartLine getTextStartColumn getTextEndLine getTextEndColumn)

    # The root class is written by hand, in two forms. `%NODES%` is what
    # decides which nodes a library sees, and `%EXPANDED%` the members
    # only AllAst.qll has.
    HEAD = <<-'QLL'
      private import Crystal

      /** A node of the tree, of any class. */
      class AstNode extends @crystal_ast_node {
      %NODES%
        /** Gets the compiler's name for this node's class, without `Crystal::`. */
        string getNodeClass() { none() }

        /** Gets the node's place in its file. `getLocationOrigin` says how far to trust it. */
        Location getLocation() { crystal_ast_node_location(this, result, _) }

        /**
         * Gets where the location came from: 0 the parser gave the start
         * and the end; 1 it gave no end, and the end is the start; 2 it
         * gave none, and the location is the nearest ancestor's. A node of
         * expanded code has two more: 3 it is in text a macro generated,
         * and the location is where that macro was expanded in the written
         * code; 4 the compiler pasted written code into the expansion, and
         * the location is where that code was written, start only. Written
         * code read from a branch of a macro `if` block has 5, 6 and 7 for
         * 0, 1 and 2, and a read of a local that the parser took for a call
         * has 8 and 9 for 0 and 1 (see crystal.dbscheme).
         */
        int getLocationOrigin() { crystal_ast_node_location(this, _, result) }

        /** Gets the node this one is a field of. The root of a file or of an expansion has none. */
        AstNode getParent() { crystal_ast_node_parent(this, result, _) }

        /** Gets this node's place among its parent's children, in the compiler's field order. */
        int getParentIndex() { crystal_ast_node_parent(this, _, result) }

        /** Gets a node that is a field of this one. */
        AstNode getAChild() { crystal_ast_node_parent(result, this, _) }
      %EXPANDED%
        string toString() { result = this.getNodeClass() }
      }
      QLL

    # Ast.qll: the code as it is written. A node of expanded code is left
    # out, so a query written before expansions existed reads the same
    # rows whether or not a database holds any.
    WRITTEN_NODES = <<-'QLL'
        AstNode() { not crystal_expanded_node(this, _) }

      QLL

    # AllAst.qll: every node, written or expanded, and which it is.
    EXPANDED_MEMBERS = <<-'QLL'

        /**
         * Holds if this node is expanded code: it was parsed from text the
         * compiler generated for a macro, and is nowhere in a file as it
         * is. Macros.qll gives its expansion.
         */
        predicate isExpanded() { crystal_expanded_node(this, _) }

        /** Gets the line this node starts on in its expansion's text, for a node of location origin 3. */
        int getTextStartLine() { crystal_expanded_node_position(this, result, _, _, _) }

        /** Gets the column this node starts at in its expansion's text. */
        int getTextStartColumn() { crystal_expanded_node_position(this, _, result, _, _) }

        /** Gets the line this node ends on in its expansion's text. */
        int getTextEndLine() { crystal_expanded_node_position(this, _, _, result, _) }

        /** Gets the column this node ends at in its expansion's text. */
        int getTextEndColumn() { crystal_expanded_node_position(this, _, _, _, result) }

      QLL

    def self.head(all : Bool) : String
      HEAD.sub("%NODES%\n", all ? "" : WRITTEN_NODES + "\n").sub("%EXPANDED%\n", all ? EXPANDED_MEMBERS + "\n" : "\n")
    end

    def self.ql_class(target : String) : String
      target == "ASTNode" ? "AstNode" : target
    end

    def self.member(field : Ast::Field) : String
      camel = field.name.camelcase
      return "get#{camel}" unless field.content.flag?
      verb = field.name.split('_').first
      FLAG_VERBS.includes?(verb) ? field.name.camelcase(lower: true) : "is#{camel}"
    end

    def self.result_type(field : Ast::Field) : String
      case field.content
      in .node?     then ql_class(field.target)
      in .text?     then "string"
      in .number?   then "int"
      in .position? then "Location"
      in .flag?     then "predicate"
      end
    end

    # The member's signature, without its body: `string getName()`,
    # `Arg getArgs(int index)`, `predicate isAbstract()`.
    def self.signature(field : Ast::Field) : String
      params = field.shape.list? || field.shape.keyed? ? "int index" : ""
      "#{result_type(field)} #{member(field)}(#{params})"
    end

    # The table atom that holds `field` for a node of `klass`, with `this`
    # as the node. A flag is its column equal to 1.
    def self.atom(klass : Ast::NodeClass, field : Ast::Field, this : String = "this") : String
      case field.shape
      in .one?
        ones = klass.fields.select(&.shape.one?)
        columns = ones.map do |one|
          next "_" unless one.name == field.name
          field.content.flag? ? "1" : "result"
        end
        "#{klass.table}_def(#{([this] + columns).join(", ")})"
      in .optional?
        "#{klass.table}_#{field.name}(#{this}, result)"
      in .list?, .keyed?
        "#{klass.table}_#{field.name}(#{this}, index, result)"
      end
    end

    # The concrete classes under `klass`, when the compiler's class is abstract.
    def self.members(klass : Ast::NodeClass, classes : Array(Ast::NodeClass)) : Array(Ast::NodeClass)
      classes.reject(&.abstract).select { |c| Dbscheme.inherits?(c, klass.name, classes) }
    end

    # The fields every class under `klass` holds in the same way. The
    # abstract class gets one member for each, and its subclasses inherit it.
    def self.shared(klass : Ast::NodeClass, classes : Array(Ast::NodeClass)) : Array(Ast::Field)
      under = members(klass, classes)
      return [] of Ast::Field if under.empty?
      under.first.fields.select { |f| under.all?(&.fields.includes?(f)) }
    end

    # The fields `klass` already has a member for, from an abstract class above it.
    def self.inherited(klass : Ast::NodeClass, classes : Array(Ast::NodeClass)) : Array(Ast::Field)
      found = [] of Ast::Field
      parent = classes.find { |c| c.name == klass.parent }
      while parent
        found.concat(shared(parent, classes))
        above = parent.parent
        parent = classes.find { |c| c.name == above }
      end
      found
    end

    def self.concrete_class(io : IO, klass : Ast::NodeClass, classes : Array(Ast::NodeClass)) : Nil
      io << "/** A `Crystal::" << klass.name << "` node. */\n"
      io << "class " << klass.name << " extends " << ql_class(klass.parent) << ", @" << klass.table << " {\n"
      io << "  override string getNodeClass() { result = \"" << klass.name << "\" }\n"
      (klass.fields - inherited(klass, classes)).each do |field|
        io << "\n  " << signature(field) << " { " << atom(klass, field) << " }\n"
      end
      io << "}\n"
    end

    # An abstract class of the compiler's, such as `BinaryOp`: its nodes
    # are those of its concrete subclasses, and it has a member for each
    # field that all of them hold in the same way.
    def self.abstract_class(io : IO, klass : Ast::NodeClass, classes : Array(Ast::NodeClass)) : Nil
      members = members(klass, classes)
      return if members.empty?
      io << "/** A node of a class under `Crystal::" << klass.name << "`. */\n"
      io << "class " << klass.name << " extends " << ql_class(klass.parent) << ", @" << klass.table << " {\n"
      (shared(klass, classes) - inherited(klass, classes)).each_with_index do |field, i|
        io << "\n" if i > 0
        io << "  " << signature(field) << " {\n"
        members.each_with_index do |m, j|
          io << "    " << atom(m, field) << (j == members.size - 1 ? "\n" : " or\n")
        end
        io << "  }\n"
      end
      io << "}\n"
    end

    # `all` false prints Ast.qll, the code as written; true prints
    # AllAst.qll, the same classes over written and expanded code.
    def self.text(classes : Array(Ast::NodeClass) = Ast.classes, all : Bool = false) : String
      classes.each do |klass|
        raise "codeql-cr: the node class #{klass.name} would hide a class Ast.qll needs" if %w(AstNode Location File).includes?(klass.name)
        names = klass.fields.map { |f| member(f) }
        raise "codeql-cr: two fields of #{klass.name} get the same member name in Ast.qll (#{names.join(", ")})" unless names.uniq.size == names.size
        if hidden = names.find { |name| NODE_MEMBERS.includes?(name) }
          raise "codeql-cr: #{klass.name}'s field would hide AstNode.#{hidden} in Ast.qll"
        end
      end
      String.build do |io|
        io << "/**\n"
        if all
          io << " * Classes over the AST tables of crystal.dbscheme, for code as it is\n"
          io << " * written and for the code the compiler expanded macros to.\n"
          io << " * Generated by `codeql-cr-extractor qll-all`, built with Crystal " << Crystal::VERSION << ".\n"
        else
          io << " * Classes over the AST tables of crystal.dbscheme.\n"
          io << " * Generated by `codeql-cr-extractor qll`, built with Crystal " << Crystal::VERSION << ".\n"
        end
        io << " * Do not edit: `just codeql-cr-generate` rewrites it, and\n"
        io << " * checks.codeql-cr-dbscheme compares it with what the extractor prints.\n"
        io << " *\n"
        io << " * A class is named as the compiler names it, and a member as the\n"
        io << " * compiler names the field: `Call.getArgs(i)` is `Crystal::Call#args[i]`.\n"
        io << " * A field that may be absent has no result when it is. A flag is a\n"
        io << " * predicate. An enum member is its name.\n"
        io << " *\n"
        if all
          io << " * These are the classes of Ast.qll, and here each also holds the nodes\n"
          io << " * of expanded code: `AstNode.isExpanded()` says which a node is. A\n"
          io << " * database has expanded code only when `codeql-cr-extractor expansions`\n"
          io << " * was run for it; without it this file and Ast.qll hold the same nodes.\n"
          io << " * Macros.qll imports this file as `AllAst` and links an expanded node\n"
          io << " * to its expansion and to the macro call as written.\n"
        else
          io << " * Only code as it is written is here. The code the compiler expanded\n"
          io << " * macros to, when a database holds any, is in AllAst.qll.\n"
          io << " *\n"
          io << " * Crystal.qll imports this file as `Ast`, so a query that imports\n"
          io << " * Crystal writes `Ast::Call`, apart from the `Call` of Crystal.qll.\n"
        end
        io << " */\n\n"
        io << head(all) << "\n"
        classes.each do |klass|
          io << "\n"
          klass.abstract ? abstract_class(io, klass, classes) : concrete_class(io, klass, classes)
        end
      end
    end
  end
end
