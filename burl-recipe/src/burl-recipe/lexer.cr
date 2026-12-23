require "json"

module BurlRecipe
  # Splits one line into tokens: `[[links]]`, "quoted" values, inline JSON
  # (`{...}` or `[...]` that is not a link), and words. Links are found by
  # burl-md's lexer, the one every note uses, so a recipe and a note agree
  # on what a link is (ADR-0064, section 9). A transclusion (`![[...]]`)
  # is not a value, and reads as words. So does a `[[` that is not yet a
  # link, such as `[[Sec` while a link is being typed: it is never JSON,
  # which would put a JSON reason under every link mid-typing.
  module Lexer
    def self.tokens(line : String) : Array(Token)
      refs = BurlMd::WikiLinks.extract(line).reject(&.transclude).index_by(&.start)
      # An array: a column of a `String` that holds more than ASCII is
      # found by walking it from the start.
      chars = line.chars
      out = [] of Token
      i = 0
      while i < chars.size
        c = chars[i]
        if c.whitespace?
          i += 1
        elsif ref = refs[i]?
          out << Token.new(TokenKind::Link, part(chars, i, i + ref.size), i, i + ref.size, ref)
          i += ref.size
        elsif c == '"'
          out << quoted(chars, i)
          i = out.last.stop
        elsif c == '{' || (c == '[' && chars[i + 1]? != '[')
          out << json(chars, i)
          i = out.last.stop
        else
          out << word(chars, i)
          i = out.last.stop
        end
      end
      out
    end

    private def self.part(chars : Array(Char), from : Int32, to : Int32) : String
      String.build { |io| (from...to).each { |at| io << chars[at] } }
    end

    private def self.quoted(chars : Array(Char), at : Int32) : Token
      close = chars.index('"', at + 1)
      stop = close ? close + 1 : chars.size
      Token.new(TokenKind::Quoted, part(chars, at + 1, close || chars.size), at, stop, closed: !close.nil?)
    end

    private def self.word(chars : Array(Char), at : Int32) : Token
      stop = at
      while stop < chars.size && !chars[stop].whitespace?
        stop = column_end(chars, at, stop) || stop + 1
      end
      Token.new(TokenKind::Word, part(chars, at, stop), at, stop)
    end

    # Where the column that opens at `open` ends, when a name stands right
    # before its bracket: `call[Due date]` is one word, spaces and all. Nil
    # for any other character, for `[[`, and for a bracket never closed.
    private def self.column_end(chars : Array(Char), at : Int32, open : Int32) : Int32?
      return nil unless chars[open] == '[' && open > at && chars[open + 1]? != '['
      return nil unless (at...open).all? { |k| chars[k].ascii_alphanumeric? || chars[k] == '_' }
      depth = 0
      (open...chars.size).each do |k|
        depth += 1 if chars[k] == '['
        depth -= 1 if chars[k] == ']'
        return k + 1 if depth.zero?
      end
      nil
    end

    # A JSON value runs to the bracket that closes the one it opened with,
    # skipping brackets inside JSON strings. `closed` is false when the
    # line ends first, or when the text does not parse as JSON; the parser
    # turns that into a problem naming the column.
    private def self.json(chars : Array(Char), at : Int32) : Token
      stop = json_end(chars, at)
      text = part(chars, at, stop || chars.size)
      Token.new(TokenKind::Json, text, at, stop || chars.size, closed: !stop.nil? && parses?(text))
    end

    private def self.json_end(chars : Array(Char), at : Int32) : Int32?
      depth = 0
      in_string = false
      escaped = false
      (at...chars.size).each do |i|
        c = chars[i]
        if in_string
          if escaped
            escaped = false
          elsif c == '\\'
            escaped = true
          elsif c == '"'
            in_string = false
          end
          next
        end
        case c
        when '"'      then in_string = true
        when '{', '[' then depth += 1
        when '}', ']'
          depth -= 1
          return i + 1 if depth == 0
        end
      end
      nil
    end

    private def self.parses?(text : String) : Bool
      JSON.parse(text)
      true
    rescue JSON::ParseException
      false
    end
  end
end
