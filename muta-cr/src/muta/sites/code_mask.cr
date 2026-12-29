require "compiler/crystal/syntax"

module Muta
  module Sites
    # A source file the compiler's parser refuses, or one whose live macro
    # branches do not parse once their controls are removed. Listing no
    # sites for it would read as a smaller tree, so the caller stops.
    class Unparsable < Exception; end

    # The macro flags a build compiles with: `set` are true, `unset` are
    # false, and any other flag is unknown.
    record Flags, set : Array(String) = [] of String, unset : Array(String) = [] of String

    # Decides a `{% if %}` condition from the configured flags, in three
    # values: true, false, or nil when the flags do not decide it. Only
    # `flag?(:name)`, `!`, `&&`, `||`, parentheses and `true`/`false` are
    # read. Anything else, such as `env(...)` or a version comparison, is
    # unknown, and both of its branches are code.
    module MacroCondition
      def self.eval(node : Crystal::ASTNode, flags : Flags) : Bool?
        case node
        when Crystal::BoolLiteral
          node.value
        when Crystal::Not
          v = eval(node.exp, flags)
          v.nil? ? nil : !v
        when Crystal::And
          l = eval(node.left, flags)
          r = eval(node.right, flags)
          return false if l == false || r == false
          return true if l == true && r == true
          nil
        when Crystal::Or
          l = eval(node.left, flags)
          r = eval(node.right, flags)
          return true if l == true || r == true
          return false if l == false && r == false
          nil
        when Crystal::Expressions
          node.expressions.size == 1 ? eval(node.expressions[0], flags) : nil
        when Crystal::Call
          flag_value(node, flags)
        else
          nil
        end
      end

      private def self.flag_value(call : Crystal::Call, flags : Flags) : Bool?
        return nil unless call.name == "flag?" && call.obj.nil? && call.args.size == 1
        name = case arg = call.args[0]
               when Crystal::SymbolLiteral then arg.value
               when Crystal::StringLiteral then arg.value
               else                             return nil
               end
        return true if flags.set.includes?(name)
        return false if flags.unset.includes?(name)
        nil
      end
    end

    # The compiler's parser, recording the byte range of every token it
    # takes as code. The parser drives the lexer with the context only it
    # has: whether a `/` starts a regex or divides, whether `%` starts a
    # literal, where a heredoc's body begins. So the tokens recorded are
    # the compiler's own reading of the file, not a second tokenizer's.
    #
    # The contents of strings, chars, regexes, percent literals, heredocs
    # and comments never reach `next_token` as code: string pieces come
    # from `next_string_token`, comments are skipped inside `next_token`
    # and end at the NEWLINE token, which is not code.
    class Recorder < Crystal::Parser
      # Token kinds whose bytes are not code. A string's opening delimiter
      # is the only part of the literal `next_token` returns, and a char
      # literal is a whole token.
      NOT_CODE = [
        Crystal::Token::Kind::SPACE, Crystal::Token::Kind::NEWLINE,
        Crystal::Token::Kind::EOF, Crystal::Token::Kind::DELIMITER_START,
        Crystal::Token::Kind::CHAR, Crystal::Token::Kind::STRING_ARRAY_START,
        Crystal::Token::Kind::SYMBOL_ARRAY_START, Crystal::Token::Kind::COMMENT,
      ]

      getter code = [] of {Int32, Int32}

      def next_token
        start = current_pos
        token = super
        unless NOT_CODE.includes?(token.type) || quoted_symbol?(token, start)
          @code << {start, current_pos}
        end
        token
      end

      # The parser backtracks by moving the reader back (`lookahead`, and
      # splitting `-1` into `-` and `1`). Tokens read past the new position
      # were speculative and are dropped, so what remains is the stream the
      # parse kept.
      def current_pos=(pos)
        super
        while (last = @code.last?) && last[0] >= pos
          @code.pop
        end
        if (last = @code.last?) && last[1] > pos
          @code[-1] = {last[0], pos}
        end
        pos
      end

      # `:"a b"` is a symbol whose name is a string's contents.
      private def quoted_symbol?(token, start) : Bool
        token.type.symbol? && string.byte_at?(start + 1) == '"'.ord
      end
    end

    # Which bytes of a source file are code that a build with the given
    # flags compiles. Every other byte is a space in `mask`, so a column in
    # a masked line is the same column in the raw line, and a site found
    # in the mask can never sit inside a literal: an edit inside a literal
    # always compiles, and would read as a survivor.
    #
    # Macro control (`{% if %}`, `{% for %}`) at the top level or inside a
    # def is parsed by the compiler as raw text with the control around
    # it. So the branches are read in a second pass: a branch the flags
    # rule out is dead, and the live ones are parsed as code once every
    # control is blanked and each `{{ ... }}` is replaced by a name of the
    # same length. The bodies of `macro` definitions are not code here:
    # they are compiled only where the macro is called.
    class CodeMask
      getter lines : Array(String)
      getter masks : Array(String)

      def initialize(@lines, @masks)
      end

      def self.build(source : String, flags : Flags = Flags.new, path : String = "<source>") : CodeMask
        index = LineIndex.new(source)
        first = parse(source, path)
        code = first[:code]
        walk = MacroWalk.new(index, flags, path)
        first[:ast].accept(walk)

        if walk.macros?
          projected = walk.project(source)
          code = code + parse(projected, path, "with its live macro branches")[:code]
        end

        is_code = Bytes.new(source.bytesize, 0_u8)
        code.each { |(a, b)| (a...b).each { |i| is_code[i] = 1_u8 } }
        walk.dead.each { |(a, b)| (a...b).each { |i| is_code[i] = 0_u8 } }

        masked = Bytes.new(source.bytesize)
        source.to_slice.each_with_index do |byte, i|
          masked[i] = (byte == '\n'.ord || is_code[i] == 1) ? byte : ' '.ord.to_u8
        end
        new(split_lines(source), split_lines(String.new(masked)))
      end

      # The first and last line of each `macro` definition in `source`,
      # nested ones included. Sites are not listed inside them, so this
      # is how a caller names what that leaves out.
      def self.macro_bodies(source : String, path : String = "<source>") : Array({Int32, Int32})
        finder = MacroBodies.new
        parse(source, path)[:ast].accept(finder)
        finder.ranges
      end

      private def self.parse(text : String, path : String, what : String = "")
        parser = Recorder.new(text)
        parser.filename = path
        ast = parser.parse
        {ast: ast, code: parser.code}
      rescue ex : Crystal::SyntaxException
        where = what.empty? ? "" : " #{what}"
        raise Unparsable.new("#{path}#{where}: the compiler's parser refuses it: #{ex.message}")
      end

      # Lines as `grep -n ''` gives them: a final newline ends the last
      # line rather than starting an empty one.
      private def self.split_lines(text : String) : Array(String)
        parts = text.split('\n')
        parts.pop if parts.size > 1 && parts.last.empty?
        parts
      end
    end

    class MacroBodies < Crystal::Visitor
      getter ranges = [] of {Int32, Int32}

      def visit(node : Crystal::Macro)
        first = node.location.try(&.line_number)
        last = node.end_location.try(&.line_number)
        @ranges << {first, last} if first && last
        false
      end

      def visit(node : Crystal::ASTNode)
        true
      end
    end

    # Byte offsets of a location the parser gives as line and column.
    # Columns count characters, so a line with a multibyte character
    # before the column is converted through its characters.
    struct LineIndex
      @starts : Array(Int32)

      def initialize(@source : String)
        @starts = [0]
        @source.each_byte.with_index { |b, i| @starts << i + 1 if b == '\n'.ord }
      end

      def offset(line : Int32, column : Int32) : Int32
        start = @starts[line - 1]
        return start if column <= 1
        stop = line < @starts.size ? @starts[line] - 1 : @source.bytesize
        text = @source.byte_slice(start, stop - start)
        start + (text.char_index_to_byte_index(column - 1) || text.bytesize)
      end

      # The offset just past the character a location names.
      def after(line : Int32, column : Int32) : Int32
        at = offset(line, column)
        char = @source.byte_slice(at, 4).each_char.first?
        at + (char ? char.bytesize : 1)
      end
    end

    # Walks a parsed file for macro control outside `macro` definitions,
    # and records which raw text is a live branch, which is dead, and where
    # each control sits.
    #
    # A branch's raw text comes back as `MacroLiteral` pieces, and a
    # piece's location cannot be trusted: a comment inside a branch is a
    # piece located on the line after it (Crystal 1.21.0). So each piece is
    # placed by its text, at or after the end of the piece before it, and
    # a piece that cannot be placed refuses the file.
    class MacroWalk < Crystal::Visitor
      getter dead = [] of {Int32, Int32}
      @live = [] of {Int32, Int32}
      @names = [] of {Int32, Int32}
      @outer = [] of {Int32, Int32}
      @placed = [] of {Int32, Int32}
      @cursor = 0

      def initialize(@index : LineIndex, @flags : Flags, @path : String = "<source>")
      end

      def macros? : Bool
        !@outer.empty?
      end

      def visit(node : Crystal::Macro)
        false
      end

      def visit(node : Crystal::MacroIf | Crystal::MacroFor | Crystal::MacroVerbatim | Crystal::MacroExpression)
        range = extent(node)
        @outer << range
        walk(node, true)
        false
      end

      def visit(node : Crystal::ASTNode)
        true
      end

      # The source with every control blanked, the dead branches blanked,
      # each live `{{ ... }}` replaced by a name, and the live branches'
      # text left where it was. Newlines stay, so lines keep their numbers.
      #
      # The name of an expression over several lines is on its first line
      # only. Each of its newlines gets a `\` before it, so what follows the
      # last line (`.size`, `+ b`) still goes on from the name.
      def project(source : String) : String
        bytes = source.to_slice.dup
        @outer.each { |(a, b)| (a...b).each { |i| bytes[i] = ' '.ord.to_u8 unless bytes[i] == '\n'.ord } }
        @live.each { |(a, b)| (a...b).each { |i| bytes[i] = source.to_slice[i] } }
        @names.each { |(a, b)| name(bytes, a, b) }
        String.new(bytes)
      end

      private def name(bytes : Bytes, from : Int32, to : Int32) : Nil
        first = true
        (from...to).each do |i|
          if bytes[i] == '\n'.ord
            first = false
          elsif i + 1 < to && bytes[i + 1] == '\n'.ord
            bytes[i] = '\\'.ord.to_u8
          elsif first
            bytes[i] = (i == from ? 'x' : '_').ord.to_u8
          end
        end
      end

      private def walk(node : Crystal::ASTNode, live : Bool) : Nil
        case node
        when Crystal::MacroLiteral
          range = place(node)
          @live << range if live
        when Crystal::MacroExpression
          range = extent(node)
          @placed << range
          @cursor = range[1]
          @names << range if live
        when Crystal::MacroIf
          range = extent(node)
          @cursor = range[0]
          v = MacroCondition.eval(node.cond, @flags)
          when_true = {node.then, live && v != false}
          when_false = {node.else, live && v != true}
          # An `unless` keeps its first branch in `else`.
          order = node.is_unless? ? [when_false, when_true] : [when_true, when_false]
          order.each { |(body, on)| branch(body, on) }
          @placed << range
          @cursor = range[1]
        when Crystal::MacroFor
          range = extent(node)
          @cursor = range[0]
          branch(node.body, live)
          @placed << range
          @cursor = range[1]
        when Crystal::MacroVerbatim
          range = extent(node)
          @cursor = range[0]
          branch(node.exp, live)
          @placed << range
          @cursor = range[1]
        when Crystal::Expressions
          node.expressions.each { |e| walk(e, live) }
        end
      end

      # A dead branch is dead from its first piece to the end of its last,
      # so a control nested inside it is dead with it.
      private def branch(body : Crystal::ASTNode, live : Bool) : Nil
        mark = @placed.size
        walk(body, live)
        return if live
        inside = @placed[mark..]
        return if inside.empty?
        @dead << {inside.min_of(&.[0]), inside.max_of(&.[1])}
      end

      private def place(node : Crystal::MacroLiteral) : {Int32, Int32}
        text = node.value
        range = if text.empty?
                  {@cursor, @cursor}
                elsif (loc = node.location) && (at = @index.offset(loc.line_number, loc.column_number)) >= @cursor && @index.text_at?(at, text)
                  {at, at + text.bytesize}
                elsif at = @index.find(text, @cursor)
                  {at, at + text.bytesize}
                else
                  raise Unparsable.new("#{@path}: a macro branch's text #{text[0, 40].inspect} is not in the file after byte #{@cursor}")
                end
        @placed << range
        @cursor = range[1]
        range
      end

      # From the `{%` or `{{` that opens a node to the end of its closing
      # `%}` or `}}`. `{% for %}` carries no location of its own, so it
      # starts at the `{%` before its first variable.
      private def extent(node : Crystal::ASTNode) : {Int32, Int32}
        stop = node.end_location
        start = if loc = node.location
                  @index.offset(loc.line_number, loc.column_number)
                elsif node.is_a?(Crystal::MacroFor) && (var = node.vars.first?.try(&.location))
                  @index.rfind("{%", @index.offset(var.line_number, var.column_number))
                end
        unless stop && start
          raise Unparsable.new("#{@path}: the parser gave a #{node.class.name} no location")
        end
        {start, @index.after(stop.line_number, stop.column_number)}
      end
    end

    struct LineIndex
      def text_at?(at : Int32, text : String) : Bool
        @source.to_slice[at, Math.min(text.bytesize, @source.bytesize - at)] == text.to_slice
      end

      def find(text : String, from : Int32) : Int32?
        @source.byte_index(text, from)
      end

      def rfind(needle : String, before : Int32) : Int32?
        hay = @source.to_slice
        pat = needle.to_slice
        (before - pat.size).downto(0) do |i|
          return i if hay[i, pat.size] == pat
        end
        nil
      end
    end
  end
end
