module PlantUML::Render
  # The creole a label draws, in the subset C4 writes (formal-spec 11;
  # plan 318, RND-2 CR-1+2): `**bold**`, `//italic//`, their legacy
  # spellings `<b>…</b>` and `<i>…</i>` (or to the line's end, unclosed),
  # and `<size:N>…</size>` (or to the end). One line of a label becomes
  # its pieces, each one style. What the subset does not hold stays
  # refused by the names `DiagramChecks` gives it, and two forms it does
  # not draw yet are refused by their own: bold italic, whose face is
  # unmeasured (11 S3), and a bullet line (11 G2). An OpenIconic icon,
  # `<&name>`, is a piece of its own in a label and a note (11 S13).
  # `<u>…</u>` and a literal `~` are read only where a caller says they
  # were measured (`pieces`).
  module Creole
    # One run of one style, or with `icon` an icon or with `sprite` a C4
    # sprite (its stdlib name, once `pieces` has read it), whose `text` is
    # then the markup that named it. A `colour` is a `<color:…>` run's, as
    # `Colour.parse?` writes it; nil draws in the place's own colour. A
    # sprite's `scale` is its `<$name,scale=N>` (11 S20), 1 when bare. A
    # `link` is a `[[…]]` link's, whose label the piece's `text` is (11 T22).
    # A `mono` piece is inside a `""…""` run, drawn in the monospace family.
    record Piece, text : String, bold : Bool = false, italic : Bool = false, size : Float64 = 13.0, icon : String? = nil,
      underline : Bool = false, sprite : String? = nil, colour : String? = nil, scale : Float64 = 1.0, link : Link? = nil,
      mono : Bool = false

    # A link's target and its tooltip, as 1.2026.8 writes them in `href`
    # and `title` (`Url`): the tooltip is the target when none is given.
    record Link, href : String, title : String

    # `UrlBuilder`'s five forms at 149874a (url/UrlBuilder.java:52-82), its
    # `%s` and `%g` as `Pattern2` writes them (regex/Pattern2.java:57-59),
    # Java's `\s` spelled out. `LINK` is `CommandCreoleUrl`'s pattern, the
    # five in one, anchored where a `[[` starts (CommandCreoleUrl.java:56).
    private SP        = " \\t\\n\\x0B\\f\\r\\x{00A0}"
    private GQ        = "\"\\x{201C}\\x{201D}\\x{E121}"
    private URL_START = "\\[\\[[#{SP}]*"
    private URL_END   = "[#{SP}]*\\]\\]"
    private URL_TIP   = "(?:[#{SP}]*\\{([^{}]*)\\})?"
    private URL_LABEL = "(?:[#{SP}]([^#{SP}\\{\\}\\[\\]][^\\[\\]]*))?"
    private URL_FORMS = {
      "[#{GQ}]([^#{GQ}]+)[#{GQ}]" + URL_TIP + URL_LABEL,
      "\\{(.*)\\}",
      "\\{([^{}]*)\\}[#{SP}]*([^\\[#{SP}\\{\\}\\[\\]][^\\[\\]]*)",
      "([^ \\t\\n\\x0B\\f\\r#{GQ}{}\\[\\]]+?)[#{SP}]*\\{(.+)\\}",
      "([^#{SP}#{GQ}\\[\\]]+?)" + URL_TIP + URL_LABEL,
    }.map { |f| Regex.new("\\A#{URL_START}#{f}#{URL_END}\\z") }
    LINK = Regex.new("\\A(?:" + URL_FORMS.join('|') { |r| r.source[2..-3] } + ")")

    # A `~` that 1.2026.8 draws as written: before a letter, a digit, a
    # blank, another `~` or a `|`, or last (`~a`, `~1`, `x ~ a`, `~~`, `~|`,
    # `a~`). Before other punctuation it is an escape and is dropped
    # (`~*x*` draws `*x*`, `a~.` draws `a.`), which no run here reads. In a
    # note of each shape and in a label of each message kind alike
    # (lane-puml-notecreole, 2026-11-07); the box title's rule, measured
    # there by lane-puml-creolegap (`DiagramChecks::BOX_TITLE_MARKUP`).
    LITERAL_TILDE = /~(?=[A-Za-z0-9~\s|]|\z)/

    # A closed `~~` pair, which is creole of its own and unmeasured.
    TILDE_PAIR = /~~[^\n]+?~~/

    # A monospace run, `""` to the first `""` after it, which may be empty
    # (`CommandCreoleMonospaced`, read at a00eddaf). So a `"` inside the run
    # is the run's text (1.2026.10 draws `""a"b""` as `a"b`), and
    # `""state "alias2"""` is the run `state "alias2` and a plain `"`
    # (2026-11-17; plan 1355's w34). Whether such a `"` is drawn is the
    # place's own check: a state's description and a transition's label
    # draw it, and a message's label refuses it.
    MONOSPACED = /""(.*?)""/

    # `<u></u>` with nothing inside. 1.2026.8 reads it as `<u>` open to
    # the line's end, `</u>` and the rest drawn underlined
    # (`CommandCreoleStyle.createLegacyEol`), where the reader here would
    # draw neither tag (burl-support-3, 2026-11-07, in notes and labels).
    EMPTY_UNDERLINE = /<u><\/u>/i

    # `<i></i>` or `<b></b>` with nothing inside, read everywhere `<i>` and
    # `<b>` are. 1.2026.10 reads it as the tag open to the line's end, its
    # `</i>` and the rest drawn in the style (`createLegacy` and
    # `createLegacyEol` each want at least one character, `〄>` and `〇+`,
    # read at a00eddaf), where the reader here dropped the pair and drew
    # the rest plain (plan 1354's backlog F2; burl-support's re-pass on
    # S13, 8f5762ef). Refused by name, as `EMPTY_UNDERLINE` is: drawing it
    # would also need the closing tag drawn as text, which every place's
    # escape check refuses as unmeasured.
    EMPTY_STYLE = /<([ib])><\/\1>/i

    # 11 G2, 5 and 6 (`CreoleStripeSimpleParser.java:69-70`): a line that
    # is a bullet before any run is read. `**open` with no close is one.
    BULLET        = /\A(\*+)([^*]+(?:[^*]|\*\*[^*]+\*\*)*)\z/
    BULLET_HEADER = /\A(\*+)([ \t\n\x0B\f\r\x{00A0}].+)\z/

    # A `[` or `]` that is not doubled is text: `[Tech]`, `a [b] c`, `x ]y[`
    # and `[b` draw as written, where `[[x]]` is a link (1.2026.8,
    # 2026-10-16, in a label and a participant's name). C4 writes
    # `//<size:12>[Tech]</size>//` under every name and many labels.
    LONE_BRACKET = /(?<!\[)\[(?!\[)|(?<!\])\](?!\])/

    PERCENT_NAME = /%autonumber%/i

    # `command/Splitter.java:53`, `CommandCreoleSizeChange.java:56-57`.
    SIZE_OPEN = /\A<size[\s:]+(\d+)[ \t\n\x0B\f\r\x{00A0}]*>/i

    # `<color:X>`, read only where a place passes `colours` (`coloured`).
    COLOR_OPEN = /\A<color[\s:]+(#[0-9a-fA-F]{6}|#?\w+)[ \t\n\x0B\f\r\x{00A0}]*>/

    # `<U+25AF>`: an uppercase `U`, then four or five hex digits in either
    # case, is that character, read only where a place passes `unicode`
    # (11 S19). Any other spelling (`<u+25AF>`, three digits or seven, a
    # blank inside) is something else to 1.2026.8, unmeasured, and stays
    # text that the escape check refuses.
    UNICODE    = /\A<U\+([0-9A-Fa-f]{4,5})>/
    UNICODE_IN = /<U\+[0-9A-Fa-f]{4,5}>/

    # 11 G2, 1-4: a rule with or without a title, and 8: a heading, whose
    # order is its `=`s less one (`CreoleStripeSimpleParser.java:66-73`).
    RULE    = /\A(?:--[^-]*--|==[^=]*==|===*==|\.\.[^.]*\.\.)\z/
    HEADING = /\A(=+)(.+)\z/

    # A `\\` in a message's label is one `\` (11 S28): `two \\\\` draws
    # `two \\`, `a\\b` draws `a\b`, `\\**b**` draws `\` and a bold `b`, and
    # `a\\nb` draws `a\nb` on one line (1.2026.10, 2026-12-06, plan 318
    # SEQCREOLE). While the line is read, each pair stands as `BACKSLASH`,
    # a private-use character no creole rule reads; the runs get their `\`
    # back after. A `\\` before `t`, `l`, `r` or `~` goes on to be read
    # again (`a\\t` draws `a` and a tab, `a\\~b` draws `a~b`), and a `\`
    # left unpaired, a `~`, a monospace run or a `<U+…>` beside a `\\` is
    # unmeasured, so each is refused by name. A line holding a `[[…]]` link
    # keeps its old reading: links have their own rules (S22).
    BACKSLASH = '\u{E000}'

    # Splits a label at its `\n`s, but not at a `\` that a `\\` before it
    # takes (`a\\nb` is one line).
    def self.label_lines(text : String) : Array(String)
      return text.split("\\n") if text.includes?("[[") || !text.includes?("\\\\")
      lines, cur, i = [] of String, String::Builder.new, 0
      while i < text.size
        if text[i] == '\\' && text[i + 1]? == '\\'
          cur << "\\\\"
          i += 2
        elsif text[i] == '\\' && text[i + 1]? == 'n'
          lines << cur.to_s
          cur = String::Builder.new
          i += 2
        else
          cur << text[i]
          i += 1
        end
      end
      lines << cur.to_s
    end

    private def self.collapsed(line : String, place : String, at : Int32) : String
      if line.includes?('~') || line.matches?(MONOSPACED) || line.matches?(UNICODE_IN) || line.includes?(BACKSLASH)
        raise Refused.new("a \\\\ beside a ~, a monospace run or a <U+…> in a #{place}", at)
      end
      out = line.gsub("\\\\", BACKSLASH)
      raise Refused.new("a \\ left unpaired beside a \\\\ in a #{place}", at) if out.includes?('\\')
      raise Refused.new("a \\\\ before t, l or r in a #{place}", at) if out.matches?(/#{BACKSLASH}[tlr]/)
      out
    end

    # The pieces of `line`, one line of a label or a name after its `\n`
    # split, at the place's base `size`. Raises `Refused` for what the
    # subset does not draw, named for `place` ("label") at source line
    # `at`. With `headings` (a participant's name or display), a line of
    # `=`s and text is a heading (11 G6): 4, 2 or 1 points bigger and bold
    # by its order, italic from the fourth, its runs read in that font.
    # A place that is `bold` throughout (a box title) reads every run bold.
    # What is left in a run's text once the markup is read is refused when
    # `escape` says so: `DiagramChecks.creole?` everywhere but a box title,
    # whose text is markup by a narrower rule (`box_title_creole?`). Only
    # a place that passes `icons` draws an icon. A place that passes
    # `underline` reads `<u>…</u>` as a run underlined (any case, open to
    # the line's end, `x<u>` as written; 1.2026.8, 2026-11-07, in a note
    # of each shape and a label of each message kind). One that passes
    # `tilde` draws a `LITERAL_TILDE` as written. One that passes `stars`
    # draws a `*` the runs leave as written, in its run's face: lone
    # (`select * from`), unclosed (`x **open`) or unpaired (`x****y`)
    # (11 S17; 1.2026.8, 2026-11-08, in a label of each kind, wrapped or
    # not). One that passes `sprites`, the diagram's declared names
    # (`Sprite.declared`), draws a bare `<$name>` alone on its line
    # (11 S15), and a name never declared draws nothing; with `scaled` too
    # (a legend table's cell), `<$name,scale=N>` as well, beside text and
    # inside a `<color>` run (11 S20). One that passes
    # `colours` reads `<color:X>…</color>` as a run in colour X (11 S18;
    # 1.2026.8, 2026-11-08, in a legend table's cell), and one that passes
    # `unicode` reads `<U+XXXX>` as its character, inside the run it sits
    # in (11 S19; in a label of each kind and a legend table's cell). One
    # that passes `links` reads a `[[…]]` link as a run of its own, its label
    # in the face around it (11 T22; `link_label`). One that passes `plain_chars`
    # draws a lone `_`, a `#` inside the line, a lone `"` and a `>` that
    # the runs leave as written (`DiagramChecks::PLAIN`; 11 S25; 1.2026.10,
    # 2026-11-20, in a label, a note and a participant's name), and still
    # refuses the forms the jar reads as markup (`PLAIN_LINE_MARKUP`, and a
    # `""` no run closes). A monospace run's own text is not lifted: creole
    # inside one is unmeasured.
    def self.pieces(line : String, size : Float64, place : String, at : Int32, headings : Bool = false, bold : Bool = false, icons : Bool = false,
                    underline : Bool = false, tilde : Bool = false, stars : Bool = false, colours : Bool = false, unicode : Bool = false,
                    sprites : Hash(String, String)? = nil, scaled : Bool = false, links : Bool = false, plain_chars : Bool = false,
                    escape : String -> Bool = ->(t : String) { DiagramChecks.creole?(t.gsub(LONE_BRACKET, "")) }, backslashes : Bool = false) : Array(Piece)
      if backslashes && line.includes?("\\\\") && !line.includes?("[[")
        read = pieces(collapsed(line, place, at), size, place, at, headings, bold, icons, underline, tilde, stars, colours, unicode, sprites, scaled, links, plain_chars, escape)
        return read.map { |p| p.copy_with(text: p.text.gsub(BACKSLASH, '\\')) }
      end
      raise Refused.new("a creole bullet in a #{place}", at) if BULLET.matches?(line) || BULLET_HEADER.matches?(line)
      raise Refused.new("creole or an escape in a #{place}", at) if plain_chars && DiagramChecks.plain_line_markup?(line)
      link_line(line, place, at) if links
      raise Refused.new("an empty <u></u> in a #{place}", at) if underline && line.matches?(EMPTY_UNDERLINE)
      if m = EMPTY_STYLE.match(line)
        raise Refused.new("an empty <#{m[1].downcase}></#{m[1].downcase}> in a #{place}", at)
      end
      # Whether each `~` is literal is read off the whole line, before the
      # runs are cut: `~**b**` escapes the bold, and the `~` would end a
      # run of its own, last, where it reads as literal.
      literal_tildes = tilde && !line.matches?(TILDE_PAIR) && !line.gsub(LITERAL_TILDE, "").includes?('~')
      plain = bold
      italic, base, text = false, size, line
      if headings
        raise Refused.new("creole strike-through, a heading or a separator in a #{place}", at) if RULE.matches?(line)
        if m = HEADING.match(line)
          # Trimmed as `StringUtils.trin` trims, of characters up to U+0020
          # and U+00A0: `= h<U+00A0>` draws `h` on 1.2026.10 (burl-ff's
          # r0826 and r0166 measured it kept, as `h<U+00A0>`, on 1.2026.8,
          # 2026-10-16, which trimmed only up to U+0020; plan 1354 M6).
          text = m[2].strip { |c| c.ord <= 0x20 || c == '\u00A0' }
          # A command's run inside a heading is bumped by the heading's
          # increment again: `= h**b**` draws `b` at 22 in a name, 18 + 4,
          # and `== h<size:18>s</size>` draws `s` at 20 (1.2026.8,
          # 2026-10-16, in a name, a note and a box title). How that nests
          # is unmeasured, so a heading with markup in it is refused.
          raise Refused.new("creole inside a heading in a #{place}", at) if markup?(text)
          bold, italic, base = case m[1].size
                               when 1 then {true, false, size + 4}
                               when 2 then {true, false, size + 2}
                               when 3 then {true, false, size + 1}
                               else        {plain, true, size}
                               end
        end
      end
      # Each command's text is its own run, and so is each stretch of plain
      # text between commands: two commands of one style side by side are
      # two runs, not merged (`x**a****b**` draws `a` and `b`; burl-ff's
      # p6, 1.2026.8, 2026-10-16).
      acc = [] of Piece
      read(text, bold, italic, false, base, underline, acc, colours, nil, unicode, links)
      # An icon with a colour or a scale, or in any place but a label or a
      # note, is unmeasured. An unknown name draws nothing and takes no
      # room, and the jar's names are case-sensitive: `<&Star>` is unknown
      # (T13, `p11` and `p24`).
      acc.reject! do |p|
        next false unless name = p.icon
        raise Refused.new("an OpenIconic icon in a #{place}", at) unless icons
        raise Refused.new("an OpenIconic icon with a colour or a scale in a #{place}", at) unless p.text == "<&#{name}>"
        !OpenIconic.known?(name)
      end
      acc = read_sprites(acc, size, place, at, sprites, scaled)
      # A line with nothing to draw is one blank in its font: `= ` draws an
      # 18-point bold U+00A0 (1.2026.8, 2026-10-16).
      acc << Piece.new(" ", bold, italic, base) if acc.empty?
      # 1.2026.8 writes a styled run's text composed (`x**é**y`, with `e`
      # and U+0301, draws a bold `é`; burl-ff's t3), and a plain label's as
      # written; a box title's, plain or with a `**` run, as written
      # (2026-10-16). Where it composes is not understood, so a combining
      # mark in a line with markup is refused.
      styled = acc.any? { |p| p.bold != plain || p.italic || p.underline || p.size != size || p.colour }
      if styled && line.each_char.any?(&.mark?)
        raise Refused.new("a combining mark in a #{place} with creole", at)
      end
      acc.map! { |p| p.colour.try { |c| p.copy_with(colour: Colour.parse(c, "a creole colour", at)) } || p }
      acc.each { |p| check_run(p, place, at, literal_tildes, stars, plain_chars, escape) }
      acc
    end

    # What a run of `pieces` still refuses once it is read: bold italic,
    # what is left that `escape` calls markup, and `%autonumber%`. A link's
    # label has its own rule (`link_label`). With `plain_chars`, a run that is not
    # monospace refuses a `""` and drops `DiagramChecks::PLAIN` before
    # `escape` asks.
    private def self.check_run(p : Piece, place : String, at : Int32, literal_tildes : Bool, stars : Bool, plain_chars : Bool, escape : String -> Bool) : Nil
      raise Refused.new("creole bold italic in a #{place}", at) if p.bold && p.italic
      return if p.icon || p.sprite
      return link_label(p, place, at) if p.link
      left = literal_tildes ? p.text.delete('~') : p.text
      if plain_chars && !p.mono
        raise Refused.new("creole or an escape in a #{place}", at) if left.includes?(DiagramChecks::PLAIN_PAIR)
        left = left.gsub(DiagramChecks::PLAIN, "")
      end
      raise Refused.new("creole or an escape in a #{place}", at) if escape.call(stars ? left.delete('*') : left)
      # `%autonumber%` is replaced by the number (`two [%autonumber%]`
      # under `autonumber 7` draws `two [7]`; corpus c0616, 1.2026.8),
      # where `%date%` and `%foo%` draw as written (2026-10-16).
      raise Refused.new("%autonumber% in a #{place}", at) if p.text.matches?(PERCENT_NAME)
    end

    # 1.2026.8 pairs a `<<` with a later `>>` across a whole line of a
    # label, through a link's fields and from one link to the next, and
    # draws the pair as `«…»` (`[[U{a<<b} c>>]]` has the title `a«b` and
    # the label `c»`; burl-support-3's x01, x25). A table's row is one
    # line, its cells included (t04), and the pair stops at the line's end
    # (t11). A line holding a `[[` and a pair is refused.
    def self.link_line(line : String, place : String, at : Int32) : Nil
      return unless line.includes?("[[") && line.matches?(/<<.*>>/)
      raise Refused.new("a paired <<…>> on a line with a link in a #{place}", at)
    end

    # Which link labels are drawn. 1.2026.8 draws a link's label as written,
    # not read as creole (`**b**` draws `**b**`), apart from an icon, a
    # sprite, an image or an emoji in it (`AtomTextUtils.createUrl`); the
    # target when there is no label (`[[https://a.org]]`). Drawn: a label
    # of letters, digits, blanks and the punctuation measured, and the
    # target drawn as its own label (1.2026.8, 2026-11-08, in a label of
    # each message kind). The rest is unmeasured, and refused: a label with
    # nothing to draw (`[[{tip}]]`), and one holding a `<`, a `&`, a `~`, a
    # `\` or a tab. A target or a tooltip is drawn as written, a `<` or a
    # `>` in it included, but for what 1.2026.8 rewrites, which is refused
    # (burl-support-2's and burl-support-3's break passes, 2026-11-08): a
    # `<<` paired with a `>>` on the line (`link_line`); an uppercase
    # `<U+XXXX>`, as its character, in the title and in a target drawn as
    # the label, but not in the href (`e20` draws); and a decimal `&#NN;`,
    # leading zeros included, in a target drawn as the label (`&#65;` as
    # `A`). A hex or a named entity draws as written (`&#x41;`, `&amp;`).
    private def self.link_label(p : Piece, place : String, at : Int32) : Nil
      link = p.link.as(Link)
      raise Refused.new("a link with no label in a #{place}", at) if p.text.empty?
      # 1.2026.8 numbers a link's `%autonumber%`, in its label, its target
      # and its tooltip, and only in that case: `%AUTONUMBER%` is text
      # (burl-support-3, 2026-11-08).
      if {p.text, link.href, link.title}.any?(&.includes?("%autonumber%"))
        raise Refused.new("%autonumber% in a link in a #{place}", at)
      end
      drawn = p.text == link.href
      if link.title.matches?(/<U\+[0-9A-Fa-f]+>/) || (drawn && p.text.matches?(/<U\+[0-9A-Fa-f]+>/))
        raise Refused.new("a <U+…> in a link's title or drawn target in a #{place}", at)
      end
      if drawn && p.text.matches?(/&#[0-9]+;/)
        raise Refused.new("a decimal &#…; in a link's drawn target in a #{place}", at)
      end
      return if drawn
      raise Refused.new("creole or an escape in a link's label in a #{place}", at) if p.text.matches?(/[<&~\\\t]/)
    end

    # A line's sprites, each read as the stdlib sprite its name declares. A
    # sprite with a colour or a scale, beside anything else on its line, or
    # in any place but a participant's name is unmeasured, and refused. A
    # name never declared draws nothing and takes no room, and its line is
    # one blank (11 T15, fixture `sprite-undeclared`).
    private def self.read_sprites(acc : Array(Piece), size : Float64, place : String, at : Int32, sprites : Hash(String, String)?, scaled : Bool = false) : Array(Piece)
      return read_scaled_sprites(acc, size, place, at, sprites) if scaled
      kept = acc.reject do |piece|
        next false unless name = piece.sprite
        raise Refused.new("a C4 sprite in a #{place}", at) unless sprites
        raise Refused.new("a C4 sprite with a colour or a scale in a #{place}", at) unless piece.text == "<$#{name}>"
        !sprites.has_key?(name)
      end
      return kept unless sprites && (sprite = kept.find(&.sprite))
      plain = !sprite.bold && !sprite.italic && !sprite.underline && sprite.size == size
      raise Refused.new("a C4 sprite beside text or inside creole in a #{place}", at) if kept.size > 1 || !plain
      [sprite.copy_with(sprite: sprites[sprite.sprite.as(String)])]
    end

    # `<$name>` or `<$name,scale=N>`: the only spellings a legend cell
    # draws.
    SCALED = /\A<\$[-\p{L}0-9_\/]+(?:,scale=(\d*\.?\d+))?>\z/

    # A legend cell's sprites (11 S20): bare or `,scale=N`, beside text and
    # inside a `<color>` run, each read as its stdlib sprite with its scale.
    # A colour, the `{scale=N}` and `*N` spellings, a scale of 0, and a
    # sprite inside bold, italic, underline or `<size>` are unmeasured. A
    # name never declared draws nothing, as in a name.
    private def self.read_scaled_sprites(acc : Array(Piece), size : Float64, place : String, at : Int32, sprites : Hash(String, String)?) : Array(Piece)
      acc.compact_map do |piece|
        next piece unless name = piece.sprite
        raise Refused.new("a C4 sprite in a #{place}", at) unless sprites
        m = SCALED.match(piece.text)
        scale = m.try { |x| x[1]?.try(&.to_f) || 1.0 }
        raise Refused.new("a C4 sprite with a colour, or a scale other than ,scale=N, in a #{place}", at) unless scale && scale > 0
        raise Refused.new("a C4 sprite inside bold, italic, underline or <size> in a #{place}", at) if piece.bold || piece.italic || piece.underline || piece.size != size
        next nil unless sprites.has_key?(name)
        piece.copy_with(sprite: sprites[name], scale: scale)
      end
    end

    # A piece's width in its own size and style. A monospace piece is as
    # wide bold or italic as it is plain: `""bold mono""` measures 70.44 at
    # 13 points plain, bold and italic alike (1.2026.10, 2026-11-17, in a
    # message label).
    def self.width(m : TextMeasure, p : Piece) : Float64
      return OpenIconic.width(p.size) if p.icon
      p.sprite.try { |s| return Sprite.room(s, p.size, p.scale)[0] }
      return m.width(p.text, p.size, mono: true) if p.mono
      m.width(p.text, p.size, bold: p.bold, italic: p.italic)
    end

    # How far a line reaches above the baseline its text sits on, and
    # below it (11 S5). Every text run's bottom is on one zero, its
    # `TextMeasure#depth` below its baseline (its descent, or more for a run
    # under 10 high, 11 S6), and an icon reaches `OpenIconic.top`
    # above that zero. A line of icons alone has no text, so its bottom is
    # its lowest icon's, `lift` above the zero, and its descent is
    # negative: `A -> B : <&star>` is 8.667 tall at 13 points (T13). A
    # sprite is alone on its line (`pieces`) and stands on the line's
    # bottom: it reaches its whole height above, and nothing below (T15,
    # c4-min's `== User` baseline 51.692 + 17.104 under the sprite's top).
    # The text is as tall as its tallest run, ascent and depth together
    # (`Sea.doAlign`, Sea.java:72-80): with a run under 10 high the line's
    # baseline is that run's, and the larger text sits lower on the zero.
    def self.ascent(m : TextMeasure, pieces : Array(Piece)) : Float64
      sprite(pieces).try { |p| return Sprite.room(p.sprite.not_nil!, p.size)[1] }
      icon = pieces.max_of { |p| p.icon ? OpenIconic.top(p.size) : 0.0 }
      return icon if text_less?(pieces)
      {pieces.max_of { |p| p.icon ? 0.0 : m.line_height(p.size, p.mono) } - descent(m, pieces), icon - descent(m, pieces)}.max
    end

    def self.descent(m : TextMeasure, pieces : Array(Piece)) : Float64
      return 0.0 if sprite(pieces)
      return -lift(pieces) if text_less?(pieces)
      pieces.max_of { |p| p.icon ? 0.0 : m.depth(p.size, p.mono) }
    end

    def self.text_less?(pieces : Array(Piece)) : Bool
      pieces.all?(&.icon)
    end

    # The line's sprite, when it is a sprite's line.
    private def self.sprite(pieces : Array(Piece)) : Piece?
      pieces.find(&.sprite)
    end

    private def self.lift(pieces : Array(Piece)) : Float64
      text_less?(pieces) ? pieces.min_of { |p| OpenIconic.lift(p.size) } : 0.0
    end

    # A piece as drawn, and how far right of where it is sized from: its
    # blanks at either end dropped, the leading ones measured in its own
    # size and style; a piece of blanks alone drawn as that many U+00A0
    # (11 S4; `MessageLabel.trimmed`, a head's name alike).
    def self.trimmed(m : TextMeasure, p : Piece) : {String, Float64}
      text = p.text
      return {text, 0.0} if text.includes?('\t')
      return {text.gsub(' ', ' '), 0.0} if !text.empty? && text.each_char.all?(' ')
      s = text.lstrip(' ')
      lead = text[0, text.size - s.size]
      {s.rstrip(' '), lead.empty? ? 0.0 : width(m, p.copy_with(text: lead))}
    end

    # One line's pieces as drawn from `x`, on the line's `baseline` with
    # its largest descent `below` (11 S4, S6): each piece starts where the
    # last one's whole width ended, drawn without its blanks at either end
    # (`trimmed`), and a smaller piece's bottom sits on the line's
    # (`TextMeasure#depth`).
    def self.runs(pieces : Array(Piece), x : Float64, baseline : Float64, below : Float64, m : TextMeasure) : Array(TextRun)
      zero = baseline + below + lift(pieces)
      pieces.map do |p|
        if name = p.icon
          run = TextRun.new("", x, zero - OpenIconic.top(p.size), width(m, p), p.size, icon: name)
          x += width(m, p)
          next run
        end
        # A sprite's run is at its top-left, its bottom on the line's
        # bottom: the baseline when it is alone on its line (T15), the
        # baseline plus the line's descent beside text in a legend cell
        # (T20). Its unrounded width is the room it takes.
        if name = p.sprite
          run = TextRun.new("", x, baseline + below - Sprite.room(name, p.size, p.scale)[1], width(m, p), p.size, sprite: name,
            fill: p.colour, scale: p.scale)
          x += width(m, p)
          next run
        end
        drawn, dx = trimmed(m, p)
        run = TextRun.new(drawn, x + dx, baseline + below - m.depth(p.size, p.mono), width(m, p.copy_with(text: drawn)), p.size, bold: p.bold,
          italic: p.italic, underline: p.underline, fill: p.colour, link: p.link, mono: p.mono)
        x += width(m, p)
        run
      end
    end

    # Lines drawn in a block whose left is `left` and whose top is `top`,
    # each baseline the last one's plus its descent plus this line's
    # ascent (11 S5): a box title's and a note's. Left-aligned, or with
    # `centre` (the block's width) each line centred within it, as a box
    # title is under `defaultTextAlignment center` (07 T140).
    def self.stacked(lines : Array(Heads::Line), left : Float64, top : Float64, m : TextMeasure, centre : Float64? = nil) : Array(TextRun)
      baseline, below = top, 0.0
      lines.flat_map do |line|
        baseline += below + line.ascent(m)
        below = line.descent(m)
        runs(line.pieces, centre ? left + (centre - line.width) / 2 : left, baseline, below, m)
      end
    end

    # Whether `line` holds anything but plain text: then it is drawn as
    # pieces rather than as written.
    def self.markup?(line : String) : Bool
      line.includes?("**") || line.includes?("//") || line.matches?(/<\/?(?:b|i|u|size)\b/i) || line.matches?(OpenIconic::PATTERN) ||
        line.matches?(Sprite::PATTERN) || line.matches?(MONOSPACED)
    end

    # `StripeSimple.modifyStripe`: at each position the first command
    # that matches, in `CommandCreoleBuilder`'s order (bold, italic, size,
    # then an icon, then a sprite), consumes its text, which is read again with its style.
    # `<u>` is read only with `reads_u`, after italic and before size, as
    # the builder registers it (`CommandCreoleBuilder.java:80-89` at
    # 149874a), `<color:…>` only with `reads_c`, after size, and `<U+…>`
    # only with `reads_x`, and a `[[…]]` link only with `reads_l`: no two of
    # them open at one place, so the order decides nothing between them
    # (`[[` is `CommandCreoleUrl`'s starter alone). `<U+…>`'s character
    # joins the plain text, so it is never read as markup itself. A `""`
    # run is read everywhere, and its text again in the monospace family
    # with the style around it kept: `**""b""**` and `""**b**""` both draw
    # `b` bold monospace, and whichever pair opens first wins, so
    # `**x""y**z""` draws `x""y` bold (1.2026.10, 2026-11-17).
    private def self.read(s : String, bold : Bool, italic : Bool, under : Bool, size : Float64, reads_u : Bool, acc : Array(Piece),
                          reads_c : Bool = false, colour : String? = nil, reads_x : Bool = false, reads_l : Bool = false,
                          mono : Bool = false) : Nil
      plain = String::Builder.new
      flush = -> {
        t = plain.to_s
        acc << Piece.new(t, bold, italic, size, underline: under, colour: colour, mono: mono) unless t.empty?
        plain = String::Builder.new
      }
      i = 0
      while i < s.size
        if b = pair(s, i, "**") || tag(s, i, "b")
          flush.call
          read(b[0], true, italic, under, size, reads_u, acc, reads_c, colour, reads_x, reads_l, mono)
          i += b[1]
        elsif it = pair(s, i, "//") || tag(s, i, "i")
          flush.call
          read(it[0], bold, true, under, size, reads_u, acc, reads_c, colour, reads_x, reads_l, mono)
          i += it[1]
        elsif reads_u && (u = tag(s, i, "u"))
          flush.call
          read(u[0], bold, italic, true, size, reads_u, acc, reads_c, colour, reads_x, reads_l, mono)
          i += u[1]
        elsif sz = sized(s, i)
          flush.call
          read(sz[0], bold, italic, under, sz[2], reads_u, acc, reads_c, colour, reads_x, reads_l, mono)
          i += sz[1]
        elsif reads_c && (c = coloured(s, i))
          flush.call
          read(c[0], bold, italic, under, size, reads_u, acc, reads_c, c[2], reads_x, reads_l, mono)
          i += c[1]
        elsif mo = MONOSPACED.match(s, i, Regex::MatchOptions::ANCHORED)
          flush.call
          read(mo[1], bold, italic, under, size, reads_u, acc, reads_c, colour, reads_x, reads_l, true)
          i += mo[0].size
        elsif reads_l && (l = url(s, i))
          flush.call
          acc << Piece.new(l[0], bold, italic, size, underline: under, link: l[1], mono: mono)
          i += l[2]
        elsif reads_x && (x = UNICODE.match(s[i..]))
          plain << x[1].to_i(16).chr
          i += x[0].size
        elsif (ic = OpenIconic::PATTERN.match(s, i)) && ic.begin == i
          flush.call
          acc << Piece.new(ic[0], bold, italic, size, icon: ic[2], underline: under, mono: mono)
          i += ic[0].size
        elsif (sp = Sprite::PATTERN.match(s, i)) && sp.begin == i
          flush.call
          acc << Piece.new(sp[0], bold, italic, size, sprite: sp[2], underline: under, colour: colour, mono: mono)
          i += sp[0].size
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
    # `createLegacyEol`), any case. A `<b>` with nothing after it is text:
    # `x<b>` draws as written, in a label and a box title (1.2026.8,
    # 2026-10-16).
    private def self.tag(s : String, i : Int32, name : String) : {String, Int32}?
      open = "<#{name}>"
      return nil unless s[i, open.size].downcase == open
      start = i + open.size
      close = s.downcase.index("</#{name}>", start)
      return nil if close.nil? && start == s.size
      close ? {s[start...close], close + name.size + 3 - i} : {s[start..], s.size - i}
    end

    # `<color:X>…</color>` (lazy), any blanks or a `:` after `color`, X a
    # `#` and six hex digits or a word (`CommandCreoleColorChange`), the
    # tag lowercase: `<COLOR:red>` is text (11 G4, a box title's rule).
    # Only a closed run is read; one open to the line's end, or with
    # another inside it, is unmeasured and stays text, which the escape
    # check refuses. The text, the length consumed, and X.
    private def self.coloured(s : String, i : Int32) : {String, Int32, String}?
      m = COLOR_OPEN.match(s[i..]) || return nil
      start = i + m[0].size
      close = s.index("</color>", start) || return nil
      inner = s[start...close]
      return nil if inner.includes?("<color")
      {inner, close + 8 - i, m[1]}
    end

    # `<size:N>…</size>` (lazy), or to the line's end.
    private def self.sized(s : String, i : Int32) : {String, Int32, Float64}?
      m = SIZE_OPEN.match(s[i..]) || return nil
      start = i + m[0].size
      to = m[1].to_f
      close = s.downcase.index("</size>", start)
      close ? {s[start...close], close + 7 - i, to} : {s[start..], s.size - i, to}
    end

    # A `[[…]]` link at `i`: its label, its link and the length consumed,
    # or nil when no form matches and the text is read as written
    # (`[[https://a.org  Uses]]`, two blanks, draws as written; 1.2026.8,
    # 2026-11-08). `UrlBuilder.getUrl` tries the forms in order, each on
    # the whole link (`UrlMode.STRICT`), and `Url`'s constructor makes the
    # tooltip the target, and the label the target, when either is missing
    # (url/Url.java:50-66). The label is not read as creole
    # (`AtomTextUtils.createUrl`). A target is prefixed by `topurl`, a
    # skinparam refused here, so it is written as given.
    private def self.url(s : String, i : Int32) : {String, Link, Int32}?
      return nil unless s[i..].starts_with?("[[")
      whole = LINK.match(s[i..]).try(&.[0]) || return nil
      URL_FORMS.each_with_index do |form, k|
        next unless m = form.match(whole)
        href, tip, label = case k
                           when 1 then {"", m[1], nil}
                           when 2 then {"", m[1], m[2]}
                           else        {m[1], m[2]?, m[3]?}
                           end
        return {label.presence || href, Link.new(href, tip || href), whole.size}
      end
      nil
    end
  end
end
