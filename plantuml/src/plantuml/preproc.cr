require "json"
require "./preproc/value"
require "./preproc/eater"
require "./preproc/expression"
require "./preproc/memory"
require "./preproc/functions"
require "./preproc/builtins"
require "./preproc/context"
require "./preproc/apply"

module PlantUML
  # The preprocessor, for the subset C4-PlantUML's sequence chain uses
  # (formal-spec 09 S12; plan 318, PRE-A): `!include` of a local file or of
  # the bundled C4 standard library, variables, `!if`, functions and
  # procedures, `!while`, `!foreach` and 17 builtins, as 1.2026.8 runs
  # them. The expansion is what `plantuml --preproc` prints, line for
  # line; each line keeps the source line it is charged to. Anything
  # outside the subset raises `Preproc::Error`, naming it.
  module Preproc
    # The bundled standard library, read when the shard is built: each
    # file of `stdlib/c4` under its name as `!include <C4/X>` asks for it,
    # lower-cased as `Stdlib.getPumlResource` matches it.
    C4            = {{ read_file("#{__DIR__}/../../stdlib/c4/c4.puml") }}
    C4_CONTEXT    = {{ read_file("#{__DIR__}/../../stdlib/c4/c4_context.puml") }}
    C4_CONTAINER  = {{ read_file("#{__DIR__}/../../stdlib/c4/c4_container.puml") }}
    C4_COMPONENT  = {{ read_file("#{__DIR__}/../../stdlib/c4/c4_component.puml") }}
    C4_SEQUENCE   = {{ read_file("#{__DIR__}/../../stdlib/c4/c4_sequence.puml") }}
    C4_DYNAMIC    = {{ read_file("#{__DIR__}/../../stdlib/c4/c4_dynamic.puml") }}
    C4_DEPLOYMENT = {{ read_file("#{__DIR__}/../../stdlib/c4/c4_deployment.puml") }}
    STDLIB        = {
      "c4/c4" => C4, "c4/c4_context" => C4_CONTEXT, "c4/c4_container" => C4_CONTAINER,
      "c4/c4_component" => C4_COMPONENT, "c4/c4_sequence" => C4_SEQUENCE,
      "c4/c4_dynamic" => C4_DYNAMIC,
      "c4/c4_deployment" => C4_DEPLOYMENT,
    }

    # What an `!include` names: `<lib/name>` from the bundled library;
    # anything else a file, relative to the including file's folder, read
    # through `read_local` (nil when local includes are not available).
    def self.resolver(read_local : Proc(String, String?, {String, String?}?)? = nil) : Resolver
      Resolver.new do |what, dir|
        if what.starts_with?('<') && what.ends_with?('>')
          key = what[1...-1].downcase.rchop(".puml")
          STDLIB[key]?.try { |t| {t, nil.as(String?)} } ||
            raise Error.new("an !include of a library file the shard does not bundle (#{what})")
        elsif what.starts_with?('[') && what.ends_with?(']')
          raise Error.new("an !include of #{what}")
        else
          r = read_local || raise Error.new("an !include of a local file where no files can be read (#{what})")
          r.call(what, dir)
        end
      end
    end

    # A local file reader over the file system: `what` relative to `dir`
    # (or the working directory), its folder for what it includes.
    def self.files : Proc(String, String?, {String, String?}?)
      ->(what : String, dir : String?) do
        path = Path[what].absolute? ? Path[what] : Path[dir || Dir.current].join(what)
        File.file?(path) ? {File.read(path), path.parent.to_s.as(String?)} : nil
      end
    end

    # The expansion of `lines` (a diagram's, `@startuml` to `@enduml`),
    # each charged to its source line, numbered from 1.
    def self.expand(lines : Array(String), resolver : Resolver = resolver, dir : String? = nil, called : Set(String)? = nil, warnings : Array(Array(String))? = nil) : Array(Line)
      ctx = Context.new(resolver, dir)
      body = merge_lines(lines)
      begin
        ctx.execute(Global.new, body, nil)
      rescue e : Error
        e.line ||= ctx.origin if ctx.origin > 0
        raise e
      end
      called.try(&.concat(ctx.called))
      warnings.try(&.concat(ctx.warnings))
      split_breaklines(ctx.result)
    end

    # Whether `lines` use the preprocessor at all: a line whose first
    # non-blank character is `!`, other than `!pragma` (which 1.2026.8
    # passes to the diagram, 09 T157), or a call to a builtin it
    # registers. A source that does neither is read as it is written.
    # The lines asked are the joined ones the preprocessor reads, so a
    # call split by a continuation (`%true\` then `()`) is one.
    def self.wanted?(lines : Array(String)) : Bool
      merge_lines(lines).any? do |line|
        l = line.text
        t = java_trim(l)
        (t.starts_with?('!') && !PRAGMA.matches?(t)) || BUILTIN_CALL.matches?(l)
      end
    end

    # `ReadFilterMergeLines`, which 1.2026.8 runs on a diagram's lines
    # before its preprocessor: a line ending in one `\` (not `\\`, and
    # with nothing after it, not even a space) is joined, less the `\`,
    # to the next line `ReadFilterQuoteComment` lets through, and so on
    # while the joined line still ends in one. The joined line is
    # charged to the first. (The filter does not join inside a ditaa
    # diagram, which never reaches the shard.)
    def self.merge_lines(lines : Array(String)) : Array(Line)
      out = [] of Line
      i = 0
      while i < lines.size
        text = lines[i]
        origin = i + 1
        i += 1
        in_block = false
        while continued?(text)
          taken = nil
          while i < lines.size && taken.nil?
            l = lines[i]
            i += 1
            t = java_trim(l.gsub('\t', ' '))
            if in_block
              in_block = false if t.ends_with?("'/")
            elsif t.starts_with?('\'') || (t.starts_with?("/'") && t.ends_with?("'/"))
            elsif t.starts_with?("/'") && !t.includes?("'/")
              in_block = true
            else
              taken = remove_inner_comment(l)
            end
          end
          break unless taken
          text = text[0...-1] + taken
        end
        out << Line.new(text, origin)
      end
      out
    end

    # `StringUtils.endsWithBackslash`.
    private def self.continued?(text : String) : Bool
      text.ends_with?('\\') && !text.ends_with?("\\\\")
    end

    # `StringLocated.removeInnerComment`, on a line joined to a
    # continued one: a leading `/'...'/` or a trailing `/'...'/` goes,
    # and `/'''name'''/` goes anywhere.
    private def self.remove_inner_comment(s : String) : String
      t = java_trim(s.gsub('\t', ' '))
      if t.starts_with?("/'") && (k = s.index("'/"))
        remove_special_inner_comment(s[(k + 2)..])
      elsif t.ends_with?("'/") && (k = s.rindex("/'"))
        remove_special_inner_comment(s[0, k])
      else
        remove_special_inner_comment(s)
      end
    end

    private def self.remove_special_inner_comment(s : String) : String
      return s unless s.includes?("/'''") && s.includes?("'''/")
      s.gsub(/\/'''[-A-Za-z0-9_]*'''\//, "")
    end

    PRAGMA       = /\A!pragma(?:[ \t\n\x0B\f\r\x{00A0}]|\z)/i
    BUILTIN_CALL = Regex.new("(?:" + Builtins::REGISTERED.map { |(n, _)| Regex.escape(n) }.join("|") + ")\\(")

    # The expansion as `--preproc` prints it.
    def self.text(lines : Array(String), resolver : Resolver = resolver, dir : String? = nil) : String
      expand(lines, resolver, dir).join { |l| l.text + "\n" }
    end

    # `Jaws.mutateExpandsBreakline`: a line is split at every U+E103 not
    # inside `{{ ... }}`, the tail always kept.
    def self.split_breaklines(lines : Array(Line)) : Array(Line)
      lines.flat_map do |l|
        next [l] unless l.text.includes?(Builtins::BREAKLINE)
        chars = l.text.chars
        pieces = [] of Line
        pending = String::Builder.new
        level = 0
        chars.each_with_index do |c, j|
          level += 1 if c == '{' && chars[j + 1]? == '{'
          level -= 1 if c == '}' && chars[j + 1]? == '}'
          if level > 0
            pending << c
          elsif c == Builtins::BREAKLINE
            pieces << Line.new(pending.to_s, l.origin)
            pending = String::Builder.new
          else
            pending << c
          end
        end
        pieces << Line.new(pending.to_s, l.origin)
        pieces
      end
    end
  end
end
