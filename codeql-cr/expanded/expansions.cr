# expansions [--target TRIPLE] [-D FLAG]... ENTRY.cr ROOT (plan 2459, slice
# 9): type-checks the program ENTRY.cr with the compiler's own semantic pass
# and prints every macro expansion the pass made for code written in a file
# under ROOT: where it happened, which macro it was, and the exact text the
# compiler generated.
#
# The extractor never runs this. `codeql-cr-extractor expansions` reads
# what it prints and writes the expanded code to TRAP, apart from the code
# as written. README.md beside this file says how to build and run it, and
# what it cannot see.
#
# The first line printed is a header, and each line after it one expansion,
# as JSON:
#
#   {"codeql_cr_expansions":1,"crystal":"1.21.0","entry":"program.cr","target":"...","flags":["x"]}
#   {"id":1,"parent":null,"kind":"call","name":"getter","node":"Call",
#    "file":"src:program.cr","line":8,"column":3,"end_line":8,"end_column":13,
#    "macro":"std:object.cr","macro_line":412,"macro_column":3,
#    "text":"def name ...","vars":[],"def_nest":0,"fun_nest":0,"type_nest":1,
#    "mode":"normal","visibility":"public","pragmas":[],"count":1}
#
# `kind` is `call` for a macro call, `inline` for `{% %}` or `{{ }}` written
# outside a macro, `hook` for `inherited`, `included`, `extended`,
# `method_added` and `finished`, and `method_missing` for that macro.
# `file`, `line` and `column` are where the expanded node starts and
# `end_line` and `end_column` where it ends: the macro call, the inline
# macro node, the class or `include` that ran a hook, or the macro itself
# for `finished` and `method_missing`. When `parent` is an id, the node is
# in that expansion's text, `file` is null and the lines count in that text.
# A file starts `src:` under ROOT, `std:` in the standard library, `lib:` in
# another library and `abs:` anywhere else.
#
# A node that ends inside code the compiler pasted from somewhere else has
# its start for its end. `mode` is `normal`, `lib`, `lib_struct_or_union`
# or `enum` for where the text stands, and `def_body` for what
# `method_missing` generated as the body of the missing method.
#
# `vars` to `pragmas` are what the compiler's parser was given beside the
# text, so that another parser reads the text into the same tree. `pragmas`
# are the places where the compiler moves the parser's position back to
# written code: each is [OFFSET, [["push"] | ["pop"] | ["set", FILE, LINE,
# COLUMN], ...]]. `count` is how many times the compiler made this same
# expansion; a method typed for two receivers expands its macros twice.
#
# Expansions are printed in the order of where they start, a nested one
# after the one it is in, and numbered in that order.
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

require "json"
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

# One expansion as the compiler made it. `parent` is the index, in
# `Recorder#found`, of the expansion whose text the expanded node is in.
class Expansion
  getter parent : Int32?
  getter file : String?
  getter line : Int32
  getter column : Int32
  getter end_line : Int32
  getter end_column : Int32
  getter kind : String
  getter name : String
  getter node : String
  getter macro_location : Crystal::Location?
  getter text : String
  getter vars : Array(String)
  getter def_nest : Int32
  getter fun_nest : Int32
  getter type_nest : Int32
  getter mode : String
  getter visibility : String
  getter pragmas : Array({Int32, Array(Crystal::Lexer::LocPragma)})
  property count = 1
  property id = 0
  getter children = [] of Int32

  def initialize(@parent, @file, @line, @column, @end_line, @end_column, @kind, @name, @node,
                 @macro_location, @text, @vars, @def_nest, @fun_nest, @type_nest, @mode,
                 @visibility, @pragmas)
  end

  # Two expansions are the same one when a parser given either would read
  # the same tree at the same place.
  def key : String
    {parent, file, line, column, end_line, end_column, kind, name, node, text, vars,
     def_nest, fun_nest, type_nest, mode, visibility}.to_s
  end
end

class Recorder
  HOOKS = %w(inherited included extended method_added finished)

  getter found = [] of Expansion
  getter unplaced = 0
  @by_key = {} of String => Int32
  # The compiler names an expansion's text as the file of every node parsed
  # from it. A nested expansion finds the one it is in by that text, which
  # is the same String object, kept here so that its id is never reused.
  @by_text = {} of UInt64 => Int32
  @texts = [] of String

  private def same_file?(a, b) : Bool
    case a
    when String               then a == b
    when Crystal::VirtualFile then b.is_a?(Crystal::VirtualFile) && a.same?(b)
    else                           b.nil?
    end
  end

  # Whether the text's first word is `def`. The compiler asks the same of
  # what `method_missing` generated, to choose how to parse it.
  private def starts_with_def?(text : String) : Bool
    lexer = Crystal::Lexer.new(text)
    loop do
      token = lexer.next_token
      return token.keyword?(:def) unless token.type.newline? || token.type.space?
    end
  end

  def record(text : String, pragmas, the_macro : Crystal::Macro, node : Crystal::ASTNode,
             vars : Set(String), current_def, inside_type : Bool,
             mode : Crystal::Parser::ParseMode?, visibility : Crystal::Visibility) : Nil
    @texts << text
    start = node.location
    unless start
      @unplaced += 1
      return
    end
    fin = node.end_location || start
    # A node that ends in code the compiler pasted from elsewhere ends at
    # a place of another file. Its start is then written as its end.
    fin = start unless same_file?(fin.filename, start.filename)
    parent = nil
    file = nil
    case name = start.filename
    when String
      file = name
    when Crystal::VirtualFile
      parent = @by_text[name.source.object_id]?
    end
    unless parent || file
      @unplaced += 1
      return
    end

    inline = the_macro.body.same?(node)
    kind = if inline
             "inline"
           elsif the_macro.same?(node)
             the_macro.name == "method_missing" ? "method_missing" : "hook"
           elsif node.is_a?(Crystal::Call) && node.name == the_macro.name
             "call"
           elsif HOOKS.includes?(the_macro.name)
             "hook"
           else
             "call"
           end
    copied = [] of {Int32, Array(Crystal::Lexer::LocPragma)}
    pragmas.try &.each { |offset, list| copied << {offset, list.dup} }
    expansion = Expansion.new(parent, file, start.line_number, start.column_number,
      fin.line_number, fin.column_number, kind,
      # An inline macro has no name of its own: the compiler names it after
      # the node's address, which differs from run to run.
      inline ? "" : the_macro.name,
      node.class.name.lchop("Crystal::"),
      inline ? nil : the_macro.location,
      text, vars.to_a.sort!,
      current_def && !current_def.is_a?(Crystal::External) ? 1 : 0,
      current_def.is_a?(Crystal::External) ? 1 : 0,
      inside_type ? 1 : 0,
      # Only `method_missing` is parsed with no mode: as a whole method when
      # it wrote one, and as the body of the missing method when not.
      mode ? mode.to_s.underscore : (starts_with_def?(text) ? "normal" : "def_body"),
      visibility.to_s.underscore, copied)
    key = expansion.key
    if index = @by_key[key]?
      @found[index].count += 1
    else
      index = @found.size
      @found << expansion
      @by_key[key] = index
      parent.try { |p| @found[p].children << index }
    end
    @by_text[text.object_id] = index
  end
end

class Crystal::Program
  property expansion_recorder : Recorder? = nil
  @expansion_mode : Parser::ParseMode? = nil

  # Every expansion the compiler makes is parsed by the method below this
  # one: macro calls, inline macros, hooks and `method_missing`. This one
  # is the form that says how the text is to be parsed.
  def parse_macro_source(generated_source, macro_expansion_pragmas, the_macro, node, vars, current_def = nil, inside_type = false, inside_exp = false, mode : Parser::ParseMode = :normal, visibility : Visibility = :public)
    @expansion_mode = mode
    previous_def
  ensure
    @expansion_mode = nil
  end

  def parse_macro_source(generated_source, macro_expansion_pragmas, the_macro, node, vars, current_def = nil, inside_type = false, inside_exp = false, visibility : Visibility = :public, &)
    # The lexer empties the pragmas as it reads, so they are copied first.
    expansion_recorder.try &.record(generated_source, macro_expansion_pragmas, the_macro, node,
      vars, current_def, inside_type, @expansion_mode, visibility)
    previous_def(generated_source, macro_expansion_pragmas, the_macro, node, vars, current_def, inside_type, inside_exp, visibility) { |parser| yield parser }
  end
end

# Names a file by where it is: `src:` under the root, `std:` or `lib:` in a
# directory `require` searches, `abs:` anywhere else.
class Places
  @libraries : Array({String, String})

  def initialize(@root : String)
    @libraries = Crystal::CrystalPath.default_paths.map do |dir|
      dir = File.expand_path(dir) + "/"
      {dir, File.exists?(dir + "prelude.cr") ? "std" : "lib"}
    end
  end

  def under_root?(file : String) : Bool
    file.starts_with?(@root)
  end

  def name(file : String) : String
    return "src:#{file[@root.size..]}" if under_root?(file)
    @libraries.each do |dir, kind|
      return "#{kind}:#{file[dir.size..]}" if file.starts_with?(dir)
    end
    "abs:#{file}"
  end
end

def usage : NoReturn
  STDERR.puts "usage: expansions [--target TRIPLE] [-D FLAG]... ENTRY.cr ROOT"
  exit 2
end

target = nil
flags = [] of String
rest = [] of String
args = ARGV.dup
until args.empty?
  case arg = args.shift
  when "--target"
    target = args.shift? || usage
  when "-D"
    flags << (args.shift? || usage)
  else
    usage if arg.starts_with?("-")
    rest << arg
  end
end
usage unless rest.size == 2

entry = File.expand_path(rest[0])
root = File.expand_path(rest[1]) + "/"
places = Places.new(root)
recorder = Recorder.new

compiler = Crystal::Compiler.new
compiler.no_codegen = true
compiler.no_cleanup = true
compiler.color = false
compiler.flags.concat(flags)
target.try { |triple| compiler.codegen_target = Crystal::Codegen::Target.new(triple) }
started = Time.instant
source = Crystal::Compiler::Source.new(entry, File.read(entry))
# Only this program is recorded. A program that a `run` macro compiles is
# another Program, with no recorder.
compiler.compile_configure_program(source, "expansions-out") do |program|
  program.expansion_recorder = recorder
end
checked = Time.instant

found = recorder.found
# An expansion is kept when the written code it starts from is under ROOT,
# however deep in other expansions it is.
written = found.map do |expansion|
  top = expansion
  while parent = top.parent
    top = found[parent]
  end
  top.file.try { |file| places.under_root?(file) } || false
end

order = [] of Int32
visit = uninitialized Int32 -> Nil
visit = ->(index : Int32) do
  order << index
  found[index].children.sort_by { |c| {found[c].line, found[c].column, found[c].kind, found[c].name, found[c].text} }.each { |c| visit.call(c) }
end
tops = found.each_index.select { |i| found[i].parent.nil? && written[i] }.to_a
tops.sort_by! { |i| {found[i].file.not_nil!, found[i].line, found[i].column, found[i].end_line, found[i].end_column, found[i].kind, found[i].name, found[i].text} }
tops.each { |i| visit.call(i) }
order.each_with_index { |index, n| found[index].id = n + 1 }

puts({
  "codeql_cr_expansions" => 1,
  "crystal"              => Crystal::VERSION,
  "entry"                => places.name(entry),
  "target"               => compiler.codegen_target.to_s,
  "flags"                => flags,
}.to_json)
order.each do |index|
  e = found[index]
  macro_location = e.macro_location.try &.macro_location
  macro_file = macro_location.try &.filename.as?(String)
  line = JSON.build do |json|
    json.object do
      json.field "id", e.id
      json.field "parent", e.parent.try { |p| found[p].id }
      json.field "kind", e.kind
      json.field "name", e.name
      json.field "node", e.node
      json.field "file", e.file.try { |file| places.name(file) }
      json.field "line", e.line
      json.field "column", e.column
      json.field "end_line", e.end_line
      json.field "end_column", e.end_column
      json.field "macro", macro_file.try { |file| places.name(file) }
      json.field "macro_line", macro_file ? macro_location.not_nil!.line_number : nil
      json.field "macro_column", macro_file ? macro_location.not_nil!.column_number : nil
      json.field "text", e.text
      json.field "vars", e.vars
      json.field "def_nest", e.def_nest
      json.field "fun_nest", e.fun_nest
      json.field "type_nest", e.type_nest
      json.field "mode", e.mode
      json.field "visibility", e.visibility
      json.field "pragmas" do
        json.array do
          e.pragmas.each do |offset, list|
            json.array do
              json.number offset
              json.array do
                list.each do |pragma|
                  json.array do
                    case pragma
                    in Crystal::Lexer::LocPushPragma then json.string "push"
                    in Crystal::Lexer::LocPopPragma  then json.string "pop"
                    in Crystal::Lexer::LocSetPragma
                      json.string "set"
                      json.string places.name(pragma.filename)
                      json.number pragma.line_number
                      json.number pragma.column_number
                    end
                  end
                end
              end
            end
          end
        end
      end
      json.field "count", e.count
    end
  end
  puts line
end
STDERR.puts "expansions: #{entry}: type-check #{(checked - started).total_seconds.round(1)} s, #{found.size} expansions made, #{order.size} start from code under #{root}, #{recorder.unplaced} had no place"
