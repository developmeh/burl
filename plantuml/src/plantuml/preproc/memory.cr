module PlantUML::Preproc
  # Variables, and the `!if`, `!while` and `!foreach` stacks, as
  # `TMemoryGlobal`, `TMemoryLocal` and `ExecutionContexts` keep them at
  # `149874a`. A function's call gets a local memory over the one global
  # memory, holding its arguments.
  abstract class Memory
    # `ExecutionContextIf`: whether this branch draws, and whether some
    # branch of the `!if` already did (`hasBeenBurn`).
    class If
      property? on : Bool
      property? burnt : Bool

      def initialize(@on : Bool)
        @burnt = @on
      end
    end

    class While
      getter tokens : Array(Expr::Token)
      getter position : Int32
      property? skip = false

      def initialize(@tokens, @position)
      end
    end

    class Foreach
      getter name : String
      getter items : Array(String)
      getter position : Int32
      property index = 0
      property? skip = false

      def initialize(@name, @items, @position)
      end
    end

    getter ifs = [] of If
    getter whiles = [] of While
    getter foreachs = [] of Foreach

    def all_ifs_on? : Bool
      @ifs.all?(&.on?)
    end

    abstract def get(name : String) : Value?
    abstract def put(name : String, value : Value, scope : Symbol?) : Nil
    abstract def empty? : Bool
    # The longest variable name at `pos` in `s`, or "" (`variablesNames3`).
    abstract def longest_name(s : Array(Char), pos : Int32) : String
    abstract def global : Global

    def fork(args : Hash(String, Value)) : Local
      Local.new(global, args)
    end

    # A trie over names, as `TrieImpl.getLonguestMatchStartingIn` reads it:
    # the longest name that starts at `pos`.
    def self.longest(names : Enumerable(String), s : Array(Char), pos : Int32) : String
      best = ""
      names.each do |n|
        next unless n.size > best.size && pos + n.size <= s.size
        best = n if n.each_char.with_index.all? { |c, k| s[pos + k] == c }
      end
      best
    end
  end

  class Global < Memory
    @vars = {} of String => Value

    def get(name : String) : Value?
      @vars[name]?
    end

    def put(name : String, value : Value, scope : Symbol?) : Nil
      raise Error.new("a preprocessor !local outside a function (Cannot use local variable here)") if scope == :local
      @vars[name] = value
    end

    def empty? : Bool
      @vars.empty?
    end

    def longest_name(s : Array(Char), pos : Int32) : String
      Memory.longest(@vars.keys, s, pos)
    end

    def global : Global
      self
    end
  end

  class Local < Memory
    @local = {} of String => Value

    def initialize(@global : Global, args : Hash(String, Value))
      @overridden = args.dup
    end

    getter global : Global

    def get(name : String) : Value?
      @overridden[name]? || @global.get(name) || @local[name]?
    end

    def put(name : String, value : Value, scope : Symbol?) : Nil
      if scope == :global
        @global.put(name, value, scope)
      elsif scope == :local || @overridden.has_key?(name)
        @overridden[name] = value
      elsif @global.get(name)
        @global.put(name, value, scope)
      else
        @local[name] = value
      end
    end

    def empty? : Bool
      @global.empty? && @local.empty? && @overridden.empty?
    end

    # The longest of the three, global first on a tie, then the
    # arguments, then the locals.
    def longest_name(s : Array(Char), pos : Int32) : String
      s1 = @global.longest_name(s, pos)
      s2 = Memory.longest(@overridden.keys, s, pos)
      s3 = Memory.longest(@local.keys, s, pos)
      return s1 if s1.size >= s2.size && s1.size >= s3.size
      return s2 if s2.size >= s3.size && s2.size >= s1.size
      s3
    end
  end
end
