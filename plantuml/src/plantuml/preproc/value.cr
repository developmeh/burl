module PlantUML::Preproc
  # A value of the preprocessor's expression language, as 1.2026.8 keeps
  # one (`tim/expression/TValue.java` at `149874a`): a 32-bit integer, a
  # string, or a JSON value. The subset C4 uses needs JSON only as the
  # array `%splitstr` returns for `!foreach` to walk (09 S12, T152), so
  # that is all `Json` holds: an array of strings.
  struct Value
    getter int : Int32
    getter string : String?
    getter array : Array(String)?

    def initialize(@int : Int32 = 0, @string : String? = nil, @array : Array(String)? = nil)
    end

    def self.int(v : Int32) : Value
      new(int: v)
    end

    def self.bool(b : Bool) : Value
      new(int: b ? 1 : 0)
    end

    def self.str(s : String) : Value
      new(string: s)
    end

    def self.array(a : Array(String)) : Value
      new(array: a)
    end

    def number? : Bool
      @string.nil? && @array.nil?
    end

    def string? : Bool
      !@string.nil?
    end

    def json? : Bool
      !@array.nil?
    end

    # As Java prints it: a string as itself, a number in decimal, and the
    # array as JSON (`["a","b"]`), which `!foreach` never prints.
    def to_s(io : IO) : Nil
      if a = @array
        io << '[' << a.join(',') { |e| e.to_json } << ']'
      elsif s = @string
        io << s
      else
        io << @int
      end
    end

    def to_bool : Bool
      number? ? @int != 0 : !to_s.empty?
    end

    # `+` adds two numbers and otherwise concatenates; `-` does the same
    # (a string minus a string is their concatenation, as in Java);
    # `*` and `/` on strings write the operator between them.
    def +(other : Value) : Value
      number? && other.number? ? Value.int(@int &+ other.int) : Value.str(to_s + other.to_s)
    end

    def -(other : Value) : Value
      number? && other.number? ? Value.int(@int &- other.int) : Value.str(to_s + other.to_s)
    end

    def *(other : Value) : Value
      number? && other.number? ? Value.int(@int &* other.int) : Value.str("#{self}*#{other}")
    end

    def /(other : Value) : Value
      return Value.str("#{self}/#{other}") unless number? && other.number?
      raise Error.new("division by zero in the preprocessor") if other.int == 0
      Value.int(@int.tdiv(other.int))
    end

    # Java's `String.compareTo`: UTF-16 code units, lexicographically.
    def compare(o : Value) : Int32
      return @int <=> o.int if number? && o.number?
      Value.compare16(to_s, o.to_s)
    end

    def self.compare16(a : String, b : String) : Int32
      x, y = a.to_utf16, b.to_utf16
      (0...{x.size, y.size}.min).each { |i| return x[i].to_i32 - y[i].to_i32 unless x[i] == y[i] }
      x.size - y.size
    end
  end

  # A line the preprocessor cannot expand as 1.2026.8 would: a form
  # outside the subset, or one of the oracle's own preprocessor errors.
  # `construct` is what the refusal names, and `line` the diagram's source
  # line it is charged to, once `Preproc.expand` knows it.
  class Error < Exception
    getter construct : String
    property line : Int32? = nil

    def initialize(@construct : String)
      super(@construct)
    end
  end
end
