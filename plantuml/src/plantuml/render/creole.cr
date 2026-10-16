module PlantUML::Render
  # The creole a label draws, in the subset C4 writes (formal-spec 11;
  # plan 318, RND-2 CR-1+2): `**bold**`, `//italic//`, their legacy
  # spellings `<b>…</b>` and `<i>…</i>` (or to the line's end, unclosed),
  # and `<size:N>…</size>` (or to the end). One line of a label becomes
  # its pieces, each one style. What the subset does not hold stays
  # refused by the names `DiagramChecks` gives it, and two forms it does
  # not draw yet are refused by their own: bold italic, whose face is
  # unmeasured (11 S3), and a bullet line (11 G2).
  module Creole
    record Piece, text : String, bold : Bool = false, italic : Bool = false, size : Float64 = 13.0

    # 11 G2, 5 and 6 (`CreoleStripeSimpleParser.java:69-70`): a line that
    # is a bullet before any run is read. `**open` with no close is one.
    BULLET        = /\A(\*+)([^*]+(?:[^*]|\*\*[^*]+\*\*)*)\z/
    BULLET_HEADER = /\A(\*+)([ \t\n\x0B\f\r\x{00A0}].+)\z/

    # `command/Splitter.java:53`, `CommandCreoleSizeChange.java:56-57`.
    SIZE_OPEN = /\A<size[\s:]+(\d+)[ \t\n\x0B\f\r\x{00A0}]*>/i

    # The pieces of `line`, a label's line after its `\n` split, at the
    # place's base `size`. Raises `Refused` for what the subset does not
    # draw, named for `place` ("label") at source line `at`.
    def self.pieces(line : String, size : Float64, place : String, at : Int32) : Array(Piece)
      raise Refused.new("a creole bullet in a #{place}", at) if BULLET.matches?(line) || BULLET_HEADER.matches?(line)
      # Each command's text is its own run, and so is each stretch of plain
      # text between commands: two commands of one style side by side are
      # two runs, not merged (`x**a****b**` draws `a` and `b`; burl-ff's
      # p6, 1.2026.8, 2026-10-16).
      acc = [] of Piece
      read(line, false, false, size, acc)
      # 1.2026.8 writes a styled run's text composed (`x**é**y`, with `e`
      # and U+0301, draws a bold `é`; burl-ff's t3), and a plain label's as
      # written. Where else it composes is unmeasured, so a combining mark
      # in a line with markup is refused.
      styled = acc.any? { |p| p.bold || p.italic || p.size != size }
      if styled && line.each_char.any?(&.mark?)
        raise Refused.new("a combining mark in a #{place} with creole", at)
      end
      acc.each do |p|
        raise Refused.new("creole bold italic in a #{place}", at) if p.bold && p.italic
        raise Refused.new("creole or an escape in a #{place}", at) if DiagramChecks.creole?(p.text)
      end
      acc
    end

    # Whether `line` holds anything but plain text: then it is drawn as
    # pieces rather than as written.
    def self.markup?(line : String) : Bool
      line.includes?("**") || line.includes?("//") || line.matches?(/<\/?(?:b|i|size)\b/i)
    end

    # `StripeSimple.modifyStripe`: at each position the first command
    # that matches, in `CommandCreoleBuilder`'s order (bold, italic, then
    # size), consumes its text, which is read again with its style.
    private def self.read(s : String, bold : Bool, italic : Bool, size : Float64, acc : Array(Piece)) : Nil
      plain = String::Builder.new
      flush = -> {
        t = plain.to_s
        acc << Piece.new(t, bold, italic, size) unless t.empty?
        plain = String::Builder.new
      }
      i = 0
      while i < s.size
        if b = pair(s, i, "**") || tag(s, i, "b")
          flush.call
          read(b[0], true, italic, size, acc)
          i += b[1]
        elsif it = pair(s, i, "//") || tag(s, i, "i")
          flush.call
          read(it[0], bold, true, size, acc)
          i += it[1]
        elsif sz = sized(s, i)
          flush.call
          read(sz[0], bold, italic, sz[2], acc)
          i += sz[1]
        else
          plain << s[i]
          i += 1
        end
      end
      flush.call
    end

    # `marker`, at least one character, then the first following `marker`
    # (`CommandCreoleStyle.createCreole`; 11 G4). The text and the length
    # consumed, or nil.
    private def self.pair(s : String, i : Int32, marker : String) : {String, Int32}?
      return nil unless s[i..].starts_with?(marker)
      close = s.index(marker, i + marker.size + 1) || return nil
      {s[(i + marker.size)...close], close + marker.size - i}
    end

    # `<b>…</b>`, or `<b>` to the line's end (`createLegacy`,
    # `createLegacyEol`), any case.
    private def self.tag(s : String, i : Int32, name : String) : {String, Int32}?
      open = "<#{name}>"
      return nil unless s[i, open.size].downcase == open
      start = i + open.size
      close = s.downcase.index("</#{name}>", start)
      close ? {s[start...close], close + name.size + 3 - i} : {s[start..], s.size - i}
    end

    # `<size:N>…</size>` (lazy), or to the line's end.
    private def self.sized(s : String, i : Int32) : {String, Int32, Float64}?
      m = SIZE_OPEN.match(s[i..]) || return nil
      start = i + m[0].size
      to = m[1].to_f
      close = s.downcase.index("</size>", start)
      close ? {s[start...close], close + 7 - i, to} : {s[start..], s.size - i, to}
    end
  end
end
