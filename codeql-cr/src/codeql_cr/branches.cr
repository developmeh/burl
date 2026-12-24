require "compiler/crystal/syntax"

module CodeqlCr
  # Reads the branches of `{% if %}` blocks as code (plan 2818).
  #
  # The parser keeps a branch as text, because which branch is compiled is
  # decided later, by flags and constants this extractor does not know.
  # Here every branch is read: its text is parsed on its own, at the lines
  # it is written on, and stored under its block. Nothing is evaluated, so
  # a branch that is never compiled is read like one that is.
  #
  # A branch is read when it is text alone, or text around other
  # `{% if %}` blocks (each of those is read by itself, and is blank
  # here). It is left as text when it holds `{{ }}`, a `%var`, a
  # `{% for %}` or `{% verbatim %}`, or does not parse alone: half an
  # expression, or a `when` of a `case` around the block. A block inside a
  # `macro` definition, a `{% for %}` or a `{% verbatim %}` is not looked
  # at: its text is a template, not code.
  module Branches
    # One branch that was read. `index` is 0 for the first branch and 1 for
    # the `else`; `condition` is the block's condition as written, with
    # `not (...)` around it for the branch taken when it does not hold.
    # `root` is nil for a branch with no code in it.
    record Read, block : Crystal::MacroIf, index : Int32, condition : String, root : Crystal::ASTNode?

    # What reading a file's blocks gave: the branches read, and the blocks
    # with a branch that was left as text.
    class Result
      getter read = [] of Read
      getter unread = Set(UInt64).new
      # The reads of a local that the parser had taken for calls
      # (`CallsToLocals`), by object id.
      getter locals_from_calls = Set(UInt64).new

      # Whether `block` and every block inside it were read whole.
      def whole?(block : Crystal::MacroIf) : Bool
        finder = Finder.new(block)
        block.accept(finder)
        finder.found.none? { |inner, _| @unread.includes?(inner.object_id) }
      end
    end

    # Finds the blocks to read, each with the method it is in, or the
    # file's root for one outside any method.
    class Finder < Crystal::Visitor
      getter found = [] of {Crystal::MacroIf, Crystal::ASTNode}
      @containers : Array(Crystal::ASTNode)

      def initialize(root : Crystal::ASTNode)
        @containers = [root] of Crystal::ASTNode
      end

      def visit(node : Crystal::Def) : Bool
        @containers << node
        true
      end

      def end_visit(node : Crystal::Def) : Nil
        @containers.pop
      end

      def visit(node : Crystal::MacroIf) : Bool
        @found << {node, @containers.last}
        true
      end

      def visit(node : Crystal::Macro | Crystal::MacroFor | Crystal::MacroVerbatim) : Bool
        false
      end

      def visit(node : Crystal::ASTNode) : Bool
        true
      end
    end

    # The names the parser took for locals in a method, or outside any
    # method: a branch read alone must take the same names for locals, or
    # it reads `name` as a call.
    class Names < Crystal::Visitor
      getter names = Set(String).new

      def initialize(@container : Crystal::ASTNode)
      end

      def visit(node : Crystal::Var) : Bool
        @names << node.name
        false
      end

      def visit(node : Crystal::Arg) : Bool
        @names << node.name
        true
      end

      def visit(node : Crystal::Def) : Bool
        node.same?(@container)
      end

      def visit(node : Crystal::Macro) : Bool
        false
      end

      def visit(node : Crystal::ASTNode) : Bool
        true
      end
    end

    # The locals a branch's code gives a value: after the block, the code
    # around it reads them, and the parser, which saw only text there,
    # took those reads for calls.
    class Assigned < Crystal::Visitor
      getter names = Set(String).new

      def visit(node : Crystal::Assign) : Bool
        target = node.target
        @names << target.name if target.is_a?(Crystal::Var)
        true
      end

      def visit(node : Crystal::OpAssign) : Bool
        target = node.target
        @names << target.name if target.is_a?(Crystal::Var)
        true
      end

      def visit(node : Crystal::MultiAssign) : Bool
        node.targets.each { |target| @names << target.name if target.is_a?(Crystal::Var) }
        true
      end

      def visit(node : Crystal::Def | Crystal::Macro) : Bool
        false
      end

      def visit(node : Crystal::ASTNode) : Bool
        true
      end
    end

    # Turns a call into a read of a local, where the compiler would: a
    # name with no receiver, no arguments, no block and no parentheses,
    # written after a block one of whose branches gives that name a value.
    class CallsToLocals < Crystal::Transformer
      def initialize(@names : Set(String), @after : Crystal::Location, @made : Set(UInt64))
      end

      def transform(node : Crystal::Call) : Crystal::ASTNode
        if local?(node)
          read = Crystal::Var.new(node.name).at(node)
          @made << read.object_id
          read
        else
          super
        end
      end

      # The written code keeps its shape: the compiler's transformer would
      # join a list of expressions into the list around it, and give a list
      # of one as that one.
      def transform(node : Crystal::Expressions) : Crystal::ASTNode
        node.expressions.map! { |exp| exp.transform(self).as(Crystal::ASTNode) }
        node
      end

      def transform(node : Crystal::Def) : Crystal::ASTNode
        node
      end

      def transform(node : Crystal::Macro) : Crystal::ASTNode
        node
      end

      private def local?(node : Crystal::Call) : Bool
        return false unless @names.includes?(node.name)
        return false if node.obj || node.block || node.block_arg || node.named_args
        return false if node.has_parentheses? || !node.args.empty?
        at = node.location
        return false unless at
        at.line_number > @after.line_number ||
          (at.line_number == @after.line_number && at.column_number > @after.column_number)
      end
    end

    # The text of a branch at the lines and columns it is written on, or
    # nil for a branch that is not read. A nested block's place is blank.
    def self.text(branch : Crystal::ASTNode) : String?
      pieces =
        case branch
        when Crystal::MacroLiteral then [branch] of Crystal::ASTNode
        when Crystal::Expressions  then branch.expressions
        when Crystal::Nop          then [] of Crystal::ASTNode
        when Crystal::MacroIf      then [branch] of Crystal::ASTNode
        else                            return nil
        end
      line = 1
      column = 1
      text = String::Builder.new
      pieces.each do |piece|
        case piece
        when Crystal::MacroLiteral
          start = piece.location
          return nil unless start
          return nil if start.line_number < line
          while line < start.line_number
            text << '\n'
            line += 1
            column = 1
          end
          while column < start.column_number
            text << ' '
            column += 1
          end
          text << piece.value
          piece.value.each_char do |char|
            if char == '\n'
              line += 1
              column = 1
            else
              column += 1
            end
          end
        when Crystal::MacroIf
          # Read by itself.
        else
          return nil
        end
      end
      text.to_s
    end

    # Parses a branch's text. Gives `{true, node}` for code, `{true, nil}`
    # for a branch with none, and `{false, nil}` for text that does not
    # parse alone.
    def self.parse(text : String, path : String, locals : Set(String)) : {Bool, Crystal::ASTNode?}
      nothing : Crystal::ASTNode? = nil
      return {true, nothing} if text.blank?
      parser = Crystal::Parser.new(text, var_scopes: [locals.dup])
      parser.filename = path
      node = parser.parse
      code : Crystal::ASTNode? = node.is_a?(Crystal::Nop) ? nil : node
      {true, code}
    rescue Crystal::SyntaxException
      {false, nothing}
    end

    # The condition of a block as a report shows it.
    def self.condition(block : Crystal::MacroIf, index : Int32) : String
      written = block.cond.to_s
      index == 0 ? written : "not (#{written})"
    end

    private def self.read_into(result : Result, found : Array({Crystal::MacroIf, Crystal::ASTNode}), path : String,
                               locals : Hash(UInt64, Set(String))) : Nil
      result.read.clear
      result.unread.clear
      found.each do |block, container|
        {block.then, block.else}.each_with_index do |branch, index|
          written = text(branch)
          ok, root = written ? parse(written, path, locals[container.object_id]) : {false, nil.as(Crystal::ASTNode?)}
          if ok
            result.read << Read.new(block, index, condition(block, index), root)
          else
            result.unread << block.object_id
          end
        end
      end
    end

    # Reads every block of `root`. It also changes `root`: a call that is a
    # read of a local some branch gives a value becomes that read
    # (`CallsToLocals`), so call this before the tree is walked. Gives the
    # tree back, since the root itself can be such a call.
    def self.read(root : Crystal::ASTNode, path : String) : {Crystal::ASTNode, Result}
      result = Result.new
      finder = Finder.new(root)
      root.accept(finder)
      found = finder.found
      return {root, result} if found.empty?

      locals = {} of UInt64 => Set(String)
      found.each do |_, container|
        locals[container.object_id] ||= begin
          names = Names.new(container)
          container.accept(names)
          names.names
        end
      end
      read_into(result, found, path, locals)

      # The locals the branches give a value, by the method they are in.
      # With any, the code after their block is read again with them, and
      # so are the branches, since a later branch can read them too.
      given = {} of UInt64 => {Set(String), Crystal::Location}
      result.read.each do |branch|
        code = branch.root
        at = branch.block.location
        next unless code && at
        assigned = Assigned.new
        code.accept(assigned)
        next if assigned.names.empty?
        container = found.find! { |block, _| block.same?(branch.block) }[1]
        names, first = given[container.object_id]? || {Set(String).new, at}
        names.concat(assigned.names)
        given[container.object_id] = {names, first}
      end
      return {root, result} if given.empty?

      found.map { |_, container| container }.uniq!(&.object_id).each do |container|
        names, first = given[container.object_id]? || next
        locals[container.object_id].concat(names)
        calls = CallsToLocals.new(names, first, result.locals_from_calls)
        if container.is_a?(Crystal::Def)
          container.body = container.body.transform(calls)
        else
          root = root.transform(calls)
        end
      end
      read_into(result, found, path, locals)
      {root, result}
    end
  end
end
