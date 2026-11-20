# The producer for `checks.burl-spec-clash`: every def in every file a
# spec suite compiles out of its `spec/` directory, keyed by the scope it
# is defined in and the parameter list Crystal tells overloads apart by.
#
# Usage: specclash <repo-root> <suite-dir>...
#
# Prints tab-separated rows on stdout, one per file examined and one per
# def found:
#
#     F  <suite>  <file>
#     D  <suite>  <scope>  <signature>  <file>  <line>  <kind>
#
# `<kind>` is `filelocal` for a top-level `private def`, `abstract` for
# an abstract one, `wraps` for a def that calls `previous_def`, and `def`
# otherwise. The first two are listed so the count is of what was read;
# the rule skips them. Paths are repo-relative. `specclash-rules.sh`
# groups the D rows; this file only reads.
#
# ## Why the compiler's parser and not a grep
#
# A clash is a property of *where* a def sits: `us_select!` inside
# `class App` inside `module Burl::UI` is a different method from one at
# the top level. Finding the enclosing class means matching every `end`
# in the file against its opener, and in Crystal `if`, `while`, `case`,
# `begin` and every `do` block open one too. The parser does that
# exactly, and it ships with the compiler, so this costs one `require`.
#
# ## The signature, as measured rather than recalled
#
# Run on Crystal 1.19.1 (2026-10-31), with two defs of one name in one
# class and a call to see which one answers. The second def REPLACED the
# first when they differed only in:
#
#   - the names of positional parameters (`x : Int64` and `y : Int64`);
#   - the return type (`: Bool` and `: Nil` -- the case that cost the
#     red check: `us_select!` in `unreadable_note_select_spec.cr`);
#   - `private`, inside a class;
#   - the default value (`x = 1` and `x = 2`);
#   - whitespace inside a type (`Array(Int32)` and `Array( Int32 )`);
#   - how one type is spelled: `Int32?` and `Int32 | Nil`, `Int64` and
#     `::Int64`, `Int32 | String` and `String | Int32`, `Note` and
#     `Burl::Note` inside `module Burl`, and any of these inside a
#     generic's arguments (burl-support's break pass, re-measured).
#
# Both stayed callable, as separate overloads, when they differed in a
# type restriction, the number of parameters (`us_frame!` against
# `us_frame!(dt : Float64)`), the names of named-only parameters after a
# `*`, whether a block is taken, `self.` against an instance method, and
# the free variables of a `forall`. So a signature here keeps exactly the
# second list and drops the first, and a type is keyed by its AST rather
# than its text (`SpecClash.type_key`).
#
# A def that calls `previous_def` is a replacement too, but not a silent
# one: it runs the def it replaced. `Settings.write_text` is wrapped that
# way by `settings_atomic_spec.cr` and `settings_lock_spec.cr`, and both
# wrappers run. So each row says whether it wraps, and the rule decides.
#
# ## Which way it fails
#
# **Toward missing a clash**, in four known places:
#
#   - A def written by a macro (`{% for %}`, a `macro` that expands to
#     `def`) is not a def until the compiler expands it, and the parser
#     never does. Macro bodies are skipped.
#   - A def with a default and one without, otherwise alike
#     (`f(x : Int32)` and `f(x : Int32 = 3)`), are separate overloads to
#     the compiler and separate signatures here. The measurement above
#     found `f(1)` answered by the later one, so the first is dead
#     either way; this does not report it.
#   - Scope is lexical: `class App` inside `module Burl::UI` is
#     `Burl::UI::App`. An alias that names the same type another way is
#     two scopes here.
#   - Only files under the suite's `spec/` are read. A spec that reopens a
#     class with a def of the same name and parameters as one in `src/`
#     replaces the product's method in the spec binary, and this check
#     does not see it (burl-support's break pass; outside plan 281's AC).
#
# It can invent one in one place: a type in a parameter is keyed by its
# last name, so `A::Note` and `B::Note` read as one type. That refuses a
# pair of real overloads rather than passing a real clash, and resolving
# the name properly would need the compiler's semantic pass. A generic's
# own name is keyed as written, so `A::Box(T)` and `B::Box(T)` stay
# apart (`SpecClash.type_key`).
#
# A file this cannot parse, or a relative require into `spec/` that
# resolves to nothing, exits 1 rather than being skipped: a file left out
# is a population quietly smaller than the suite.
require "compiler/crystal/syntax"

module SpecClash
  include Crystal

  record DefRow, scope : String, signature : String, line : Int32, kind : String

  TOP = "(top-level)"

  def self.restriction(arg : Arg) : String
    r = arg.restriction
    r ? type_key(r) : "_"
  end

  # One spelling per type, as far as the parser can tell: a path by its
  # last name, a union by its members flattened and sorted (`T?` parses as
  # `T | ::Nil`), a metaclass by its type's key, a generic by its parts.
  # Anything else keeps its text.
  #
  # A generic's own name is the exception to "a path by its last name".
  # Crystal keeps `Tuple(Int32)`, `::Tuple(Int32)` and `M::Box(Int32)`
  # beside `Box(Int32)` as separate overloads, so the name is keyed as
  # written, `::` included. Measured on 1.21.0 (2026-11-20, by counting
  # `TypeNode#methods` after two defs). The parser writes the literals
  # `{Int32, String}` and `{a: Int32}` as `::Tuple(...)` and
  # `::NamedTuple(...)`, and Crystal agrees: a literal replaces a def
  # spelled `::Tuple(...)` and is kept apart from one spelled
  # `Tuple(...)`. The arguments are keyed like any other type, since
  # `Array(Int32)` and `Array(::Int32)` replace. Named arguments are keyed
  # by name and sorted, because `NamedTuple(a: Int32, b: String)` and
  # `NamedTuple(b: String, a: Int32)` replace too.
  def self.type_key(t : ASTNode) : String
    case t
    when Crystal::Path
      t.names.last
    when Union
      union_members(t).map { |m| type_key(m) }.uniq.sort.join("|")
    when Metaclass
      "#{type_key(t.name)}.class"
    when Generic
      args = t.type_vars.map { |v| type_key(v) }
      if named = t.named_args
        args += named.map { |n| "#{n.name}:#{type_key(n.value)}" }.sort
      end
      "#{t.name.to_s.gsub(/\s+/, "")}(#{args.join(",")})"
    else
      t.to_s.gsub(/\s+/, "")
    end
  end

  def self.union_members(t : ASTNode) : Array(ASTNode)
    t.is_a?(Union) ? t.types.flat_map { |m| union_members(m) } : [t] of ASTNode
  end

  def self.signature(d : Def) : String
    positional = [] of String
    named = [] of String
    splat = d.splat_index
    d.args.each_with_index do |a, i|
      default = a.default_value ? "=" : ""
      if splat && i == splat
        # A bare `*` takes no splat, only starts the named-only list, so
        # it is a different list from `*args`.
        positional << (a.name.empty? ? "*" : "*#{restriction(a)}")
      elsif splat && i > splat
        named << "#{a.external_name}:#{restriction(a)}#{default}"
      else
        positional << "#{restriction(a)}#{default}"
      end
    end
    parts = positional + named.sort
    if (ds = d.double_splat)
      parts << "**#{restriction(ds)}"
    end
    if (ba = d.block_arg)
      parts << "&#{restriction(ba)}"
    elsif d.block_arity
      parts << "&_"
    end
    name = (rcv = d.receiver) ? "#{rcv}.#{d.name}" : d.name
    "#{name}(#{parts.join(",")})"
  end

  class Walker
    getter defs = [] of DefRow
    getter requires = [] of String

    def walk(node : ASTNode?, scope : Array(String)) : Nil
      case node
      when Expressions
        node.expressions.each { |e| walk(e, scope) }
      when ClassDef
        walk(node.body, nest(scope, node.name))
      when ModuleDef
        walk(node.body, nest(scope, node.name))
      when EnumDef
        inner = nest(scope, node.name)
        node.members.each { |m| walk(m, inner) }
      when VisibilityModifier
        exp = node.exp
        if exp.is_a?(Def)
          # Only a top-level `private def` is file-local. Inside a class
          # the measurement above found it replaces like any other.
          record_def(exp, scope, filelocal: scope.empty? && node.modifier.private?)
        else
          walk(exp, scope)
        end
      when Def
        record_def(node, scope)
      when Require
        @requires << node.string
      else
        # Calls (`describe ... do`), macros and everything else. A def
        # cannot be declared inside a block, and a macro body is text.
      end
    end

    private def nest(scope : Array(String), name : Path) : Array(String)
      name.global? ? name.names.dup : scope + name.names
    end

    private def record_def(d : Def, scope : Array(String), filelocal = false) : Nil
      line = d.location.try(&.line_number) || 0
      kind = if filelocal
               "filelocal"
             elsif d.abstract?
               "abstract"
             elsif d.calls_previous_def?
               "wraps"
             else
               "def"
             end
      @defs << DefRow.new(scope.empty? ? TOP : scope.join("::"), SpecClash.signature(d), line, kind)
    end
  end

  # The files a relative require names, if it points into `spec_dir`;
  # nil when it points elsewhere (`../src/...`, a shard), which is not
  # this check's population. Crystal's lookup: `./x` is `x.cr` or
  # `x/x.cr`, `./d/*` every `.cr` in `d`, `./d/**` every one beneath it.
  def self.resolve(req : String, from : String, spec_dir : String) : Array(String)?
    return nil unless req.starts_with?("./") || req.starts_with?("../")
    base = ::Path[from].parent.join(req).normalize.to_s
    return nil unless base == spec_dir || base.starts_with?("#{spec_dir}/")
    if base.ends_with?("/**")
      return Dir.glob("#{base}/*.cr").sort
    elsif base.ends_with?("/*")
      return Dir.glob("#{base}.cr").sort
    end
    plain = base.ends_with?(".cr") ? base : "#{base}.cr"
    return [plain] if File.file?(plain)
    nested = "#{base}/#{File.basename(base)}.cr"
    return [nested] if File.file?(nested)
    [] of String
  end

  def self.run(root : String, suites : Array(String)) : Int32
    Dir.cd(root)
    suites.each do |suite|
      spec_dir = "#{suite}/spec"
      queue = Dir.glob("#{spec_dir}/**/*_spec.cr").sort
      seen = Set(String).new
      until queue.empty?
        file = queue.shift
        next if seen.includes?(file)
        seen << file
        walker = Walker.new
        begin
          parser = Parser.new(File.read(file))
          parser.filename = file
          walker.walk(parser.parse, [] of String)
        rescue ex : Crystal::SyntaxException
          STDERR.puts "specclash: cannot parse #{file}: #{ex.message}"
          return 1
        end
        puts "F\t#{suite}\t#{file}"
        walker.defs.each do |row|
          puts "D\t#{suite}\t#{row.scope}\t#{row.signature}\t#{file}\t#{row.line}\t#{row.kind}"
        end
        walker.requires.each do |req|
          found = resolve(req, file, spec_dir)
          next unless found
          if found.empty?
            STDERR.puts "specclash: #{file} requires #{req.inspect}, which names no file under #{spec_dir}"
            return 1
          end
          queue.concat(found)
        end
      end
    end
    0
  end
end

if ARGV.size < 2
  STDERR.puts "usage: specclash <repo-root> <suite-dir>..."
  exit 2
end
exit SpecClash.run(ARGV[0], ARGV[1..])
