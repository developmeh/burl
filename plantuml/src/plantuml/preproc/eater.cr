module PlantUML::Preproc
  # A cursor over one line, as `tim/Eater.java` reads one at `149874a`.
  # Lines are indexed by character; the subset never meets a character
  # outside the BMP, where Java would count two (09 S12).
  class Eater
    getter line : String
    getter i : Int32 = 0

    def initialize(@line : String)
      @chars = @line.chars
    end

    def size : Int32
      @chars.size
    end

    def peek : Char
      @i < @chars.size ? @chars[@i] : '\0'
    end

    def peek2 : Char
      @i + 1 < @chars.size ? @chars[@i + 1] : '\0'
    end

    def eat : Char
      c = @chars[@i]
      @i += 1
      c
    end

    def more? : Bool
      @i < @chars.size
    end

    def rest : String
      s = @chars[@i..].join
      @i = @chars.size
      s
    end

    def skip_spaces : Nil
      while @i < @chars.size && Preproc.whitespace?(@chars[@i])
        @i += 1
      end
    end

    def skip_until(c : Char) : Nil
      while @i < @chars.size && @chars[@i] != c
        @i += 1
      end
    end

    def expect(c : Char) : Nil
      raise Error.new("a preprocessor line it cannot read (a001)") unless @i < @chars.size && @chars[@i] == c
      @i += 1
    end

    def expect(s : String) : Nil
      s.each_char { |c| expect(c) }
    end

    def try(c : Char) : Bool
      return false unless @i < @chars.size && @chars[@i] == c
      @i += 1
      true
    end

    def quoted : String
      q = peek
      raise Error.new("a preprocessor line it cannot read (quote10)") unless Preproc.quote?(q)
      expect(q)
      s = String.build { |io| while more? && peek != q
        io << eat
      end }
      expect(q)
      s
    end

    # `eatAndGetOptionalQuotedString`: a quoted string, or everything up
    # to a `,` or `)` at depth 0, trimmed.
    def optional_quoted : String
      return quoted if Preproc.quote?(peek)
      level = 0
      value = String::Builder.new
      loop do
        c = peek
        raise Error.new("a preprocessor line it cannot read (until001)") if c == '\0'
        return Preproc.java_trim(value.to_s) if level == 0 && (c == ',' || c == ')')
        c = eat
        level += 1 if c == '('
        level -= 1 if c == ')'
        value << c
      end
    end

    def number : String
      String.build do |io|
        loop do
          c = peek
          if io.empty? && c == '-'
            io << eat
            next
          end
          break if c == '\0' || !c.ascii_number?
          io << eat
        end
      end
    end

    def spaces : String
      String.build { |io| while peek != '\0' && Preproc.space_char?(peek)
        io << eat
      end }
    end

    def varname : String
      c = eat
      raise Error.new("a preprocessor line it cannot read (a002)") unless Preproc.name_start?(c)
      String.build do |io|
        io << c
        while more? && Preproc.name_part?(peek)
          io << eat
        end
      end
    end

    # `matchAffectation`: `$?name =` from here on.
    def affectation? : Bool
      /\A\$?[_\p{L}][_\p{L}0-9]*\s*=/.matches?(@chars[@i..].join)
    end
  end

  def self.quote?(c : Char) : Bool
    c == '"' || c == '\''
  end

  # Java's `Character.isWhitespace` (what `skipSpaces` uses).
  def self.whitespace?(c : Char) : Bool
    return true if c.in?('\t', '\n', '\v', '\f', '\r', '\u001C', '\u001D', '\u001E', '\u001F')
    c.whitespace? && !c.in?(' ', ' ', ' ')
  end

  # Java's `Character.isSpaceChar` (what a SPACES token is).
  def self.space_char?(c : Char) : Bool
    c == ' ' || c == ' ' || c == ' ' || (' ' <= c <= ' ') ||
      c.in?(' ', ' ', ' ', ' ', '　')
  end

  def self.name_start?(c : Char) : Bool
    c.letter? || c == '_' || c == '$'
  end

  def self.name_part?(c : Char) : Bool
    c.letter? || c == '_' || c.ascii_number?
  end

  # Java's `String.trim`: every character up to U+0020 off both ends.
  def self.java_trim(s : String) : String
    s.lstrip { |c| c.ord <= 0x20 }.rstrip { |c| c.ord <= 0x20 }
  end
end
