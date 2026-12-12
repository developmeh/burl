# resolved_calls ENTRY.cr ROOT (plan 2459, slice 5): type-checks the
# program ENTRY.cr with the compiler's own semantic pass and prints what the
# pass resolved for every call written in a file under ROOT: the receiver's
# type, the methods the call reaches, and the type of each argument and of
# each value pasted into a string argument.
#
# It measures; nothing in codeql-cr is built on it. README.md beside this
# file says how to build and run it, and what the measurement found.
#
# One fact per line, tab separated, each printed once, sorted:
#
#   call   FILE LINE COL NAME source|macro RECEIVER TARGETS
#   arg    FILE LINE COL NAME INDEX CLASS TYPE|open|closed TEXT
#   piece  FILE LINE COL NAME INDEX PIECE CLASS TYPE|open|closed FIXED TEXT
#
# FILE is relative to ROOT. NAME is the called method's. TARGETS are the
# methods the call reaches, ` ; ` between them, each as OWNER#NAME@FILE,
# where FILE starts `src:` under ROOT, `std:` in the standard library and
# `lib:` in another library. A `piece` is one value pasted into argument
# INDEX; FIXED is `const:CLASS` when the value is a constant, with the
# class of the node the constant is set to.
#
# This reads the compiler's internals, which change between Crystal
# versions without notice. It is written against Crystal 1.21.0.

# The command-line layer pulls in the doc generator, which needs a shard.
# The compiler's core names one enum of it.
class Crystal::Command
  enum Exit
    OK          = 0
    FAILURE     = 1
    USAGE_ERROR = 1
    CODE_ERROR  = 1
  end
end

require "compiler/crystal/annotatable"
require "compiler/crystal/program"
require "compiler/crystal/compiler"
require "compiler/crystal/config"
require "compiler/crystal/crystal_path"
require "compiler/crystal/error"
require "compiler/crystal/exception"
require "compiler/crystal/loader"
require "compiler/crystal/macros"
require "compiler/crystal/progress_tracker"
require "compiler/crystal/semantic"
require "compiler/crystal/syntax"
require "compiler/crystal/types"
require "compiler/crystal/util"
require "compiler/crystal/warnings"
require "compiler/crystal/tools/dependencies"
require "compiler/crystal/tools/formatter"
require "compiler/crystal/semantic/*"
require "compiler/crystal/macros/*"
require "compiler/crystal/codegen/*"

class Facts < Crystal::Visitor
  getter rows = Set(String).new
  getter typed_defs = 0
  @yielding = Set(UInt64).new

  # The directories `require` searches, each with `std` if it holds the
  # standard library and `lib` if not.
  @libraries : Array({String, String})

  def initialize(@root : String)
    @libraries = Crystal::CrystalPath.default_paths.map do |dir|
      dir = File.expand_path(dir) + "/"
      {dir, File.exists?(dir + "prelude.cr") ? "std" : "lib"}
    end
  end

  # Where the source has `node`: for code a macro wrote, where the macro
  # was called.
  private def place(node : Crystal::ASTNode) : String?
    loc = node.location.try &.expanded_location
    return nil unless loc
    file = loc.filename.as?(String)
    return nil unless file && file.starts_with?(@root)
    "#{file[@root.size..]}\t#{loc.line_number}\t#{loc.column_number}"
  end

  # The name a security query's row prints for a value (`describe` in
  # ql/lib/SecuritySyntax.qll), so that a fact can be matched to a row.
  private def text(node : Crystal::ASTNode) : String
    case node
    when Crystal::Var, Crystal::InstanceVar, Crystal::ClassVar, Crystal::Global
      node.name
    when Crystal::Path
      node.names.join("::")
    when Crystal::StringLiteral
      %("#{node.value}").gsub(/\s/, " ")
    when Crystal::NumberLiteral
      node.value
    when Crystal::StringInterpolation
      %("...\#{...}...")
    when Crystal::Call
      args = node.args.empty? && node.named_args.nil? ? "" : "(...)"
      if obj = node.obj
        "#{text(obj)}.#{node.name}#{args}"
      else
        "#{node.name}#{args}"
      end
    else
      "<#{node.class.name.lchop("Crystal::")}>"
    end
  end

  # The type the pass gave `node`, and after `|` whether a value of that
  # type can hold text of someone's choosing: `closed` for a number, a
  # Bool, nil, an enum or a union of those, `open` for anything else.
  private def type_of(node : Crystal::ASTNode) : String
    type = node.type?
    return "?|?" unless type
    "#{type}|#{closed?(type) ? "closed" : "open"}"
  end

  private def closed?(type : Crystal::Type) : Bool
    case type
    when Crystal::UnionType
      type.union_types.all? { |t| closed?(t) }
    when Crystal::IntegerType, Crystal::FloatType, Crystal::BoolType, Crystal::NilType, Crystal::EnumType
      true
    else
      false
    end
  end

  # The file a method is written in, with where that file lives in front
  # instead of a path that differs from one machine to the next.
  private def home(d : Crystal::Def) : String
    file = d.location.try(&.expanded_location).try(&.filename.as?(String))
    return "?" unless file
    return "src:#{file[@root.size..]}" if file.starts_with?(@root)
    @libraries.each do |dir, label|
      return "#{label}:#{file[dir.size..]}" if file.starts_with?(dir)
    end
    file
  end

  private def macro_written?(node : Crystal::ASTNode) : Bool
    !!node.location.try(&.filename.is_a?(Crystal::VirtualFile))
  end

  private def argument(at : String, call : Crystal::Call, index : String, arg : Crystal::ASTNode)
    @rows << "arg\t#{at}\t#{call.name}\t#{index}\t#{arg.class.name.lchop("Crystal::")}\t#{type_of(arg)}\t#{text(arg)}"
    # A string handed to a C function is wrapped in a `to_unsafe` call.
    string = arg
    if arg.is_a?(Crystal::Call) && arg.name == "to_unsafe" && (inner = arg.obj)
      string = inner
    end
    if string.is_a?(Crystal::StringInterpolation)
      string.expressions.each_with_index do |piece, i|
        next if piece.is_a?(Crystal::StringLiteral)
        fixed = ""
        if piece.is_a?(Crystal::Path)
          if const = piece.target_const
            fixed = "const:#{const.value.class.name.lchop("Crystal::")}"
          end
        end
        @rows << "piece\t#{at}\t#{call.name}\t#{index}\t#{i}\t#{piece.class.name.lchop("Crystal::")}\t#{type_of(piece)}\t#{fixed}\t#{text(piece)}"
      end
    end
  end

  def visit(node : Crystal::Call)
    if at = place(node)
      receiver = node.obj.try { |o| o.type?.try(&.to_s) || "?" } || "-"
      targets = node.target_defs.try(&.map { |d|
        "#{d.owner}##{d.name}@#{home(d)}"
      }.uniq!.sort!.join(" ; ")) || "?"
      written = macro_written?(node) ? "macro" : "source"
      @rows << "call\t#{at}\t#{node.name}\t#{written}\t#{receiver}\t#{targets}"
      node.args.each_with_index { |a, i| argument(at, node, i.to_s, a) }
      node.named_args.try &.each { |n| argument(at, node, n.name, n.value) }
    end
    if expanded = node.expanded
      expanded.accept(self)
    end
    # A method that yields is typed once per call that passes it a block,
    # and that copy hangs on the call alone; no type lists it.
    node.target_defs.try &.each do |d|
      typed(d) if d.block_arity && @yielding.add?(d.object_id)
    end
    true
  end

  # A Def met while walking is the method as written, which the pass does
  # not type. Its typed copies are walked one by one, from `typed`.
  def visit(node : Crystal::Def)
    false
  end

  # How the pass writes a default value into the copy of a method made for a
  # call that left the argument out.
  def visit(node : Crystal::AssignWithRestriction)
    node.assign.accept(self)
    false
  end

  # A proc literal holds its code as a Def, which the pass types in place.
  def visit(node : Crystal::ProcLiteral)
    node.def.body.accept(self)
    false
  end

  def visit(node : Crystal::ASTNode)
    if node.is_a?(Crystal::ExpandableNode)
      node.expanded.try &.accept(self)
    end
    true
  end

  def typed(d : Crystal::Def)
    @typed_defs += 1
    d.args.each &.default_value.try(&.accept(self))
    d.body.accept(self)
  end

  def types(type : Crystal::Type) : Nil
    if type.is_a?(Crystal::NamedType) || type.is_a?(Crystal::Program) || type.is_a?(Crystal::FileModule)
      type.types?.try &.each_value { |inner| types(inner) }
    end
    if type.is_a?(Crystal::GenericType)
      type.each_instantiated_type { |instance| types(instance) }
    end
    types(type.metaclass) if type.metaclass != type
    if type.is_a?(Crystal::DefInstanceContainer)
      type.def_instances.each_value { |d| typed(d) }
    end
    # A class with subclasses is called through its virtual type, which keeps
    # typed methods of its own.
    virtual = type.virtual_type
    if virtual != type && virtual.is_a?(Crystal::DefInstanceContainer)
      virtual.def_instances.each_value { |d| typed(d) }
    end
  end
end

entry = File.expand_path(ARGV[0])
root = File.expand_path(ARGV[1]) + "/"
compiler = Crystal::Compiler.new
compiler.no_codegen = true
compiler.no_cleanup = true
compiler.color = false
started = Time.instant
result = compiler.compile(Crystal::Compiler::Source.new(entry, File.read(entry)), "resolved-calls-out")
checked = Time.instant
facts = Facts.new(root)
result.node.accept(facts)
facts.types(result.program)
result.program.file_modules.each_value { |m| facts.types(m) }
facts.rows.to_a.sort!.each { |r| puts r }
STDERR.puts "resolved_calls: #{entry}: type-check #{(checked - started).total_seconds.round(1)} s, walk #{(Time.instant - checked).total_seconds.round(1)} s, #{facts.typed_defs} typed methods, #{facts.rows.size} facts"
