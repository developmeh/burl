require "./ast"

module CodeqlCr
  # Writes the full AST of one file as TRAP. `Ast.store` picks the class
  # and hands each field to one of the methods below, named for what the
  # field holds and how many values it has.
  class AstWalker
    # One node while its fields are being written: its label, the columns
    # of its `_def` row so far, and how many children it has been given.
    class Row
      getter id : String
      getter table : String
      getter location : String
      getter columns = [] of Label | Int32 | String
      @children = 0

      def initialize(@id, @table, @location)
        @columns << Label.new(@id)
      end

      def next_index : Int32
        @children += 1
        @children - 1
      end
    end

    # Where a node's location row came from.
    PARSER_START_AND_END = 0
    # The parser gave no end, and the start is written as the end.
    PARSER_START_ONLY = 1
    # The parser gave no location. The row is the nearest ancestor's that
    # has one, or line 0 of the file for a root with none.
    INHERITED = 2
    # The next two are written by ExpansionWalker only, for expanded code.
    # The node is in text a macro generated. The row is where that macro
    # was expanded in the written code.
    EXPANSION_SITE = 3
    # The compiler pasted written code into an expansion and kept where it
    # was written. The row is that place, with the start as the end.
    PASTED_START_ONLY = 4
    # Added to one of the first three for a node of code read from a branch
    # of a `{% if %}` block (branches.cr): 5, 6 and 7. The location is the
    # parser's, as for 0, 1 and 2; the code is written, and whether it is
    # compiled is not known.
    IN_MACRO_BRANCH = 5
    # Added to 0 or 1 for a read of a local that the parser took for a call
    # with no receiver and no arguments, because the write that makes the
    # name a local is inside a `{% if %}` branch (branches.cr): 8 and 9.
    CALL_READ_AS_LOCAL = 8

    @depth = 0
    @branch = false
    # The row of each `{% if %}` block walked, by the node's object id, so
    # that a branch read afterwards can be stored under it.
    @blocks = {} of UInt64 => Row
    # The object ids of the nodes that take CALL_READ_AS_LOCAL.
    property locals_from_calls = Set(UInt64).new

    def initialize(@trap : Trap, @file : String)
    end

    def walk(root : Crystal::ASTNode) : Nil
      Ast.store(root, nil, self)
    end

    # Stores `root`, the code of one branch of `block`, as a child of the
    # block, and gives its label. Nil when the block was not walked.
    def walk_branch(root : Crystal::ASTNode, block : Crystal::MacroIf) : String?
      parent = @blocks[block.object_id]?
      return nil unless parent
      @branch = true
      Ast.store(root, parent, self)
    ensure
      @branch = false
    end

    def open(table : String, node : Crystal::ASTNode, parent : Row?) : Row
      @depth += 1
      if @depth > Ast::MAX_DEPTH
        raise Ast::TooDeep.new("the tree is more than #{Ast::MAX_DEPTH} nodes deep at a #{node.class}")
      end
      id = @trap.fresh
      location, origin = location_of(id, node, parent)
      if @branch
        origin += IN_MACRO_BRANCH
      elsif @locals_from_calls.includes?(node.object_id)
        origin += CALL_READ_AS_LOCAL
      end
      @trap.tuple("crystal_ast_node_location", Label.new(id), Label.new(location), origin)
      if parent
        @trap.tuple("crystal_ast_node_parent", Label.new(id), Label.new(parent.id), parent.next_index)
      end
      row = Row.new(id, table, location)
      @blocks[node.object_id] = row if node.is_a?(Crystal::MacroIf) && !@branch
      row
    end

    def close(row : Row) : String
      @trap.row("#{row.table}_def", row.columns)
      @depth -= 1
      row.id
    end

    # The label of the node's location row, and where the row came from.
    # `id` is the node's own label, for a walker that writes more about it.
    protected def location_of(id : String, node : Crystal::ASTNode, parent : Row?) : {String, Int32}
      if start = node.location
        fin = node.end_location
        last = fin || start
        label = CodeqlCr.location(@trap, @file, start.line_number, start.column_number,
          last.line_number, last.column_number)
        {label, fin ? PARSER_START_AND_END : PARSER_START_ONLY}
      elsif parent
        {parent.location, INHERITED}
      else
        {CodeqlCr.location(@trap, @file, 0, 0, 0, 0), INHERITED}
      end
    end

    def node_one(row : Row, name : String, value : Crystal::ASTNode) : Nil
      row.columns << Label.new(Ast.store(value, row, self))
    end

    def node_optional(row : Row, name : String, value : Crystal::ASTNode?) : Nil
      return unless value
      @trap.tuple("#{row.table}_#{name}", Label.new(row.id), Label.new(Ast.store(value, row, self)))
    end

    def node_list(row : Row, name : String, value : Array(T)?) : Nil forall T
      value.try &.each_with_index do |child, i|
        @trap.tuple("#{row.table}_#{name}", Label.new(row.id), i, Label.new(Ast.store(child, row, self)))
      end
    end

    def node_keyed(row : Row, name : String, value : Hash(Int32, T)?) : Nil forall T
      value.try &.each do |key, child|
        @trap.tuple("#{row.table}_#{name}", Label.new(row.id), key, Label.new(Ast.store(child, row, self)))
      end
    end

    def text_one(row : Row, name : String, value) : Nil
      row.columns << value.to_s
    end

    def text_optional(row : Row, name : String, value) : Nil
      return if value.nil?
      @trap.tuple("#{row.table}_#{name}", Label.new(row.id), value.to_s)
    end

    def text_list(row : Row, name : String, value : Array(T)?) : Nil forall T
      value.try &.each_with_index do |text, i|
        @trap.tuple("#{row.table}_#{name}", Label.new(row.id), i, text.to_s)
      end
    end

    def number_one(row : Row, name : String, value : Int32) : Nil
      row.columns << value
    end

    def number_optional(row : Row, name : String, value : Int32?) : Nil
      return unless value
      @trap.tuple("#{row.table}_#{name}", Label.new(row.id), value)
    end

    def flag_one(row : Row, name : String, value : Bool) : Nil
      row.columns << (value ? 1 : 0)
    end

    # A position has no end: the row starts and ends on the one character.
    def position_optional(row : Row, name : String, value : Crystal::Location?) : Nil
      return unless value
      @trap.tuple("#{row.table}_#{name}", Label.new(row.id), Label.new(position(row, value)))
    end

    protected def position(row : Row, value : Crystal::Location) : String
      CodeqlCr.location(@trap, @file, value.line_number, value.column_number,
        value.line_number, value.column_number)
    end
  end
end
