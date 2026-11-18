# Area 07 (formal-spec/07-skinparam-and-style.md): `skinparam`, one-line
# and block, `<style>`, the footbox, `hide`/`show` and `scale`.

module PlantUML
  # `skinparam key value`, or one entry of a `skinparam name { ... }`
  # block flattened to the same shape.
  class Skinparam < Element
    # The key as written, or as a block flattened it (`sequence {
    # MessageAlign }` gives `sequenceMessageAlign`). `#normalized_key` is
    # the one the reference implementation actually stores it under.
    getter key : String
    getter value : String
    # True for the subset that changes *layout* rather than only colour.
    # `Skinparam.layout?` is the list.
    getter? layout : Bool
    # The deprecation warning the reference implementation adds for this
    # line, one string per line of it, or nil. See `Skinparam.warning`.
    getter warning : Array(String)?

    def initialize(@line_number, @source, @key, @value, @layout, @warning = nil)
    end

    # The warning a one-line `skinparam NAME value` adds, by its name as
    # written, in any case (`CommandSkinParam.java` @ a00eddaf, 1.2026.10,
    # `equalsIgnoreCase`). Only `ParticipantPadding` warns, in six lines
    # that carry its value; `padding` no longer warns (upstream 32a0d927).
    # A block's lines add none (`CommandSkinParamMultilines`), and a
    # prefixed spelling of the same key (`sequenceParticipantPadding`) is a
    # different name, so neither warns. The warnings are drawn as a banner
    # above the diagram (07 T22, T138), and `Diagram#warnings` collects
    # them.
    #
    # `handwritten` warns too, and is left out: its banner is drawn
    # handwritten, with no `rect` and its spaces as NBSP (measured
    # 2026-10-15 on 1.2026.8), and the layout refuses the key anyway.
    def self.warning(name : String, value : String) : Array(String)?
      return nil unless name.compare("participantpadding", case_insensitive: true).zero?
      ["'skinparam ParticipantPadding' is ignored: use a style instead",
       "<style>", "participant {", "  Padding #{value}", "}", "</style>"]
    end

    # `#key` as the reference implementation compares it. See
    # `Skinparam.normalize`.
    def normalized_key : String
      Skinparam.normalize(key)
    end

    # A key the way PlantUML's `SkinParam.cleanForKeySlow` reads it, which
    # is how every lookup compares it: lower-cased and trimmed; every `_`
    # and `.` deleted; `sequenceparticipant` and `sequenceactor` shortened
    # to `participant` and `actor`; `<diagram>arrow` shortened to `arrow`;
    # a trailing `align` lengthened to `alignment`. A `<<stereotype>>` is
    # split off and put back at the end. So three spellings are one key:
    #
    # ```
    # PlantUML::Skinparam.normalize("sequence_message_align")     # => "sequencemessagealignment"
    # PlantUML::Skinparam.normalize("SequenceMessageAlignment")   # => "sequencemessagealignment"
    # PlantUML::Skinparam.normalize("sequenceParticipantPadding") # => "participantpadding"
    # ```
    def self.normalize(key : String) : String
      k = key.strip.downcase
      k = k.gsub(/[_.]/, "")
      k = k.gsub(/sequence(participant|actor)/, "\\1")
      k = k.gsub(/(activity|class|component|object|sequence|state|usecase)arrow/, "arrow")
      k = k.sub(/align\z/, "alignment")
      if m = /<<(.*?)>>/.match(k)
        k.gsub(/<<(.*?)>>/, "") + "<<#{m[1]}>>"
      else
        k
      end
    end

    # The skinparams that move something, as normalised keys: the
    # **geometric** rows of the spec's parameter table, measured on the
    # reference implementation one at a time.
    #
    # Everything else is read and recorded and changes no geometry. That
    # is two kinds of thing, and neither is here. The *cosmetic* ones
    # (`ArrowThickness`, `RoundCorner`, `...BorderThickness`,
    # `handwritten`, `monochrome`, colours, `sequenceParticipant
    # underline`) change paint and not one coordinate. The *no-effect*
    # ones change nothing at all on the oracle: `ParticipantPadding` in
    # every spelling moves no participant, and its one-line bare spelling
    # draws a deprecation banner (T22, T24, T138; `Skinparam.warning`), and `sequenceBoxPadding`, `lifelineStrategy`,
    # `sequenceReferenceAlign`, `sequenceTitleFontSize`, `sameClassWidth`
    # and an unknown key move nothing (T28, T33, T38, T51, T54, T80).
    LAYOUT = %w[
      maxmessagesize
      wrapmessagewidth
      wrapwidth
      sequencemessagealignment
      responsemessagebelowarrow
      boxpadding
      shadowing
      padding
      defaultfontsize
      defaultfontname
      minclasswidth
      sequencemessagepadding
      sequencemessagemargin
      defaulttextalignment
      actorstyle
      dpi
      maxasciimessagelength
      footbox
    ]

    # Font keys no converter reads (T51): the title's size is `titleFontSize`.
    FONT_KEYS_READ_BY_NOBODY = %w[sequencetitlefontsize sequencetitlefontname]

    # Whether a skinparam changes layout. The key is normalised first, so
    # every spelling of one parameter gets one answer. `style` is the one
    # key whose *value* decides: only `strictuml` does anything
    # (`SkinParam.java:233`), and what it does is drop the footbox and
    # change the arrowheads (T35).
    #
    # ```
    # PlantUML::Skinparam.layout?("maxMessageSize")           # => true
    # PlantUML::Skinparam.layout?("SequenceMessageAlignment") # => true
    # PlantUML::Skinparam.layout?("ArrowColor")               # => false
    # PlantUML::Skinparam.layout?("ParticipantPadding")       # => false
    # PlantUML::Skinparam.layout?("participantFontSize")      # => true
    # PlantUML::Skinparam.layout?("style", "strictuml")       # => true
    # PlantUML::Skinparam.layout?("style", "other")           # => false
    # ```
    def self.layout?(key : String, value : String? = nil) : Bool
      k = normalize(key)
      return value.try(&.strip.compare("strictuml", case_insensitive: true)) == 0 if k == "style"
      return true if LAYOUT.includes?(k)
      (k.ends_with?("fontsize") || k.ends_with?("fontname")) && !FONT_KEYS_READ_BY_NOBODY.includes?(k)
    end
  end

  # `scale 2`, `scale 3/2`, `scale 300 width` and the other `scale`
  # commands, kept verbatim in `#value`.
  #
  # **Geometric, and uniformly so**: the reference implementation
  # multiplies the whole image by the factor and changes no relative
  # layout (`scale 2` draws exactly as `skinparam dpi 192`, T69 = T67). A
  # renderer that lays out in its own units can treat it as an output
  # scale, which is why it does not make a diagram unrenderable.
  class Scale < Element
    getter value : String

    def initialize(@line_number, @source, @value)
    end

    def layout? : Bool
      true
    end
  end

  # `!pragma name [value]`, which the reference implementation hands to
  # the diagram rather than running it as a preprocessor directive
  # (`CommandPragma`), recorded the way a skinparam is.
  #
  # `#name` is lower-cased, as `CommandPragma` stores it; `#value` is nil
  # when none was given (for `teoz` that means `true`, T117).
  #
  # **`teoz` is a no-op here, whatever its value.** It picks between the
  # reference implementation's two sequence engines, puma and teoz
  # (T115, T116). burl has one layout engine, modelled on teoz (see
  # `formal-spec/08-layout.md`), so the pragma cannot change what burl
  # draws: it is recorded, `#no_op?` is true, and it never makes a
  # diagram unrenderable. Of the other pragmas only `sequence_message_span`
  # moves anything in a sequence diagram (teoz only, T120), and it is the
  # one with `#layout?`; the rest are stored and read by nobody here, as
  # an unknown pragma is on the oracle (T118).
  #
  # ```
  # d = PlantUML.parse("!pragma teoz true\nAlice -> Bob : hi")
  # d.renderable?                                # => true
  # d.elements.first.as(PlantUML::Pragma).no_op? # => true
  # ```
  class Pragma < Element
    getter name : String
    getter value : String?

    def initialize(@line_number, @source, @name, @value)
    end

    # `PragmaKey.lazyFrom` compares letters only, ignoring case, `_` and
    # digits.
    private def key : String
      name.gsub(/[^a-z]/, "")
    end

    def no_op? : Bool
      key == "teoz"
    end

    def layout? : Bool
      key == "sequencemessagespan"
    end

    # The pragmas a page laid out by dot (description, state) draws the
    # same with as without, by name as `key` reads it and the values
    # measured, on 1.2026.10 with graphviz 15.1.0 (a C4 page and a state
    # page, 2026-11-18): `svek_trace on` also writes `svek.dot` beside the
    # source, and the picture is unchanged. A bare `teoz` reads as `true`
    # (T117).
    GRAPH_DRAWN = {
      "layout"                                       => ["dot"] of String?,
      "teoz"                                         => [nil, "true"] of String?,
      "svektrace"                                    => ["on"] of String?,
      "useverticalif"                                => ["on"] of String?,
      "horizontallinebetweendifferentpackageallowed" => [nil, "true"] of String?,
    } of String => Array(String?)

    # Why a description or state page refuses the pragma line *text*, or
    # nil when it draws it (or when `pragma` refuses its grammar). The jar
    # hands the rest to its layout: `layout smetana` and `layout elk`
    # change the engine, and `ratio` and `kermor` move a dot page
    # (burl-support's break pass of plan 1354 P1: `ratio 2` drew a state
    # page 149 wide against 111, `kermor true` 310 tall against 370).
    def self.graph_refusal(text : String) : String?
      m = /\A!pragma[ \t\n\x0B\f\r\x{00A0}]+([A-Za-z_][A-Za-z_0-9]*)(?:[ \t\n\x0B\f\r\x{00A0}]+(.*))?\z/i.match(text)
      return nil unless m
      name = m[1]
      value = m[2]?.try(&.strip).presence
      return nil if GRAPH_DRAWN[name.gsub(/[^A-Za-z]/, "").downcase]?.try(&.includes?(value.try(&.downcase)))
      if value && name.downcase == "layout"
        return "!pragma layout #{value.split(/[ \t\n\x0B\f\r\x{00A0}]/).first}, a layout engine other than dot,"
      end
      "!pragma #{name}#{value ? " #{value}" : ""}, which the reference implementation's layout reads,"
    end
  end

  # `sprite $name #c4#c4_context:<sprite>`, for the four sprites C4
  # declares (`CommandSpriteStdlib`). A declaration alone draws nothing:
  # the SVG is the same with it or without, wherever it is written (07
  # T142). `sprite` is the stdlib sprite it names, which a use, `<$name>`,
  # draws in a participant's name (11 S15) and is refused elsewhere.
  class SpriteDecl < Element
    getter name : String
    getter sprite : String

    def initialize(@line_number, @source, @name, @sprite)
    end
  end

  # One of the two `<style>` blocks C4 writes, spelt as C4 spells them:
  # `referenceHeader { fontcolor white }` and `sequenceDiagram { delay {
  # FontColor #444444 } }`. `#selector` is `referenceHeader` or `delay`.
  # Each colours one text and moves nothing (07 T143): the first a ref's
  # header, the second a delay's text. A diagram without that text draws
  # as if the block were not there, and the renderer refuses the block
  # where that text exists.
  class StyleBlock < Element
    getter selector : String

    def initialize(@line_number, @source, @selector)
    end
  end

  # The two `hide`s a sequence diagram accepts that change what is drawn,
  # as the source left them. Each `hide` or `show` of one sets it, and the
  # last line wins wherever it is written (formal-spec 02, transcripts 73
  # and 89; 07, T106, T129-T131). The other accepted hides -- `circle`,
  # `members` and their kin, `empty description` -- change nothing and are
  # not recorded (07, T110-T112, T132-T134).
  #
  # `unlinked?` is applied by `UnlinkedFold`, `stereotype?` by whatever
  # draws a participant's head.
  struct Hides
    # `hide unlinked`: draw no column for a participant no event names.
    getter? unlinked : Bool
    # `hide stereotype`: draw no `<<stereotype>>` line in a head.
    getter? stereotype : Bool

    def initialize(@unlinked = false, @stereotype = false)
    end
  end

  # :nodoc:
  class Parser
    # The footbox as the `hide`/`show footbox` and `footbox on|off`
    # commands left it. `#footbox?` on the diagram is this, overridden by
    # `skinparam style strictuml` and by `skinparam footbox`.
    @footbox_command : Bool = true
    # `hide`/`show unlinked` and `stereotype`, as `Diagram#hides` reports them.
    @hides = Hides.new
    # Every skinparam's value under its normalised key, last one winning,
    # which is how the reference implementation looks them up.
    @normalized_skinparams = {} of String => String

    SKINPARAM_NAME = %q([\w.]*(?:<<[^<>]*>>)?[\w.]*)
    SKINPARAM_LINE = /\Askinparam(?:locked)?[ \t\n\x0B\f\r\x{00A0}]+(#{SKINPARAM_NAME})[ \t\n\x0B\f\r\x{00A0}]+([^{}]*)\z/i
    # The opening line of a block; the name is optional (T17, T18).
    SKINPARAM_OPEN = /\Askinparam[ \t\n\x0B\f\r\x{00A0}]*(?:[ \t\n\x0B\f\r\x{00A0}]+([\w.]*(?:<<.*>>)?[\w.]*))?[ \t\n\x0B\f\r\x{00A0}]*\{\z/i
    # The sprites C4's stdlib files declare, as `SpriteDecl` reads them.
    C4_SPRITE = /\A(?i:sprite)[ \t\n\x0B\f\r\x{00A0}]+\$([-\p{L}\p{N}_]+)[ \t\n\x0B\f\r\x{00A0}]*#c4#c4_context:(person2?|robot2?)\z/
    # The bodies of the two `<style>` blocks C4 writes, each line trimmed,
    # and the selector `StyleBlock` records for each.
    C4_STYLES = {
      ["referenceHeader {", "fontcolor white", "}"]                   => "referenceHeader",
      ["sequenceDiagram {", "delay {", "FontColor #444444", "}", "}"] => "delay",
    }
    # One line inside a block: `SkinLoader.p1`.
    SKINPARAM_BLOCK_LINE = /\A([\w.]*(?:<<.*>>)?[\w.]*)[ \t\n\x0B\f\r\x{00A0}]+(?:(\{)|(.*))\z/
    SCALE_FORMS          = [
      /\Ascale[ \t\n\x0B\f\r\x{00A0}]+([0-9.]+)[ \t\n\x0B\f\r\x{00A0}]+(?:width|height)\z/i,
      /\Ascale[ \t\n\x0B\f\r\x{00A0}]+([0-9.]+)[ \t\n\x0B\f\r\x{00A0}]*[*x][ \t\n\x0B\f\r\x{00A0}]*([0-9.]+)\z/i,
      /\Ascale[ \t\n\x0B\f\r\x{00A0}]+max[ \t\n\x0B\f\r\x{00A0}]+([0-9.]+)[ \t\n\x0B\f\r\x{00A0}]+(?:width|height)\z/i,
      /\Ascale[ \t\n\x0B\f\r\x{00A0}]+max[ \t\n\x0B\f\r\x{00A0}]+([0-9.]+)[ \t\n\x0B\f\r\x{00A0}]*[*x][ \t\n\x0B\f\r\x{00A0}]*([0-9.]+)\z/i,
    ]
    # `CommandHideShowByGender`, `CommandHideEmptyDescription` and
    # `CommandHideUnlinked`: the hides a sequence diagram accepts.
    KNOWN_HIDE = /\A(?:@?unlinked|empty[ \t\n\x0B\f\r\x{00A0}]+description|(?:(?:[\p{L}\p{N}_.]+|"[^"]+"|<<.*>>)[ \t\n\x0B\f\r\x{00A0}]+)*?(?:empty[ \t\n\x0B\f\r\x{00A0}]+)?(?:members?|attributes?|fields?|methods?|circles?|circled?|stereotypes?))\z/i
    # The bare forms of those that are read (`hide_show`). `unlinked` and
    # `stereotype` change what is drawn; the rest are accepted with no
    # effect.
    HIDE_UNLINKED   = /\A@?unlinked\z/i
    HIDE_STEREOTYPE = /\Astereotypes?\z/i
    HIDE_NO_EFFECT  = /\A(?:empty[ \t\n\x0B\f\r\x{00A0}]+description|members?|attributes?|fields?|methods?|circles?|circled?)\z/i

    # Every line of area 07, from one line of `dispatch`. Returns the
    # index to continue from, or nil when the line is not this area's.
    private def skinparam_area(text, raw, number, lines, index) : Int32?
      case
      when m = SKINPARAM_OPEN.match(text)
        return skinparam_block(m[1]?, raw, number, lines, index)
      when m = SKINPARAM_LINE.match(text)
        skinparam(m[1], m[2].strip, raw, number, Skinparam.warning(m[1], m[2].strip))
      when text =~ /\Askinparam(?:locked)?[ \t\n\x0B\f\r\x{00A0}]/i
        detail = if text.includes?('{')
                   "a skinparam value may not hold a brace, and a block must open " \
                   "on a line of its own; the reference implementation rejects this line"
                 else
                   "a skinparam needs a name and a value; the reference " \
                   "implementation rejects this line"
                 end
        unsupported(number, raw, "skinparam", Unsupported::Reason::OutOfScope, detail)
      when text.starts_with?('<') && (i = style(text, raw, number, lines, index))
        return i
      when m = C4_SPRITE.match(text)
        @elements << SpriteDecl.new(number, raw, m[1], m[2])
      when m = /\A(hide|show)?[ \t\n\x0B\f\r\x{00A0}]*footbox\z/i.match(text)
        if verb = m[1]?
          footbox_command(verb.downcase == "show")
        else
          unsupported(number, raw, "footbox", Unsupported::Reason::OutOfScope,
            "a bare footbox crashes the reference implementation, which then " \
            "draws the source as a class diagram (T98)")
        end
      when m = /\Afootbox[ \t\n\x0B\f\r\x{00A0}]*(on|off)\z/i.match(text)
        footbox_command(m[1].downcase == "on")
      when m = /\A(hide|show)[ \t\n\x0B\f\r\x{00A0}]+(.+)\z/i.match(text)
        hide_show(m[1], m[2], raw, number)
      when text =~ /\Ascale[ \t\n\x0B\f\r\x{00A0}]/i
        return nil unless scale(text, raw, number)
      when text =~ /\Askin[ \t\n\x0B\f\r\x{00A0}]+[\w.]+\z/i
        unsupported(number, raw, "skin", Unsupported::Reason::NotImplemented,
          "a skin restyles the whole diagram and moves its geometry (T81); " \
          "burl draws in its own theme")
      else
        return nil
      end
      index
    end

    private def skinparam(key, value, raw, number, warning = nil)
      @skinparams[key] = value
      @normalized_skinparams[Skinparam.normalize(key)] = value
      @elements << Skinparam.new(number, raw, key, value, Skinparam.layout?(key, value), warning)
      resolve_footbox
    end

    # A block, read the way `CommandSkinParamMultilines` and `SkinLoader`
    # read it. It ends where the brace depth returns to zero; a nested
    # `name {` pushes a prefix and `}` pops it, and each parameter's key
    # is the prefixes concatenated with its own name, with no separator.
    #
    # An unterminated block is refused whole, as one element holding
    # every line it claimed: the reference implementation reads the rest
    # of the source as part of it and then rejects the diagram (T92).
    # Stopping at the frame's `@end` line keeps `@enduml` out of it.
    private def skinparam_block(name, raw, number, lines, index) : Int32
      depth = 1
      close = nil
      j = index
      while j < lines.size
        s = lines[j].strip
        break if s.starts_with?("@end")
        depth += 1 if s.ends_with?('{')
        depth -= 1 if s.ends_with?('}')
        if depth <= 0
          close = j
          break
        end
        j += 1
      end

      unless close
        unsupported(number, ([raw] + lines[index...j]).join("\n"), "skinparam",
          Unsupported::Reason::OutOfScope,
          "an unterminated skinparam block; the reference implementation " \
          "rejects the diagram")
        return j
      end

      stack = [] of String
      stack << name if name
      k = index
      in_comment = false
      while k < close
        line = lines[k]
        s = line.strip
        k += 1
        if in_comment
          in_comment = false if s.includes?("'/")
          next
        end
        next if s.empty? || s.starts_with?("'")
        if s.starts_with?("/'")
          in_comment = true unless s.includes?("'/")
          next
        end
        if s == "}"
          stack.pop?
        elsif (m = SKINPARAM_BLOCK_LINE.match(s)) && m[2]?
          stack << m[1]
        elsif m && (v = m[3]?)
          skinparam(stack.join + m[1], v.strip, line, source_line(k - 1))
        else
          unsupported(source_line(k - 1), line, s.split(/[ \t\n\x0B\f\r\x{00A0}]+/).first,
            Unsupported::Reason::OutOfScope,
            "not a skinparam line: a block line is a name and a value, " \
            "`name {`, or `}`; the reference implementation rejects the block")
        end
      end

      closing = lines[close]
      unless closing.strip == "}"
        unsupported(source_line(close), closing, closing.strip.split(/[ \t\n\x0B\f\r\x{00A0}]+/).first,
          Unsupported::Reason::OutOfScope,
          "a block's closing line is discarded by the reference implementation, " \
          "so what is written before its `}` is never set")
      end
      close + 1
    end

    # `<style> ... </style>`. C4's two blocks are recorded as a
    # `StyleBlock`. Any other block is read into the diagram's style sheet
    # (plan 1354 S12c): a style block changes geometry (T82, T83), and the
    # layout draws what it reads or refuses it by name (`Render::SeqStyle`).
    # Only a sequence diagram reaches this: a description diagram refuses a
    # `<style>` line by its own name, and a state diagram reads it itself.
    # None of its lines is read as anything else -- its `participant {` is
    # a selector, not a declaration. A second `<style>` closes the block as
    # `</style>` does (T84), and a line starting with `'` is dropped
    # (`CommandStyleMultilinesCSS`, read at a00eddaf). A one-line block
    # (`CommandStyleSingleLineCSS`'s characters) is read too; 1.2026.3's
    # text art rejects it (T85, T86), so the text-art path refuses it
    # (`Txt::Classic`). Returns nil when the line is not a `<style` form.
    private def style(text, raw, number, lines, index) : Int32?
      if text =~ /\A<style>\z/i
        j = index
        while j < lines.size
          s = lines[j].strip
          break if s.starts_with?("@end")
          if s =~ /\A<\/?style>\z/i
            # C4's two blocks, closed by `</style>`, are recorded as
            # themselves; any other block is read into the sheet.
            if s =~ /\A<\/style>\z/i && (selector = C4_STYLES[lines[index...j].map(&.strip)]?)
              @elements << StyleBlock.new(number, ([raw] + lines[index..j]).join("\n"), selector)
              return j + 1
            end
            body = lines[index...j].map(&.strip).reject(&.starts_with?('\''))
            read_style(body, ([raw] + lines[index..j]).join("\n"), number)
            return j + 1
          end
          j += 1
        end
        unsupported(number, ([raw] + lines[index...j]).join("\n"), "<style>",
          Unsupported::Reason::OutOfScope,
          "an unterminated <style> block; the reference implementation rejects the diagram")
        j
      elsif m = text.match(STYLE_ONE_LINE)
        @style_one_line << number
        read_style([m[1]], raw, number)
        index
      elsif text =~ /\A<style>.*<\/style>\z/i
        unsupported(number, raw, "<style>", Unsupported::Reason::OutOfScope,
          "a one-line <style> holding a character outside the one-line form's, unmeasured")
        index
      elsif text =~ /\A<style[ \t\n\x0B\f\r\x{00A0}]*\w+[ \t\n\x0B\f\r\x{00A0}]*=/i
        unsupported(number, raw, "<style>", Unsupported::Reason::OutOfScope,
          "an imported style reads a file or a URL, which is out of scope as !include is")
        index
      end
    end

    # `CommandStyleSingleLineCSS`'s pattern: the characters a one-line
    # block may hold.
    STYLE_ONE_LINE = /\A<style>([-#.\w \t\x{00A0};:{}]+)<\/style>\z/i

    # One block's lines into the sheet, or its parse error refused, as the
    # jar rejects the diagram (`StyleParsingException`).
    private def read_style(body : Array(String), source : String, number : Int32) : Nil
      @style_lines << number
      @style_sheet.read(body)
    rescue e : StyleSheet::Error
      unsupported(number, source, "<style>", Unsupported::Reason::OutOfScope, "an error in a <style> block: #{e.message}")
    end

    private def footbox_command(show : Bool)
      @footbox_command = show
      resolve_footbox
    end

    # `SequenceDiagram.isShowFootbox`: `style strictuml` hides it whatever
    # else says, then a `skinparam footbox` value decides (anything but
    # `hide` shows it), and only then the commands. Recomputed on every
    # line that can move it, so the last word is the diagram's.
    private def resolve_footbox
      style = @normalized_skinparams["style"]?
      footbox = @normalized_skinparams["footbox"]?
      @footbox = if style && style.compare("strictuml", case_insensitive: true) == 0
                   false
                 elsif footbox
                   footbox.compare("hide", case_insensitive: true) != 0
                 else
                   @footbox_command
                 end
    end

    # A `hide`/`show` that is not about the footbox (Paul, 2026-10-04:
    # "Implement all now"). The forms a sequence diagram accepts are read:
    # `unlinked` and `stereotype` into `@hides`, last line winning, and
    # the ones that change nothing are accepted and dropped, like `hide
    # footbox` they leave no element. #339's "refuse rather than draw
    # wrong" now rests on the renderer honouring `Diagram#hides` (plan 193,
    # slice 5). A qualified form (`hide Foo members`, `hide <<S>>
    # stereotype`, `hide empty members`) is read by its last word, the
    # portion: the reference implementation ignores the qualifier in a
    # sequence diagram, so `hide <<S>> stereotype` hides every stereotype,
    # even one that is not `<<S>>`, and `hide Zed stereotype` does too
    # with no `Zed` in the diagram (07, T135-T137). Anything else is not
    # sequence syntax at all.
    private def hide_show(verb, what, raw, number)
      hide = verb.downcase == "hide"
      case what
      when HIDE_UNLINKED
        @hides = Hides.new(hide, @hides.stereotype?)
      when HIDE_STEREOTYPE
        @hides = Hides.new(@hides.unlinked?, hide)
      when HIDE_NO_EFFECT
        # Accepted, and nothing to record (07, T110-T112, T132-T134).
      when KNOWN_HIDE
        # Qualified: only the portion counts (07, T135-T137).
        if HIDE_STEREOTYPE.matches?(what.split(/[ \t\n\x0B\f\r\x{00A0}]+/).last)
          @hides = Hides.new(@hides.unlinked?, hide)
        end
      else
        unsupported(number, raw, "#{verb} #{what}", Unsupported::Reason::OutOfScope,
          "not a hide a sequence diagram accepts; the reference implementation " \
          "draws the source as a class diagram instead (T113, T114)")
      end
    end

    # Returns false when the line is not a `scale` command at all, so
    # `dispatch` goes on to read it as something else.
    private def scale(text, raw, number) : Bool
      value = text.sub(/\Ascale[ \t\n\x0B\f\r\x{00A0}]+/i, "")
      numbers = if m = /\Ascale[ \t\n\x0B\f\r\x{00A0}]+([0-9.]+)(?:[ \t\n\x0B\f\r\x{00A0}]*\/[ \t\n\x0B\f\r\x{00A0}]*([0-9.]+))?\z/i.match(text)
                  factor = m[1].to_f?
                  divisor = m[2]?.try(&.to_f?)
                  if factor == 0 || divisor == 0
                    unsupported(number, raw, "scale", Unsupported::Reason::NotImplemented,
                      "Scale cannot be zero, and the reference implementation rejects it (T73)")
                    return true
                  end
                  [m[1], m[2]?].compact
                elsif m = SCALE_FORMS.each.compact_map(&.match(text)).first?
                  [m[1], m[2]?].compact
                else
                  return false
                end
      if numbers.any? { |n| n.to_f?.nil? }
        unsupported(number, raw, "scale", Unsupported::Reason::NotImplemented,
          "not a number; the reference implementation rejects it")
      else
        @elements << Scale.new(number, raw, value)
      end
      true
    end

    # A `!pragma` line, handed over by `preprocessor` (area 09) before it
    # refuses a `!` line: `CommandPragma`'s grammar, `!pragma WS+ name
    # (WS+ value)?`, recorded as a `Pragma`. Refused where the oracle
    # refuses: a name that is not `[A-Za-z_][A-Za-z_0-9]*` (T128), any
    # `graphviz_dot` (renamed to `layout`, T97, T98), and a `layout` or
    # `svgsize` with no value, which the oracle dereferences and fails on
    # (probed: exit 200 for both).
    private def pragma(number, raw, text)
      m = /\A!pragma[ \t\n\x0B\f\r\x{00A0}]+([A-Za-z_][A-Za-z_0-9]*)(?:[ \t\n\x0B\f\r\x{00A0}]+(.*))?\z/i.match(text)
      unless m
        return unsupported(number, raw, "!pragma", Unsupported::Reason::OutOfScope,
          "a pragma is `!pragma name [value]`, the name a letter or `_` then " \
          "letters, digits or `_`; the reference implementation rejects this line")
      end
      name = m[1].downcase
      value = m[2]?.try(&.strip).presence
      if name == "graphviz_dot"
        unsupported(number, raw, "!pragma", Unsupported::Reason::OutOfScope,
          "the reference implementation rejects graphviz_dot: " \
          "\"This directive has been renamed to '!pragma layout ...'\"")
      elsif value.nil? && (name == "layout" || name == "svgsize")
        unsupported(number, raw, "!pragma", Unsupported::Reason::OutOfScope,
          "`!pragma #{name}` needs a value; the reference implementation fails without one")
      else
        @elements << Pragma.new(number, raw, name, value)
      end
    end
  end
end
