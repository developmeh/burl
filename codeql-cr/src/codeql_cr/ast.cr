# The full AST: one table per `Crystal::ASTNode` subclass, read off the
# compiler's own classes when the extractor is compiled (plan 2459, slice 3).
#
# `Ast.classes` describes what is stored, and `Ast.store` writes one node.
# Both expand `each_stored_field` over a class's instance variables, so the
# dbscheme and the TRAP cannot name different fields.
require "compiler/crystal/syntax"

module CodeqlCr
  module Ast
    # How many values a field holds.
    enum Shape
      One      # always present: a column of the class's `_def` table
      Optional # present or nil: a table of its own, one row at most per node
      List     # in order: a table of its own, keyed by node and index
      Keyed    # by an integer the compiler chose: the same table shape as List
    end

    # What a field's value is. Text also holds a Char and an enum member's
    # name; Flag is a Bool written as 0 or 1; Position is a line and column
    # the parser kept beside the node's own location.
    enum Content
      Node
      Text
      Number
      Flag
      Position
    end

    # `target` is the class a Node field is declared to hold, "ASTNode"
    # for any; it is "" for the other contents.
    record Field, name : String, shape : Shape, content : Content, target : String

    # `name` is the class without its namespace, `parent` its superclass
    # the same way. An abstract class has no table and no fields here.
    record NodeClass, name : String, parent : String, abstract : Bool, fields : Array(Field) do
      def table : String
        Ast.table(name)
      end
    end

    # Instance variables that are not fields of the stored tree, each with
    # the reason. `ASTNode@x` covers `@x` in every class.
    NOT_STORED = {
      "ASTNode@location"     => "the node's row in crystal_ast_node_location",
      "ASTNode@end_location" => "the node's row in crystal_ast_node_location",
      "Block@call"           => "points back up at the call that owns the block; walked as a child it never ends",
      "Call@name_size"       => "a cache of the name's length, -1 until something asks for it",
    }

    # A tree deeper than this is taken for a loop: an instance variable
    # that points back up the tree and is missing from NOT_STORED. The
    # deepest tree in burl's backend/src is 32 nodes and in Crystal
    # 1.21.0's standard library 33 (`ast_control`, 2026-12-12).
    MAX_DEPTH = 2000

    # Raised past MAX_DEPTH. The file gets a diagnostic and no AST.
    class TooDeep < Exception
    end

    def self.table(class_name : String) : String
      "crystal_#{class_name.underscore}"
    end

    # Expands to one line per stored field of `type`. With mode
    # `:describe` the line appends a Field to `fields`; with `:store` it
    # hands `node`'s value to `walker`. A record held in a field, such as
    # a hash literal's entry, is flattened into one field per member,
    # named `<field>_<member>`.
    #
    # A field whose type is none of the kinds below stops the build and
    # names the class and the variable, so a Crystal upgrade that adds one
    # cannot go unstored without a decision.
    macro each_stored_field(mode, type)
      {% klass = type.resolve %}
      {% short = klass.name.split("::").last %}
      {% for iv in klass.instance_vars %}
        {% unless ::CodeqlCr::Ast::NOT_STORED["ASTNode@#{iv.name}"] || ::CodeqlCr::Ast::NOT_STORED["#{short.id}@#{iv.name}"] %}
          {% parts = iv.type.union? ? iv.type.union_types.reject { |t| t == ::Nil } : [iv.type] %}
          {% if parts.size != 1 %}
            {% raise "codeql-cr: #{klass}@#{iv.name} is a union of #{parts.size} types (#{iv.type}), which the dbscheme generator does not store" %}
          {% end %}
          {% base = parts[0] %}
          {% generic = base.name(generic_args: false) %}
          {% if generic == "Array" %}
            {% shape = "List" %}
            {% elem = base.type_vars[0] %}
          {% elsif generic == "Hash" && base.type_vars[0] == ::Int32 %}
            {% shape = "Keyed" %}
            {% elem = base.type_vars[1] %}
          {% else %}
            {% shape = iv.type.nilable? ? "Optional" : "One" %}
            {% elem = base %}
          {% end %}
          {% if elem.struct? && elem.name.starts_with?("Crystal::") && !(elem <= ::Enum) %}
            {% for member in elem.instance_vars %}
              {% if shape == "List" %}
                ::CodeqlCr::Ast.stored_field({{mode}}, {{short}}, {{"#{iv.name}_#{member.name}"}}, {{shape}}, {{member.type}}, node.@{{iv.name}}.try(&.map(&.{{member.name}})))
              {% elsif shape == "Optional" %}
                ::CodeqlCr::Ast.stored_field({{mode}}, {{short}}, {{"#{iv.name}_#{member.name}"}}, {{shape}}, {{member.type}}, node.@{{iv.name}}.try(&.{{member.name}}))
              {% elsif shape == "One" %}
                ::CodeqlCr::Ast.stored_field({{mode}}, {{short}}, {{"#{iv.name}_#{member.name}"}}, {{shape}}, {{member.type}}, node.@{{iv.name}}.{{member.name}})
              {% else %}
                {% raise "codeql-cr: #{klass}@#{iv.name} is a hash of records (#{iv.type}), which the dbscheme generator does not store" %}
              {% end %}
            {% end %}
          {% else %}
            ::CodeqlCr::Ast.stored_field({{mode}}, {{short}}, {{iv.name.stringify}}, {{shape}}, {{elem}}, node.@{{iv.name}})
          {% end %}
        {% end %}
      {% end %}
    end

    # One field: `elem` is the type of one value, `value` the expression
    # that reads the field off `node`.
    macro stored_field(mode, klass, name, shape, elem, value)
      {% t = elem.resolve %}
      {% target = "" %}
      {% if t <= ::Crystal::ASTNode %}
        {% content = "Node" %}
        {% target = t.name.split("::").last %}
      {% elsif t == ::String || t == ::Char || t <= ::Enum %}
        {% content = "Text" %}
      {% elsif t == ::Bool %}
        {% content = "Flag" %}
      {% elsif t == ::Int32 %}
        {% content = "Number" %}
      {% elsif t == ::Crystal::Location %}
        {% content = "Position" %}
      {% else %}
        {% raise "codeql-cr: #{klass.id}@#{name.id} holds #{t}, which the dbscheme generator does not store: " \
                 "add a kind for it in codeql-cr/src/codeql_cr/ast.cr, or list the variable in NOT_STORED with the reason" %}
      {% end %}
      {% stored = %w(Node/One Node/Optional Node/List Node/Keyed Text/One Text/Optional Text/List) %}
      {% stored = stored + %w(Number/One Number/Optional Flag/One Position/Optional) %}
      {% unless stored.includes?("#{content.id}/#{shape.id}") %}
        {% raise "codeql-cr: #{klass.id}@#{name.id} is a #{shape.id} of #{content.id}, a combination the dbscheme generator does not store" %}
      {% end %}
      {% if mode == :describe %}
        fields << ::CodeqlCr::Ast::Field.new({{name}}, ::CodeqlCr::Ast::Shape::{{shape.id}}, ::CodeqlCr::Ast::Content::{{content.id}}, {{target}})
      {% else %}
        walker.{{content.downcase.id}}_{{shape.downcase.id}}(row, {{name}}, {{value}})
      {% end %}
    end

    def self.describe(type : T.class) : Array(Field) forall T
      fields = [] of Field
      each_stored_field(:describe, {{T}})
      fields
    end

    # Every ASTNode subclass, by name. A concrete class with a subclass
    # stops the build: its nodes would need a table of their own and a
    # place in a union with the subclass's, and no class is like that in
    # Crystal 1.21.0.
    def self.classes : Array(NodeClass)
      list = [] of NodeClass
      {% for c in ::Crystal::ASTNode.all_subclasses.sort_by(&.name) %}
        {% short = c.name.split("::").last %}
        {% parent = c.superclass.name.split("::").last %}
        {% if c.abstract? %}
          list << NodeClass.new({{short}}, {{parent}}, true, [] of Field)
        {% else %}
          {% unless c.subclasses.empty? %}
            {% raise "codeql-cr: #{c} is concrete and has subclasses (#{c.subclasses}), which the dbscheme generator does not store" %}
          {% end %}
          list << NodeClass.new({{short}}, {{parent}}, false, describe({{c}}))
        {% end %}
      {% end %}
      list
    end

    # Kept out of line so `store`, which recurses once per level of the
    # tree, holds one small frame instead of every class's fields.
    @[NoInline]
    def self.store_fields(node : T, row : AstWalker::Row, walker : AstWalker) : Nil forall T
      each_stored_field(:store, {{T}})
    end

    # Writes `node` and everything under it, and returns its label.
    def self.store(node : ::Crystal::ASTNode, parent : AstWalker::Row?, walker : AstWalker) : String
      {% begin %}
      case node
      {% for c in ::Crystal::ASTNode.all_subclasses.reject(&.abstract?).sort_by(&.name) %}
      when {{c}}
        row = walker.open({{"crystal_#{c.name.split("::").last.underscore.id}"}}, node, parent)
        store_fields(node, row, walker)
        walker.close(row)
      {% end %}
      else
        raise "codeql-cr: #{node.class} is not a class the dbscheme was generated from"
      end
      {% end %}
    end
  end
end
