module PlantUML::Preproc
  # The expression language, as `tim/expression` reads it at `149874a`:
  # tokens (`TokenType.eatOneToken`), functions guessed from a name before
  # `(` (`TokenStack.guessFunctions`), a shunting-yard to reverse Polish
  # (`ShuntingYard`) and its evaluation (`ReversePolishInterpretor`).
  module Expr
    enum Kind
      QuotedString
      Operator
      OpenParenMath
      Comma
      CloseParenMath
      Number
      PlainText
      Spaces
      FunctionName
      OpenParenFunc
      CloseParenFunc
      Affectation
    end

    record Token, surface : String, kind : Kind

    # U+2052, the minus sign `eatOneToken` turns a `-` into when it
    # follows an operand, so that it subtracts rather than starting a
    # negative number.
    COMMERCIAL_MINUS = '⁒'

    # The operators, their precedence and display (`TokenOperator`).
    OPERATORS = {
      "*" => 97, "/" => 97, "+" => 96, COMMERCIAL_MINUS.to_s => 96,
      "<" => 94, ">" => 94, "<=" => 94, ">=" => 94, "==" => 93, "!=" => 93,
      "&&" => 89, "||" => 88,
    }

    def self.operator(c : Char, c2 : Char) : String?
      case c
      when '*', '/', '+', COMMERCIAL_MINUS then c.to_s
      when '<', '>'                        then c2 == '=' ? "#{c}=" : c.to_s
      when '='                             then c2 == '=' ? "==" : nil
      when '!'                             then c2 == '=' ? "!=" : nil
      when '&'                             then c2 == '&' ? "&&" : nil
      when '|'                             then c2 == '|' ? "||" : nil
      end
    end

    private def self.from_char(c : Char, c2 : Char) : Kind
      case
      when Preproc.quote?(c)                 then Kind::QuotedString
      when c == '='                          then Kind::Affectation
      when c == '('                          then Kind::OpenParenMath
      when c == ')'                          then Kind::CloseParenMath
      when c == ','                          then Kind::Comma
      when c.ascii_number?                   then Kind::Number
      when Preproc.space_char?(c)            then Kind::Spaces
      when c == '-' || !operator(c, c2).nil? then Kind::Operator
      else                                        Kind::PlainText
      end
    end

    private def self.plain_break?(c : Char, c2 : Char) : Bool
      k = from_char(c, c2)
      k.open_paren_math? || k.comma? || k.close_paren_math? || k.operator? || k.spaces? || k.affectation?
    end

    def self.subtraction?(last : Token?) : Bool
      return false unless last
      !(last.kind.operator? || last.kind.open_paren_math? || last.kind.comma? || last.kind.affectation?)
    end

    # One token, or nil at the end (or at `:` when `colon`).
    def self.eat_token(last : Token?, e : Eater, colon : Bool) : Token?
      c = e.peek
      return nil if c == '\0' || (colon && c == ':')
      c = COMMERCIAL_MINUS if c == '-' && subtraction?(last)
      op = operator(c, e.peek2)
      case
      when Preproc.quote?(c)
        Token.new(e.quoted, Kind::QuotedString)
      when op
        e.eat
        e.eat if op.size == 2
        Token.new(op, Kind::Operator)
      when c == '=' then Token.new(e.eat.to_s, Kind::Affectation)
      when c == '(' then Token.new(e.eat.to_s, Kind::OpenParenMath)
      when c == ')' then Token.new(e.eat.to_s, Kind::CloseParenMath)
      when c == ',' then Token.new(e.eat.to_s, Kind::Comma)
      when c.ascii_number? || c == '-'
        Token.new(e.number, Kind::Number)
      when Preproc.space_char?(c)
        Token.new(e.spaces, Kind::Spaces)
      else
        Token.new(String.build { |io| while e.peek != '\0' && !plain_break?(e.peek, e.peek2)
          io << e.eat
        end }, Kind::PlainText)
      end
    end

    # The tokens to the end of the line (`addIntoTokenStack`).
    def self.tokens(e : Eater, colon : Bool = false) : Array(Token)
      result = [] of Token
      last = nil
      while t = eat_token(last, e, colon)
        result << t
        last = t unless t.kind.spaces?
      end
      result
    end

    # `TokenStack.eatUntilCloseParenthesisOrComma(Eater)`.
    def self.tokens_to_comma(e : Eater) : Array(Token)
      result = [] of Token
      level = 0
      last = nil
      loop do
        e.skip_spaces
        c = e.peek
        raise Error.new("a preprocessor line it cannot read (until001)") if c == '\0'
        return result if level == 0 && (c == ',' || c == ')')
        t = eat_token(last, e, false) || raise Error.new("a preprocessor line it cannot read (until001)")
        level += 1 if t.kind.open_paren_math?
        level -= 1 if t.kind.close_paren_math?
        last = t unless t.kind.spaces?
        result << t
      end
    end

    # A name before a `(` becomes a function, the parenthesis carrying
    # its argument count (`guessFunctions`). The pairs are converted in
    # the order Java's `HashMap<Integer, Integer>` iterates them, and the
    # count reads the tokens as converted so far: `countFunctionArg` stops
    # at any converted `)` whatever its depth, so an inner call converted
    # before its outer one changes the outer one's count. That order is
    # the keys' buckets in a table of 16 that doubles past three quarters
    # full, insertion order within a bucket.
    def self.guess_functions(tokens : Array(Token)) : Array(Token)
      t = tokens.dup
      open = [] of Int32
      pairs = [] of {Int32, Int32}
      t.each_with_index do |tok, i|
        if tok.kind.open_paren_math?
          open << i
        elsif tok.kind.close_paren_math?
          o = open.pop? || raise Error.new("a preprocessor expression with an unbalanced parenthesis")
          pairs << {o, i}
        end
      end
      cap = 16
      while pairs.size > cap * 3 // 4
        cap *= 2
      end
      pairs.each_with_index.to_a.sort_by! { |(p, n)| {p[0] & (cap - 1), n} }.each do |((o, c), _)|
        next unless o > 0 && t[o - 1].kind.plain_text?
        t[o - 1] = Token.new(t[o - 1].surface, Kind::FunctionName)
        nb = count_args(t, o + 1)
        t[o] = Token.new(nb.to_s, Kind::OpenParenFunc)
        t[c] = Token.new(")", Kind::CloseParenFunc)
      end
      t
    end

    # `TokenStack.countFunctionArg` over the tokens from `from` to the end.
    private def self.count_args(t : Array(Token), from : Int32) : Int32
      at = ->(i : Int32) { t[i]? || raise Error.new("a preprocessor expression it cannot read (until002)") }
      k1 = at.call(from).kind
      return 0 if k1.close_paren_math? || k1.close_paren_func?
      n = 1
      i = from
      while i < t.size
        # `eatUntilCloseParenthesisOrComma(TokenIterator)`
        level = 0
        loop do
          k = at.call(i).kind
          break if (level == 0 && (k.comma? || k.close_paren_math?)) || k.close_paren_func?
          i += 1
          if k.open_paren_math? || k.open_paren_func?
            level += 1
          elsif k.close_paren_math?
            level -= 1
          end
        end
        k = at.call(i).kind
        i += 1
        return n if k.close_paren_math? || k.close_paren_func?
        raise Error.new("a preprocessor expression it cannot read (count13)") unless k.comma?
        n += 1
      end
      raise Error.new("a preprocessor expression it cannot read (count12)")
    end

    # A name that is not a variable reads as the string it spells, if it
    # looks like one (`ShuntingYard.isVariableName`).
    VARIABLE_NAME = /\A[a-zA-Z0-9.$_]+\z/

    # The value of `tokens`, spaces dropped, against `ctx`'s variables and
    # functions (`TokenStack.getResult`).
    def self.evaluate(tokens : Array(Token), ctx : Context, mem : Memory) : Value
      queue = shunt(guess_functions(tokens.reject(&.kind.spaces?)), ctx, mem)
      rpn(queue, ctx, mem)
    end

    private def self.operatorish?(t : Token) : Bool
      t.kind.operator? || t.kind.affectation?
    end

    private def self.precedence(t : Token) : Int32
      t.kind.affectation? ? OPERATORS["=="] : OPERATORS[t.surface]
    end

    private def self.shunt(tokens : Array(Token), ctx : Context, mem : Memory) : Array(Token | Value)
      out = [] of Token | Value
      stack = [] of Token
      tokens.each do |t|
        case t.kind
        when .number?, .quoted_string?
          out << t
        when .function_name?
          stack.push(t)
        when .plain_text?
          if v = ctx.variable(t.surface, mem)
            out << v
          else
            raise Error.new("a preprocessor expression with a syntax error about #{t.surface}") unless VARIABLE_NAME.matches?(t.surface)
            out << Token.new(t.surface, Kind::QuotedString)
          end
        when .operator?, .affectation?
          while (top = stack.last?) && (top.kind.function_name? || (operatorish?(top) && precedence(top) >= precedence(t)))
            out << stack.pop
          end
          stack.push(t)
        when .open_paren_func?, .open_paren_math?
          stack.push(t)
        when .close_paren_func?
          while (top = stack.last?) && !top.kind.open_paren_func?
            out << stack.pop
          end
          out << (stack.pop? || raise Error.new("a preprocessor expression with an unbalanced parenthesis"))
        when .close_paren_math?
          while (top = stack.last?) && !top.kind.open_paren_math?
            out << stack.pop
          end
          stack.pop? || raise Error.new("a preprocessor expression with an unbalanced parenthesis")
        when .comma?
          while (top = stack.last?) && !top.kind.open_paren_func?
            out << stack.pop
          end
        else
          raise Error.new("a preprocessor expression it cannot read (#{t.surface})")
        end
      end
      while t = stack.pop?
        out << t
      end
      out
    end

    private def self.rpn(queue : Array(Token | Value), ctx : Context, mem : Memory) : Value
      stack = [] of Value
      named = {} of String => Value
      i = 0
      while i < queue.size
        item = queue[i]
        i += 1
        if item.is_a?(Value)
          stack.push(item)
          next
        end
        case item.kind
        when .number?
          stack.push(Value.int(Expr.parse_int(item.surface)))
        when .quoted_string?
          stack.push(Value.str(item.surface))
        when .affectation?
          v2, v1 = pop(stack), pop(stack)
          named[v1.to_s] = v2
        when .operator?
          v2, v1 = pop(stack), pop(stack)
          stack.push(operate(item.surface, v1, v2))
        when .open_paren_func?
          nb = item.surface.to_i - named.size
          fname = queue[i]?
          raise Error.new("a preprocessor expression it cannot read (rpn43)") unless fname.is_a?(Token) && fname.kind.function_name?
          i += 1
          args = Array(Value).new(nb) { Value.int(0) }
          (nb - 1).downto(0) { |k| args[k] = pop(stack) }
          stack.push(ctx.call(fname.surface, args, named.dup, mem, expression: true))
          named.clear
        else
          raise Error.new("a preprocessor expression it cannot read (rpn41)")
        end
      end
      pop(stack)
    end

    private def self.pop(stack : Array(Value)) : Value
      stack.pop? || raise Error.new("a preprocessor expression it cannot read (an empty stack)")
    end

    def self.parse_int(s : String) : Int32
      s.to_i32? || raise Error.new("a preprocessor number out of range: #{s}")
    end

    def self.operate(op : String, a : Value, b : Value) : Value
      case op
      when "*"                   then a * b
      when "/"                   then a / b
      when "+"                   then a + b
      when COMMERCIAL_MINUS.to_s then a - b
      when "<"                   then Value.bool(a.compare(b) < 0)
      when ">"                   then Value.bool(a.compare(b) > 0)
      when "<="                  then Value.bool(a.compare(b) <= 0)
      when ">="                  then Value.bool(a.compare(b) >= 0)
      when "=="                  then Value.bool(a.compare(b) == 0)
      when "!="                  then Value.bool(a.compare(b) != 0)
      when "&&"                  then Value.bool(a.to_bool && b.to_bool)
      when "||"                  then Value.bool(a.to_bool || b.to_bool)
      else                            raise Error.new("a preprocessor operator #{op}")
      end
    end
  end
end
