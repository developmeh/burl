# Reads TRAP the way the extractor writes it: one tuple `name(arg,...)` or
# one label definition (`#1=*`, `#2=@"key"`) per line, a string argument
# double-quoted with `"` doubled. A string may hold commas, parentheses
# and newlines, so this reads character by character.
#
# The check tools here read the extractor's own output with it, so what
# they compare is the TRAP the CodeQL CLI would load.
class TrapReader
  # A label used as an argument, such as `#1f`.
  record Ref, name : String

  alias Value = Ref | Int64 | String

  # Yields each tuple's table and arguments, in file order. Label
  # definitions are skipped: they hold no tuple.
  def self.each(trap : String, & : String, Array(Value) ->) : Nil
    reader = new(trap)
    while tuple = reader.next_tuple
      yield tuple[0], tuple[1]
    end
  end

  def initialize(trap : String)
    @reader = Char::Reader.new(trap)
  end

  def next_tuple : {String, Array(Value)}?
    while @reader.has_next?
      c = @reader.current_char
      if c == '#'
        skip_line
      elsif c.ascii_letter? || c == '_'
        name = String.build do |io|
          while @reader.has_next? && @reader.current_char != '('
            io << @reader.current_char
            @reader.next_char
          end
        end
        raise "TrapReader: #{name.inspect} is not followed by `(`" unless @reader.has_next?
        @reader.next_char
        return {name, arguments(name)}
      else
        @reader.next_char
      end
    end
    nil
  end

  # Leaves the reader after the newline that ends a label definition. A
  # key may hold a quoted newline.
  private def skip_line : Nil
    in_string = false
    while @reader.has_next?
      c = @reader.current_char
      @reader.next_char
      if c == '"'
        in_string = !in_string
      elsif c == '\n' && !in_string
        return
      end
    end
  end

  # Reads up to and past the closing `)`.
  private def arguments(table : String) : Array(Value)
    args = [] of Value
    loop do
      raise "TrapReader: a #{table} tuple has no closing parenthesis" unless @reader.has_next?
      case @reader.current_char
      when ')'
        @reader.next_char
        return args
      when ',', ' '
        @reader.next_char
      when '"'
        args << string(table)
      when '#'
        args << Ref.new(word)
      else
        text = word
        number = text.to_i64?
        raise "TrapReader: a #{table} tuple holds #{text.inspect}, which is no label, number or string" unless number
        args << number
      end
    end
  end

  private def word : String
    String.build do |io|
      while @reader.has_next? && !@reader.current_char.in?(',', ')')
        io << @reader.current_char
        @reader.next_char
      end
    end
  end

  private def string(table : String) : String
    @reader.next_char
    String.build do |io|
      loop do
        raise "TrapReader: a string in a #{table} tuple is not closed" unless @reader.has_next?
        c = @reader.current_char
        @reader.next_char
        if c == '"'
          break unless @reader.has_next? && @reader.current_char == '"'
          @reader.next_char
        end
        io << c
      end
    end
  end
end
