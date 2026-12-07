module PlantUML::Render
  # What this layout draws of a diagram as a whole and of its heads; an
  # element kind's own refusals live with its tile. Slice 5 (title,
  # legend, footbox) and slice 6 (glyph heads) lift these.
  module DiagramChecks
    # What the oracle reads as creole, escapes or links: a text holding one
    # may be drawn otherwise than as written, which no slice draws yet.
    # Two kinds:
    #
    # - the characters every creole form, tag, escape and link starts
    #   with;
    # - `//text//` on one line, at least one character between, matched
    #   lazily: italic in 1.2026.8 in every element kind measured (label,
    #   note, participant, group, alt, else, divider, ref, delay), a URL's
    #   `//` included (`http://x.org/a//b` draws `x.org/a` italic). A lone
    #   `//`, `////`, `a////b` and a pair split by a line break draw as
    #   written (lane-puml-creolegap, 2026-10-15).
    CREOLE = %r{[*_~<>\[\]"\\#|^]|//[^\n]+?//}

    # `%name(` for a builtin 1.2026.8 registers that PRE-A's expander does
    # not implement (PREA-6): `Preproc::Builtins::REGISTERED`, the jar's 74,
    # less its `IMPLEMENTED`, the 17 the C4 chain calls. The expander runs
    # on any source with a registered call (`Preproc.wanted?`). It evaluates
    # the 17 before the parser reads the line (`%true()` draws `1`,
    # `%version()` `1.2026.10`, as the picture oracle does). For the other 57 it
    # refuses the diagram at that line ("the preprocessor builtin %upper"),
    # then reads the source unexpanded. So this predicate meets such a call
    # only in a diagram already refused. It is the layout's guard, so that
    # the call is never drawn as written.
    PREPROCESSOR_CALL = Regex.new("(?:" +
                                  (Preproc::Builtins::REGISTERED.map(&.[0]) - Preproc::Builtins::IMPLEMENTED.keys).map { |n| Regex.escape(n) }.join("|") +
                                  ")\\(")

    # A text this layout does not draw as 1.2026.8 does: creole, an
    # escape, a link, or a preprocessor call. Every "creole or an escape"
    # refusal asks this.
    def self.creole?(text : String) : Bool
      text.matches?(CREOLE) || preprocessor_call?(text)
    end

    # 11 S25: the four characters of `CREOLE` that 1.2026.10 draws as
    # written in a message's label, a note, a participant's name and a
    # divider, apart from the forms below: a lone `_` (`data_version`,
    # `a__b`), a `#` inside a line (`Blocks#append`), a lone `"`
    # (`say "hi"`) and any `>` (`a -> b`, `a >> b`; every tag the reader
    # knows starts with a `<`, which stays refused).
    PLAIN = /[_#">]/

    # What those characters take part in, in one line, that the jar reads
    # as markup or that was not measured: a closed `__…__` (underlined;
    # `____` unmeasured), a `#` at the line's start (a numbered list,
    # `1. lead`; unmeasured after blanks) and an entity (`&#65;` draws `A`;
    # `&#x…;` unmeasured). A `""` that no monospace run closes is the
    # fourth (`PLAIN_PAIR`), asked of what the runs leave.
    PLAIN_LINE_MARKUP = /__.*?__|\A[ \t]*#|&#/
    PLAIN_PAIR        = "\"\""

    # A `[[…]]` link, which `Creole.link_line` and `link_label` judge by
    # their own rules (an entity in a link's target is refused there, by
    # name), so the line's check reads the line without it.
    LINK_SPAN = /\[\[.*?\]\]/

    # Does one line hold a form of `PLAIN_LINE_MARKUP` outside its links?
    def self.plain_line_markup?(line : String) : Bool
      line.gsub(LINK_SPAN, "").matches?(PLAIN_LINE_MARKUP)
    end

    # `creole?` for a place that draws `PLAIN`'s characters as written,
    # over a text with no monospace run in it.
    def self.plain_creole?(text : String) : Bool
      return true if text.each_line.any? { |l| plain_line_markup?(l) } || text.includes?(PLAIN_PAIR)
      creole?(text.gsub(PLAIN, ""))
    end

    # The same, for a place that also reads a monospace run (a divider, a
    # group's and an else's label, a legend's line, the title and the
    # chrome; 11 S24): beside a run it is `creole?` of the unwrapped text,
    # because what a run's text does with `PLAIN`'s characters is
    # unmeasured.
    def self.plain_or_run_creole?(text : String) : Bool
      return creole?(MonoLine.unwrapped(text)) if text.matches?(Creole::MONOSPACED)
      plain_creole?(text)
    end

    # A call to one of 1.2026.8's builtins that the shard's preprocessor
    # does not implement (`PREPROCESSOR_CALL`). A builtin PRE-A implements
    # is expanded before the layout reads the text. Text art refuses
    # preprocessor calls by its own rule (`Txt::Classic.text_blockers`,
    # txt/blockers.cr: any registered `%name(`, which it also calls a guard,
    # or `%name%`), and refuses diagrams whose expansion called a builtin
    # 1.2026.3's text art answers differently. The two layers act on
    # different outputs, so neither refuses what the other draws.
    def self.preprocessor_call?(text : String) : Bool
      text.matches?(PREPROCESSOR_CALL)
    end

    # What 1.2026.8 reads as markup in a box title, narrower than `CREOLE`
    # (lane-puml-creolegap, 2026-10-16). Read off the jar's creole command
    # patterns (`klimt/creole/command/*`, `FontStyle`) and checked against
    # 1.2026.8 on about 200 box titles. Master draws every box title as
    # written, so its EQ is "literal" and its DIFF is "markup":
    #
    # - escapes `\n \t \\ \l \r \~` (`a\b`, `\`, `a\`, `C:\dir`, `\*` are
    #   literal); a decimal entity (`&#65;`; hex `&#x263A;` is literal); a
    #   `[[link]]`; a closed `**`, `__`, `--`, `~~`, `""` or `//` pair; `~`
    #   before punctuation or `<` (`~a`, `~1`, `~ a`, `~~`, `~|` literal);
    # - at the start, a bullet (`*` runs then non-`*` to the end: `*a`,
    #   `* a`, `**a`; `*a*`, `**`, `*a*b` literal), `#` with anything after
    #   it, and a `|` with another `|` later (`|a`, `| a` literal);
    # - the tags the creole commands match: a style tag (`b i u w s strike
    #   del plain back`, any case, an optional `:colour`) with something
    #   after it; `<color`, `<size`, `<font`, `<img`, `<qrcode` with `[\s:]`
    #   and an argument; `<math>`/`<latex>` pairs; `<space:N>`; an emoji
    #   `<:x:>`, icon `<&x>` or sprite `<$x>`; `<U+XXXX>` (four or more hex
    #   digits); `<<x>>`; a closed `<sub>` or `<sup>`. Literal: `<x>`,
    #   `<br>`, `< b >`, `a < b > c`, `<b >x`, `<COLOR:red>`, `<Size:9>`,
    #   `<sub>x`, `<b>` alone, `<text:x>y`;
    # - a preprocessor call.
    BOX_TITLE_MARKUP = Regex.union(
      /\\[ntlr\\~]|&#\d+;|\[\[.*?\]\]/,
      /\*\*[^\n]+?\*\*|__[^\n]+?__|--[^\n]+?--|~~[^\n]+?~~|""[^\n]+?""|\/\/[^\n]+?\/\//,
      /~[^A-Za-z0-9~\s|]/,
      /\A\*+[^*]+\z|\A#.|\A\|.*\|/,
      /(?i:<(?:b|i|u|w|s|strike|del|plain|back)(?::[^>]+)?>)./,
      /<color[\s:]+(?:#[0-9a-fA-F]{1,6}|#?\w+)\s*>|<size[\s:]+\d+\s*>|<font[\s:]+[^>]+>/,
      /<img[\s:]+[^>{}]+(?:\{scale=[0-9.]+\})?>|<qrcode[\s:]+[^>{}]+[^>]*>|<math>.+?<\/math>|<latex>.+?<\/latex>|<space:\d+\/?>/,
      /<(?:#\w+)?:[0-9a-z][0-9_a-z]*:[^>]*>|<(?:#\w+)?&[-\w]+[^>]*>|<(?:#\w+)?\$[-\p{L}0-9_\/]+[^>]*>/,
      /<U\+[0-9A-Fa-f]{4,}>|<<.+?>>|<su[bp]>.*?<\/su[bp]>/,
    )

    def self.box_title_creole?(text : String) : Bool
      text.matches?(BOX_TITLE_MARKUP) || preprocessor_call?(text)
    end

    # Where a text's own lines are read for creole line marks, as well as
    # for `--struck--` (`creole_marks?`).
    enum LineMarks
      # An else's `[label]` and the label of a group other than `group`:
      # the oracle draws `= h` or `----` there as written.
      None
      # A delay's text: headings and dotted rules, read untrimmed.
      Delay
      # A message's, a return's, a ref's or a participant's text, and a
      # `group`'s label.
      Block
      # A note's text, which also takes `--`, `---`, `..` and any line
      # between `..` and `..`.
      Note
      # A divider's label: its headings are drawn (11 S27) and a lone `=`
      # is text, so only a strike-through is refused.
      Divider
    end

    # `--` then at least one character then `--`, on one line: struck
    # through in every element measured. `--`, `--s`, `s--` and a pair
    # split by a `\n` are drawn as written (burl-44, 2026-10-11, 12
    # element kinds on 1.2026.3 and 1.2026.8, which agree).
    STRIKE = /--.+?--/

    # `..title..`, a dotted rule with a title, when the title has no `.`
    # (`....` has an empty one).
    DOTTED = /\A\.\.[^.]*\.\.\z/

    # Creole made of `-`, `=` and `.`, which `CREOLE` has no character
    # for: `--struck--`, and, where `marks` says so, a whole line that is
    # a heading (two or more characters starting with `=`, leading blanks
    # aside; but a delay keeps them, so `... = h...` is drawn as written
    # and `...= h...` bold) or a rule (`----`, or `..title..` with no `.`
    # in its title: `....`, `..x..`, `.. x ..`, where `.....` and
    # `..x.y..` are text). Each is drawn styled or as a rule by the
    # oracle, and by no slice yet; as written, it would be a wrong
    # picture.
    def self.creole_marks?(text : String, marks : LineMarks, split : Bool = true) : Bool
      (split ? text.split(/\\n|\n/) : [text]).any? do |line|
        next true if line.matches?(STRIKE)
        # Leading blanks are dropped, except from a delay's text.
        h = marks.delay? ? line : line.lstrip
        heading = h.size > 1 && h.starts_with?('=')
        s = line.strip
        case marks
        in .none?    then false
        in .delay?   then heading || line.matches?(DOTTED)
        in .block?   then heading || s == "----" || s.matches?(DOTTED)
        in .note?    then heading || s.matches?(/\A(?:-{2,}|\.\.|\.\..*\.\.)\z/)
        in .divider? then false
        end
      end
    end

    # The skinparams some slice draws, as normalised keys
    # (`Skinparam.normalize`). Each tile kind's file accepts its own with
    # `accept_skinparam`; any other is refused by name.
    ACCEPTED_SKINPARAMS = Set(String).new

    # Checks a slice registers that need the whole diagram and its
    # `Context` at once (plan 318 slice 3: what no hook of a tile can see,
    # such as a self-message meeting a bar). Each raises `Refused`.
    CONTEXT_CHECKS = [] of Context -> Nil

    def self.accept_skinparam(normalized : String) : Nil
      ACCEPTED_SKINPARAMS << normalized
    end

    def self.check(d : Diagram) : Nil
      raise Refused.new("an incomplete or refused diagram") unless d.renderable?
      FontSizes.check(d)
      MessageTile.strict?(d)
      TextAlignment.check(d)
      Shadowing.check(d)
      Skin.check(d)
      d.skinparams.each_key do |key|
        next if ACCEPTED_SKINPARAMS.includes?(Skinparam.normalize(key)) || Skin.drawn?(key) || Skin.ignored?(key)
        raise Refused.new("skinparam #{key}")
      end
      SkinPosition.check(d)
      sprites = Sprite.declared(d)
      UnlinkedFold.columns(d).each { |p| participant(p, d.hides.stereotype?, sprites) }
    end

    private def self.participant(p : Participant, hide_stereotype : Bool, sprites : Hash(String, String)) : Nil
      p.boxes.each do |b|
        # A box's stereotype selects its colours and is never drawn, and its
        # inline colour fills it (RND-3a, plan 318 note 549).
        BoxFrame.colour(b)
        # A box title's creole is drawn (`BoxTitle`, CR-4); what is left,
        # by `box_title_creole?`, is refused by name.
        BoxTitle.lines(b.label, BoxFrame::TITLE_SIZE, b.line_number)
      end
      raise Refused.new("a participant's link", p.line_number) if p.url
      Heads.check_stereotype(p) unless hide_stereotype
      # A named or hex colour is drawn (`Paints#head`); a gradient and the
      # other forms quirk 42 names are refused, by `Colour.parse`.
      p.color.try { |c| Colour.parse(c, "a participant's colour", p.line_number) }
      # A display's lines and a name's `\n`s are drawn (formal-spec 11, CR-3),
      # each line read as creole, a heading included; what the subset does
      # not hold is refused by `Creole.pieces` and, for a line that is not
      # a heading, by `creole_marks?` (strike-through, a rule) as before.
      p.name.split(/\\n|\n/).each do |l|
        # A `----` or `====` line is a separator row (11 S26), measured in
        # a `participant`'s box alone. In another kind's name, and in a
        # name of one line, it stays refused.
        if Heads.separator(l)
          next if p.kind.participant? && p.name.matches?(/\\n|\n/)
          raise Refused.new("creole strike-through, a heading or a separator in a participant name", p.line_number)
        end
        Creole.pieces(l, Constants::PARTICIPANT_SIZE, "participant name", p.line_number, headings: true, sprites: sprites, plain_chars: true)
        text = (m = Creole::HEADING.match(l)) ? m[2] : l
        raise Refused.new("creole strike-through, a heading or a separator in a participant name", p.line_number) if DiagramChecks.creole_marks?(text, DiagramChecks::LineMarks::Block)
      end
    end
  end
end
