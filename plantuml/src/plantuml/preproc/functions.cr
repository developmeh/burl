module PlantUML::Preproc
  # A function the preprocessor can call: a builtin, or one the diagram
  # declared (`TFunction`).
  abstract class Fn
    getter name : String
    getter nb_arg : Int32

    def initialize(@name, @nb_arg)
    end

    abstract def can_cover?(nb : Int32, named : Set(String)) : Bool
    abstract def call(ctx : Context, mem : Memory, args : Array(Value), named : Hash(String, Value)) : Value

    def procedure? : Bool
      false
    end

    def unquoted? : Bool
      false
    end

    def run(ctx : Context, mem : Memory, args : Array(Value), named : Hash(String, Value)) : Nil
      raise Error.new("a preprocessor call of a function as a procedure")
    end
  end

  # `!function` or `!procedure` (`TFunctionImpl`).
  class UserFunction < Fn
    record Arg, name : String, default : Value?

    getter args : Array(Arg)
    getter body = [] of Line
    getter? contains_return = false
    getter? unquoted : Bool

    def initialize(name, @args, @unquoted, @type : Symbol)
      super(name, @args.size)
    end

    def procedure? : Bool
      @type == :procedure
    end

    def return_function? : Bool
      @type == :return_function
    end

    def add_body(s : Line, k : Context::Kind) : Nil
      @body << s
      return unless k.return?
      @contains_return = true
      raise Error.new("a !procedure with a !return (A procedure cannot have !return directive)") if procedure?
    end

    def can_cover?(nb : Int32, named : Set(String)) : Bool
      return false unless named.all? { |n| @args.any?(&.name.==(n)) }
      return false if nb > @args.size
      needed = @args.count { |a| !named.includes?(a.name) && a.default.nil? }
      nb >= needed
    end

    # `getNewMemory`: each argument from its name, else the next
    # positional value, else its default.
    private def memory(mem : Memory, values : Array(Value), named : Hash(String, Value)) : Local
      bound = {} of String => Value
      i = 0
      @args.each do |a|
        v = if named.has_key?(a.name)
              named[a.name]
            elsif i < values.size
              i += 1
              values[i - 1]
            else
              a.default
            end
        bound[a.name] = v || raise Error.new("a preprocessor call missing an argument (#{@name} #{a.name})")
      end
      mem.fork(bound)
    end

    def call(ctx : Context, mem : Memory, args : Array(Value), named : Hash(String, Value)) : Value
      raise Error.new("a procedure called for a value (Illegal call here)") unless return_function?
      ctx.execute(memory(mem, args, named), @body, :return_function, true) ||
        raise Error.new("a !function that returned nothing (No return directive found in your function)")
    end

    def run(ctx : Context, mem : Memory, args : Array(Value), named : Hash(String, Value)) : Nil
      raise Error.new("a function called as a procedure") unless procedure?
      ctx.execute(memory(mem, args, named), @body, :procedure, false)
    end

    # `Eater.eatDeclareFunction`, from just after `function` or
    # `procedure`: the name, the arguments and their defaults (evaluated
    # now), and for a function a one-line `return` body.
    def self.declare(ctx : Context, mem : Memory, e : Eater, s : Line, unquoted : Bool, type : Symbol) : UserFunction
      name = e.varname
      e.skip_spaces
      raise Error.new("a !#{type == :procedure ? "procedure" : "function"} with no parenthesis (Missing opening parenthesis)") unless e.try('(')
      args = [] of Arg
      loop do
        e.skip_spaces
        c = e.peek
        if Preproc.name_start?(c)
          arg = e.varname
          e.skip_spaces
          default = nil
          if e.peek == '='
            e.eat
            default = Expr.evaluate(Expr.tokens_to_comma(e), ctx, mem)
          end
          args << Arg.new(arg, default)
        elsif c == ','
          e.expect(',')
        elsif c == ')'
          e.expect(')')
          break
        else
          raise Error.new("a preprocessor declaration it cannot read (Error in function definition)")
        end
      end
      e.skip_spaces
      fn = new(name, args, unquoted, type)
      if type == :return_function
        if e.peek == 'r'
          e.expect("return")
          e.skip_spaces
          fn.add_body(Line.new("!return " + e.rest, s.origin), Context::Kind::Return)
        elsif e.peek == '!'
          e.expect("!return")
          e.skip_spaces
          fn.add_body(Line.new("!return " + e.rest, s.origin), Context::Kind::Return)
        end
      end
      fn
    end
  end

  # The functions known, builtins and declared (`FunctionsSet`, read at
  # v1.2026.10). Each layer is kept as Java's `HashMap<TFunctionSignature,
  # TFunction>` keeps it, because `getFunctionSmart` takes the first
  # function in that map's iteration order that can cover a call:
  # C4_Sequence declares `Rel` with 8 and with 10 arguments, and
  # `Rel(a, b, "x")` fits both.
  #
  # Since upstream bd49ca55 the builtins sit in one shared, read-only
  # table (`StandardFunctions`), and a diagram's own functions in a table
  # of their own over it. A covering search walks the own table first, in
  # its order, sized by the own count alone, then the builtins. 1.2026.8
  # kept all of them in one table, so two overloads could come out in the
  # other order: `$zz`'s 2 and 3 argument procedures sit in buckets 2 and
  # 13 of 16 on their own and 77 and 114 of 128 beside the builtins, and
  # 1.2026.10 picks the 3 where 1.2026.8 picked the 2 (plan 1354 O1,
  # spec/fixtures/preproc/ovl-*).
  class Functions
    getter pending : UserFunction? = nil
    @own = Table.new
    @final = Set({String, Int32}).new

    # The builtins' table, built once and shared by every diagram.
    BASE = begin
      table = Table.new
      Builtins.each { |fn| table.add(fn) }
      table
    end

    # One `HashMap<TFunctionSignature, TFunction>`.
    class Table
      getter by_key = {} of {String, Int32} => Fn
      @seq = {} of {String, Int32} => Int32

      def add(fn : Fn) : Nil
        key = {fn.name, fn.nb_arg}
        @seq[key] = @seq.size unless @seq.has_key?(key)
        @by_key[key] = fn
      end

      # The bucket `HashMap` puts a signature in: `TFunctionSignature.hashCode`
      # (`31 * (31 + name.hashCode()) + nbArg`), spread as `h ^ (h >>> 16)`,
      # in a table of 16 doubled whenever the map grows past three quarters.
      private def bucket(key : {String, Int32}, cap : Int32) : Int32
        h = 31_i32 &* (31_i32 &+ Functions.java_hash(key[0])) &+ key[1]
        u = h.to_u32!
        ((u ^ (u >> 16)) & (cap - 1).to_u32).to_i32
      end

      # The map's iteration order: by bucket, insertion order within one.
      def java_order : Array(Fn)
        cap = 16
        while @by_key.size > cap * 3 // 4
          cap *= 2
        end
        @by_key.keys.sort_by! { |k| {bucket(k, cap), @seq[k]} }.map { |k| @by_key[k] }
      end
    end

    # Java's `String.hashCode`, over UTF-16 units, in 32-bit arithmetic.
    def self.java_hash(s : String) : Int32
      h = 0_i32
      s.to_utf16.each { |u| h = h &* 31 &+ u.to_i32 }
      h
    end

    # `getExact`: the own table, then the builtins.
    private def exact(key : {String, Int32}) : Fn?
      @own.by_key[key]? || BASE.by_key[key]?
    end

    def declare(fn : UserFunction, final : Bool) : Nil
      raise Error.new("a preprocessor declaration while another is open") if @pending
      key = {fn.name, fn.nb_arg}
      raise Error.new("a !final function declared again (This function is already defined)") if exact(key) && (final || @final.includes?(key))
      @final << key if final
      fn.body.empty? ? (@pending = fn) : @own.add(fn)
    end

    def end_pending : Nil
      fn = @pending || raise Error.new("an !end with no declaration open")
      @own.add(fn)
      @pending = nil
    end

    def exists?(name : String) : Bool
      {@own, BASE}.any? { |t| t.by_key.each_key.any? { |(n, _)| n == name } }
    end

    def unquoted?(name : String) : Bool
      {@own, BASE}.any? { |t| t.by_key.each_value.any? { |f| f.name == name && f.unquoted? } }
    end

    # `getFunctionSmart`: the exact name and count, else the first of that
    # name that can cover the call, in the own table's order, then in the
    # builtins' order less any signature the own table redefines.
    def find(name : String, nb : Int32, named : Set(String)) : Fn?
      if f = exact({name, nb})
        return f
      end
      covers = ->(g : Fn) { g.name == name && g.can_cover?(nb, named) }
      @own.java_order.find(&covers) ||
        BASE.java_order.find { |g| !@own.by_key.has_key?({g.name, g.nb_arg}) && covers.call(g) }
    end

    # The longest known `name(` at `pos`, without its `(`: the own table's
    # longest, and the builtins' only when the own table has none
    # (`getLonguestMatchStartingIn`).
    def longest_call(chars : Array(Char), pos : Int32) : String
      {@own, BASE}.each do |t|
        found = Memory.longest(t.by_key.each_key.map { |(n, _)| n + "(" }.to_a.uniq, chars, pos)
        return found.rchop("(") unless found.empty?
      end
      ""
    end
  end

  # One call in a plain line, from its name to its `)`
  # (`EaterFunctionCall`): unquoted functions read each argument as text,
  # the others as expressions; `name = value` passes by name.
  class Call
    getter values = [] of Value
    getter named = {} of String => Value

    def initialize(text : String, @unquoted : Bool)
      @e = Eater.new(text)
    end

    def position : Int32
      @e.i
    end

    def analyze(ctx : Context, mem : Memory) : Nil
      e = @e
      e.skip_until('(')
      e.expect('(')
      e.skip_spaces
      if e.peek == ')'
        e.expect(')')
        return
      end
      loop do
        e.skip_spaces
        if @unquoted
          if e.affectation?
            name = e.varname
            e.skip_spaces
            e.expect('=')
            e.skip_spaces
            @named[name] = Value.str(ctx.apply(mem, e.optional_quoted) || raise Error.new("a procedure call inside an unquoted argument (Fatal parsing error)"))
          else
            @values << Value.str(ctx.apply(mem, e.optional_quoted) || raise Error.new("a procedure call inside an unquoted argument (Fatal parsing error)"))
          end
        elsif e.affectation?
          name = e.varname
          e.skip_spaces
          e.expect('=')
          e.skip_spaces
          @named[name] = Expr.evaluate(Expr.tokens_to_comma(e), ctx, mem)
        else
          @values << Expr.evaluate(Expr.tokens_to_comma(e), ctx, mem)
        end
        e.skip_spaces
        c = e.more? ? e.eat : '\0'
        next if c == ','
        break if c == ')'
        raise Error.new(@unquoted ? "an expression passed to an unquoted function (unquoted function/procedure cannot use expression.)" : "a preprocessor call it cannot read (call001)")
      end
    end
  end
end
