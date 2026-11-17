module PlantUML::Preproc
  # A line and the source line it is charged to: a refusal names the line
  # of the diagram's own source that led to it, whether the text came
  # from that line, an included file or a procedure's body.
  record Line, text : String, origin : Int32

  # What `!include` reads: a local file relative to the including one,
  # or a bundled standard-library file. Returns the text and the folder
  # a nested `!include` in it resolves against, or nil when there is no
  # such file.
  alias Resolver = Proc(String, String?, {String, String?}?)

  # `tim/TContext.java` at `149874a`, for the subset of 09 S12: it runs a
  # body of lines through the iterators (comments, function and procedure
  # bodies, `!if`, `!while`, `!foreach`, assignments, in that order) and
  # expands each plain line that comes out (`applyFunctionsAndVariables`).
  class Context
    getter result = [] of Line
    getter functions : Functions
    # Every builtin a call reached, by name: what the text art asks of an
    # expansion it cannot see (`Txt::Classic.blockers`).
    getter called = Set(String).new
    # The source line of the top-level line being run: what a generated
    # line, or an error, is charged to.
    getter origin = 0
    # The warnings the preprocessor adds (`TContext.getPreprocessingArtifact`),
    # in the order raised: a variable declared without `$`
    # (`Eater.checkVariableStartsWithDollar`, upstream 8ae9ef41).
    getter warnings = [] of Array(String)
    @pending_add : String? = nil
    # How many bundled-library `!include <...>`s are running. Their lines
    # raise no warning: see `warn_without_dollar`.
    @stdlib = 0

    def initialize(@resolver : Resolver, @dir : String? = nil)
      @functions = Functions.new
    end

    # ---- classification (`text/TLineType.java`) ----------------------

    enum Kind
      Plain
      AffectationDefine
      Affectation
      Assert
      If
      Ifdef
      Undef
      Ifndef
      Else
      Elseif
      Endif
      While
      Endwhile
      Foreach
      Endforeach
      DeclareReturnFunction
      DeclareProcedure
      EndFunction
      Return
      LegacyDefine
      LegacyDefinelong
      Theme
      Include
      IncludeDef
      Import
      Startsub
      Endsub
      Includesub
      Log
      DumpMemory
      CommentSimple
      CommentLongStart
      Option
    end

    WS    = %q([ \t\n\x0B\f\r\x{00A0}]*)
    WS1   = %q([ \t\n\x0B\f\r\x{00A0}]+)
    IDENT = %q([\p{L}_][\p{L}_0-9]*)

    private def self.kw(word : String) : Regex
      Regex.new("\\A#{WS}#{word}\\b", Regex::Options::IGNORE_CASE)
    end

    CLASSES = [
      {Kind::LegacyDefine, Regex.new("\\A#{WS}!define#{WS1}#{IDENT}\\(", Regex::Options::IGNORE_CASE)},
      {Kind::LegacyDefinelong, Regex.new("\\A#{WS}!definelong#{WS1}#{IDENT}\\b", Regex::Options::IGNORE_CASE)},
      {Kind::AffectationDefine, Regex.new("\\A#{WS}!define#{WS1}#{IDENT}\\b", Regex::Options::IGNORE_CASE)},
      {Kind::Affectation, Regex.new("\\A#{WS}!#{WS}(local|global)?#{WS}\\$?#{IDENT}#{WS}\\??=", Regex::Options::IGNORE_CASE)},
      {Kind::Ifdef, kw("!ifdef")}, {Kind::Undef, kw("!undef")}, {Kind::Ifndef, kw("!ifndef")},
      {Kind::Assert, kw("!assert")}, {Kind::If, kw("!if")},
      {Kind::DeclareReturnFunction, Regex.new("\\A#{WS}!(unquoted\\s|final\\s)*function#{WS1}\\$?#{IDENT}", Regex::Options::IGNORE_CASE)},
      {Kind::DeclareProcedure, Regex.new("\\A#{WS}!(unquoted\\s|final\\s)*procedure#{WS1}\\$?#{IDENT}", Regex::Options::IGNORE_CASE)},
      {Kind::Else, kw("!else")}, {Kind::Elseif, kw("!elseif")}, {Kind::Endif, kw("!endif")},
      {Kind::While, kw("!while")}, {Kind::Endwhile, kw("!endwhile")},
      {Kind::Foreach, kw("!foreach")}, {Kind::Endforeach, kw("!endfor")},
      {Kind::EndFunction, Regex.new("\\A#{WS}!end#{WS}(function|definelong|procedure)\\b", Regex::Options::IGNORE_CASE)},
      {Kind::Return, kw("!return")}, {Kind::Theme, kw("!theme")},
      {Kind::Include, Regex.new("\\A#{WS}!include#{WS}(url|_many|_once)?\\b", Regex::Options::IGNORE_CASE)},
      {Kind::IncludeDef, kw("!includedef")}, {Kind::Import, kw("!import")},
      {Kind::Startsub, kw("!startsub")}, {Kind::Endsub, kw("!endsub")}, {Kind::Includesub, kw("!includesub")},
      {Kind::Log, kw("!log")}, {Kind::DumpMemory, kw("!dump_memory")}, {Kind::Option, kw("!option")},
    ]

    COMMENT1     = Regex.new("\\A#{WS}'")
    COMMENT2     = Regex.new("\\A#{WS}/'.*'/#{WS}\\z")
    COMMENT_LONG = Regex.new("\\A#{WS}/'")

    def self.kind(s : String) : Kind
      return Kind::CommentSimple if COMMENT1.matches?(s) || COMMENT2.matches?(s)
      return Kind::CommentLongStart if COMMENT_LONG.matches?(s) && !s.includes?("'/")
      return Kind::Plain unless s.includes?('!')
      CLASSES.each { |(k, re)| return k if re.matches?(s) }
      Kind::Plain
    end

    # `StringLocated.removeInnerComment`.
    def self.remove_inner_comment(s : String) : String
      trim = Preproc.java_trim(s.tr("\t", " "))
      if trim.starts_with?("/'") && (idx = s.index("'/"))
        return special_inner(s[idx + 2..])
      end
      if trim.ends_with?("'/") && (idx = s.rindex("/'"))
        return special_inner(s[0, idx])
      end
      return special_inner(s) if trim.includes?("/'''") && trim.includes?("'''/")
      s
    end

    private def self.special_inner(s : String) : String
      raise Error.new("a /''' ... '''/ comment inside a line") if s.includes?("/'''")
      s
    end

    # ---- running a body (`executeLines`) -------------------------------

    # Where one `execute` is in its body: the line, the loop jumps so far
    # (`CodeIteratorImpl.countJump`), and a skipped loop's nesting, which
    # `CodeIteratorWhile` and `CodeIteratorForeach` keep per `peek`.
    class Scan
      property cur = 0
      getter? top : Bool
      property jumps = 0
      property wlevel = 0
      property flevel = 0

      def jump(to : Int32) : Nil
        @jumps += 1
        raise Error.new("a preprocessor loop of more than 999 rounds (Infinite loop?)") if @jumps > 999
        @cur = to
      end

      def initialize(@top)
      end
    end

    # Runs `body` against `mem`. A return function's body stops at its
    # first `!return` that runs, and that value comes back.
    def execute(mem : Memory, body : Array(Line), ftype : Symbol?, special : Bool = false) : Value?
      scan = Scan.new(ftype.nil? && mem.is_a?(Global))
      while s = pull(mem, body, scan)
        r = execute_one(mem, s, ftype, special)
        return r if r
        scan.cur += 1
      end
      nil
    end

    # The next line the iterator chain hands up: every line a layer takes
    # on the way (comments, declarations, conditionals, loops,
    # assignments) is acted on by that layer, in the chain's order, and
    # the scan moves past it.
    private def pull(mem : Memory, body : Array(Line), scan : Scan) : Line?
      while scan.cur < body.size
        raw = body[scan.cur]
        @origin = raw.origin if scan.top?
        next if comment(body, scan, Context.kind(raw.text))
        # CodeIteratorInnerComment
        s = Line.new(Context.remove_inner_comment(raw.text), raw.origin)
        k = Context.kind(s.text)
        raise Error.new("!#{k.startsub? ? "startsub" : "endsub"}") if k.startsub? || k.endsub?
        consumed = declaration(mem, s, k) || conditional_layer(mem, s, k) || while_layer(mem, s, k, scan) ||
                   foreach_layer(mem, s, k, scan)
        if consumed
          scan.cur += 1
          next
        end
        if k.affectation?
          affectation(mem, s)
          scan.cur += 1
          next
        end
        return s
      end
      nil
    end

    # CodeIteratorLongComment, CodeIteratorShortComment.
    private def comment(body : Array(Line), scan : Scan, k : Kind) : Bool
      if k.comment_long_start?
        while scan.cur < body.size && !Preproc.java_trim(body[scan.cur].text).ends_with?("'/")
          scan.cur += 1
        end
        scan.cur += 1
        return true
      end
      return false unless k.comment_simple?
      scan.cur += 1
      true
    end

    # CodeIteratorReturnFunction, then CodeIteratorProcedure: a body being
    # collected takes every line to its end; a declaration opens one.
    private def declaration(mem : Memory, s : Line, k : Kind) : Bool
      if (p = @functions.pending) && p.return_function?
        if k.end_function?
          raise Error.new("a !function with no !return (This function does not have any !return directive)") unless p.contains_return?
          @functions.end_pending
        else
          p.add_body(s, k)
        end
        return true
      end
      if k.declare_return_function?
        declare(mem, s, :return_function)
        return true
      end
      if (p = @functions.pending) && p.procedure?
        k.end_function? ? @functions.end_pending : p.add_body(s, k)
        return true
      end
      return false unless k.declare_procedure?
      declare(mem, s, :procedure)
      true
    end

    # CodeIteratorIf, then CodeIteratorLegacyDefine.
    private def conditional_layer(mem : Memory, s : Line, k : Kind) : Bool
      if k.if? || k.ifdef? || k.ifndef? || k.else? || k.elseif? || k.endif?
        conditional(mem, s, k)
        return true
      end
      return true if mem.ifs.last? && !mem.all_ifs_on?
      raise Error.new(Preproc.java_trim(s.text).split(/[ \t\x{00A0}]/).first) if k.legacy_define? || k.legacy_definelong?
      false
    end

    # CodeIteratorWhile.
    private def while_layer(mem : Memory, s : Line, k : Kind, scan : Scan) : Bool
      if (w = mem.whiles.last?) && w.skip?
        if k.while?
          scan.wlevel += 1
        elsif k.endwhile?
          scan.wlevel -= 1
          if scan.wlevel == -1
            mem.whiles.pop
            scan.wlevel = 0
          end
        end
        return true
      end
      if k.while?
        e = Eater.new(Preproc.java_trim(s.text))
        e.skip_spaces
        expect_lower(e, "!while", s)
        e.skip_spaces
        tokens = Expr.tokens(e)
        raise Error.new("a !while with no expression (Missing expression)") if tokens.empty?
        w = Memory::While.new(tokens, scan.cur)
        w.skip = true unless Expr.evaluate(tokens, self, mem).to_bool
        mem.whiles << w
        return true
      end
      return false unless k.endwhile?
      w = mem.whiles.last? || raise Error.new("an !endwhile with no !while")
      if Expr.evaluate(w.tokens, self, mem).to_bool
        scan.jump(w.position)
      else
        mem.whiles.pop
      end
      true
    end

    # CodeIteratorForeach.
    private def foreach_layer(mem : Memory, s : Line, k : Kind, scan : Scan) : Bool
      if (f = mem.foreachs.last?) && f.skip?
        if k.foreach?
          scan.flevel += 1
        elsif k.endforeach?
          scan.flevel -= 1
          if scan.flevel == -1
            mem.foreachs.pop
            scan.flevel = 0
          end
        end
        return true
      end
      if k.foreach?
        f = foreach(mem, s, scan.cur)
        mem.put(f.name, Value.str(f.items[0]), :global) unless f.skip?
        mem.foreachs << f
        return true
      end
      return false unless k.endforeach?
      f = mem.foreachs.last? || raise Error.new("an !endfor with no !foreach")
      f.index += 1
      if f.index >= f.items.size
        mem.foreachs.pop
      else
        mem.put(f.name, Value.str(f.items[f.index]), :global)
        scan.jump(f.position)
      end
      true
    end

    private def expect_lower(e : Eater, word : String, s : Line) : Nil
      e.expect(word)
    rescue Error
      raise Error.new("a preprocessor directive not written in lower case (#{Preproc.java_trim(s.text).split(/\s/).first})")
    end

    private def conditional(mem : Memory, s : Line, k : Kind) : Nil
      case k
      when .if?
        on = false
        if mem.all_ifs_on?
          e = Eater.new(s.text)
          e.skip_spaces
          expect_lower(e, "!if", s)
          e.skip_spaces
          on = expression(e, mem).to_bool
        end
        mem.ifs << Memory::If.new(on)
      when .elseif?
        c = mem.ifs.last? || raise Error.new("an !elseif with no !if (No if related to this elseif)")
        c.on = false
        unless c.burnt?
          e = Eater.new(s.text)
          e.skip_spaces
          expect_lower(e, "!elseif", s)
          e.skip_spaces
          if expression(e, mem).to_bool
            c.on = true
            c.burnt = true
          end
        end
      when .else?
        c = mem.ifs.last? || raise Error.new("an !else with no !if (No if related to this else)")
        c.on = !c.burnt?
      when .endif?
        mem.ifs.pop? || raise Error.new("an !endif with no !if (No if related to this endif)")
      else
        raise Error.new(k.ifdef? ? "!ifdef" : "!ifndef")
      end
    end

    # `eatExpression`: JSON data is outside the subset.
    def expression(e : Eater, mem : Memory) : Value
      raise Error.new("JSON data in a preprocessor expression") if e.peek == '{' || e.peek == '['
      tokens = Expr.tokens(e)
      raise Error.new("a preprocessor line with no expression (Missing expression)") if tokens.empty?
      Expr.evaluate(tokens, self, mem)
    end

    private def foreach(mem : Memory, s : Line, cur : Int32) : Memory::Foreach
      e = Eater.new(Preproc.java_trim(s.text))
      e.skip_spaces
      expect_lower(e, "!foreach", s)
      e.skip_spaces
      name = e.varname
      warn_without_dollar(name)
      e.skip_spaces
      e.expect("in")
      e.skip_spaces
      v = expression(e, mem)
      items = v.array || raise Error.new("a !foreach over something that is not a list")
      f = Memory::Foreach.new(name, items, cur)
      f.skip = true if items.empty?
      f
    end

    # A variable declared without `$` (`!x =`, `!global x ?=`, `!foreach x
    # in`) warns in two lines, before the `?=` test, so it warns even when
    # the variable is already set (`Eater.checkVariableStartsWithDollar`,
    # @ a00eddaf, 1.2026.10). 1.2026.10 warns wherever the line comes from,
    # and its bundled library declares every variable with `$` (upstream
    # 4c5d4f76). The shard's vendored `stdlib/c4` is 1.2026.8's and still
    # declares four without it, so a bundled-library line raises nothing
    # here; `preproc_warning_spec.cr` fails once that copy is re-vendored
    # (plan 1354, M10), and this exemption comes off then.
    private def warn_without_dollar(name : String) : Nil
      return if name.starts_with?('$') || @stdlib > 0
      @warnings << ["This diagram is using the variable '#{name}' declared without '$', which is deprecated and will be removed in the future.",
                    "You should use '$#{name}' instead in your diagram."]
    end

    private def affectation(mem : Memory, s : Line) : Nil
      e = Eater.new(Preproc.java_trim(s.text))
      e.skip_spaces
      e.expect('!')
      e.skip_spaces
      name = e.varname
      scope = case name.downcase
              when "local"  then :local
              when "global" then :global
              end
      if scope
        e.skip_spaces
        if e.peek == '?' || e.peek == '='
          scope = nil
        else
          name = e.varname
        end
      end
      warn_without_dollar(name)
      e.skip_spaces
      conditional = e.try('?')
      e.expect('=')
      return if conditional && mem.get(name)
      e.skip_spaces
      mem.put(name, expression(e, mem), scope)
    end

    # ---- one line (`executeOneLineNotSafe`) ----------------------------

    private def execute_one(mem : Memory, s : Line, ftype : Symbol?, special : Bool) : Value?
      k = Context.kind(s.text)
      case
      when k.include?
        execute_include(mem, s)
      when k.includesub?, k.theme?, k.include_def?, k.import?, k.dump_memory?, k.assert?, k.option?, k.undef?, k.affectation_define?
        raise Error.new(Preproc.java_trim(s.text).split(/[ \t\x{00A0}]/).first)
      when ftype != :return_function && k.plain?
        add_plain(mem, s)
      when ftype == :return_function && k.return?
        if special
          e = Eater.new(s.text)
          e.skip_spaces
          expect_lower(e, "!return", s)
          e.skip_spaces
          return expression(e, mem)
        end
      when ftype == :return_function && k.plain?
        expand_line(mem, s)
      when ftype.nil? && k.end_function?
        # TContext builds an error and drops it (09 T138).
      when k.log?
        e = Eater.new(Preproc.java_trim(s.text))
        e.skip_spaces
        expect_lower(e, "!log", s)
        e.skip_spaces
        apply(mem, e.rest)
      when s.text.matches?(/\A\s+\z/)
      else
        raise Error.new("a preprocessor line it cannot place (Compile Error #{ftype} #{k})")
      end
      nil
    end

    private def add_plain(mem : Memory, s : Line) : Nil
      lines = expand_line(mem, s) || return
      if pre = @pending_add
        lines[0] = Line.new(pre + lines[0].text, lines[0].origin)
        @pending_add = nil
      end
      lines.each { |l| @result << Line.new(l.text, @origin) }
    end

    # `applyFunctionsAndVariablesInternal`: `Pragma.legacyReplaceBackslashNByNewline`
    # is true at `149874a`, so a line break in the expansion splits it, as
    # Java's `String.split` does (trailing empty pieces dropped).
    private def expand_line(mem : Memory, s : Line) : Array(Line)?
      r = apply(mem, s.text) || return nil
      # Java returns the string itself when there is nothing to split.
      pieces = [r]
      if r.includes?('\n')
        pieces = r.split('\n')
        while pieces.last? == ""
          pieces.pop
        end
      end
      raise Error.new("a preprocessor line that expands to nothing (Fatal parsing error)") if pieces.empty? && @pending_add
      pieces.map { |p| Line.new(p, s.origin) }
    end

    # ---- declarations -------------------------------------------------

    private def declare(mem : Memory, s : Line, type : Symbol) : Nil
      e = Eater.new(Preproc.java_trim(s.text))
      e.skip_spaces
      e.expect('!')
      unquoted = false
      final = false
      while e.peek == 'u' || (e.peek == 'f' && e.peek2 == 'i')
        if e.peek == 'u'
          e.expect("unquoted")
          unquoted = true
        else
          e.expect("final")
          final = true
        end
        e.skip_spaces
      end
      e.expect(type == :procedure ? "procedure" : "function")
      e.skip_spaces
      fn = UserFunction.declare(self, mem, e, s, unquoted, type)
      @functions.declare(fn, final)
    end

    # ---- !include ------------------------------------------------------

    private def execute_include(mem : Memory, s : Line) : Nil
      e = Eater.new(Preproc.java_trim(s.text))
      e.skip_spaces
      expect_lower(e, "!include", s)
      if e.peek == 'u'
        raise Error.new("!includeurl")
      elsif e.peek == '_'
        e.expect('_')
        e.peek == 'm' ? e.expect("many") : e.expect("once")
      end
      e.skip_spaces
      what = apply(mem, e.rest) || raise Error.new("a procedure call in an !include")
      raise Error.new("an !include of a part of a file (#{what})") if what.includes?('!')
      raise Error.new("an !include of a URL (#{what})") if what.starts_with?("http://") || what.starts_with?("https://")
      found = @resolver.call(what, @dir) || raise Error.new("an !include of something missing (cannot include #{what})")
      text, dir = found
      saved = @dir
      @dir = dir
      bundled = what.starts_with?('<')
      @stdlib += 1 if bundled
      begin
        execute(mem, Context.included_lines(text, s.origin), nil)
      ensure
        @dir = saved
        @stdlib -= 1 if bundled
      end
    end

    # An included file's lines: past a `---` YAML header
    # (`ReadLineWithYamlHeader`), and only the first diagram's body when
    # the file holds `@startuml` (`DiagramDetector.extractFromFile`).
    def self.included_lines(text : String, origin : Int32) : Array(Line)
      lines = PlantUML.source_lines(text).map { |l| l.lchop('\u{FEFF}') }
      if (first = lines.first?) && first.strip == "---"
        stop = lines.index(1) { |l| l.strip == "---" } || lines.size - 1
        lines = lines[(stop + 1)..]
      end
      if start = lines.index { |l| l.strip.downcase.starts_with?("@start") }
        stop = lines.index(start + 1) { |l| l.strip.downcase.starts_with?("@end") } || lines.size
        lines = lines[(start + 1)...stop]
      end
      lines.map { |l| Line.new(l, origin) }
    end
  end
end
