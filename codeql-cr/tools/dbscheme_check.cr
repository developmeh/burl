# dbscheme_check DBSCHEME SRC_DIR TRAP_DIR: the tables the extractor
# writes and the tables the dbscheme declares agree, by name, by number
# of columns, and by what each column holds (a label, a number or a
# string).
#
# The written side is read off real TRAP, so TRAP_DIR must come from the
# extractor run over inputs that make it write every table: a table the
# dbscheme declares and no input here writes fails, and so does a table
# named in SRC_DIR as `tuple("<name>"` that is not in that TRAP. An input
# set that stops exercising a table fails here instead of letting the
# table go unchecked.
#
# Exit 0 when they agree, 1 naming every difference, 2 on usage.
# checks.codeql-cr-dbscheme runs it, then runs it on planted faults.
require "./trap_reader"

# Tables the CodeQL CLI fills in itself, which no extractor writes. The
# CLI writes the source root into sourceLocationPrefix when it finalizes
# a database (a query reading it returned the demo's root, 2026-12-10).
CLI_WRITES = {"sourceLocationPrefix"}

# What a column holds, read off its declaration: `int id: @file` and
# `int file: @file ref` hold a label, `int line: int ref` a number,
# `string name: string ref` a string.
enum Holds
  Label
  Number
  Text
end

# name => what each column holds, from `name(col, col, ...);` at the
# start of a line. Comments are removed first; `case`, `#keyset[...]` and
# `@a = @b | @c` lines have no parenthesis after their first word and are
# skipped.
def declared(text : String) : Hash(String, Array(Holds))
  text = text.gsub(%r{/\*.*?\*/}m, "").gsub(%r{//[^\n]*}, "")
  tables = {} of String => Array(Holds)
  text.scan(/^([A-Za-z_][A-Za-z0-9_]*)\s*\(([^;]*?)\)\s*;/m) do |m|
    tables[m[1]] = m[2].split(',').map do |column|
      type = column.partition(':')[2].strip
      type.starts_with?('@') ? Holds::Label : type.starts_with?("string") ? Holds::Text : Holds::Number
    end
  end
  tables
end

def holds(value : TrapReader::Value) : Holds
  case value
  in TrapReader::Ref then Holds::Label
  in Int64           then Holds::Number
  in String          then Holds::Text
  end
end

def main(argv : Array(String)) : Int32
  unless argv.size == 3
    STDERR.puts "usage: dbscheme_check DBSCHEME SRC_DIR TRAP_DIR"
    return 2
  end
  schema = declared(File.read(argv[0]))
  named = Set(String).new
  Dir.glob(File.join(argv[1], "**", "*.cr")).each do |path|
    File.read(path).scan(/tuple\("([A-Za-z_][A-Za-z0-9_]*)"/) { |m| named << m[1] }
  end
  seen = {} of String => Set(Array(Holds))
  traps = Dir.glob(File.join(argv[2], "**", "*.trap"))
  traps.each do |path|
    TrapReader.each(File.read(path)) do |table, args|
      (seen[table] ||= Set(Array(Holds)).new) << args.map { |arg| holds(arg) }
    end
  end

  problems = [] of String
  seen.each do |name, shapes|
    if want = schema[name]?
      shapes.each do |got|
        if got.size != want.size
          problems << "#{name} is written with #{got.size} columns, and crystal.dbscheme declares #{want.size}"
        elsif got != want
          i = (0...want.size).find! { |n| got[n] != want[n] }
          problems << "#{name} is written with a #{got[i].to_s.downcase} in column #{i + 1}, and crystal.dbscheme declares a #{want[i].to_s.downcase}"
        end
      end
    else
      problems << "#{name} is written, and crystal.dbscheme has no table #{name}"
    end
  end
  schema.each_key do |name|
    next if seen.has_key?(name) || CLI_WRITES.includes?(name)
    problems << "#{name} is declared in crystal.dbscheme, and nothing writes it"
  end
  named.each do |name|
    next if seen.has_key?(name)
    problems << "#{name} is written by #{argv[1]}, and no input here makes the extractor write it"
  end

  problems.sort.each { |p| STDERR.puts "dbscheme_check: #{p}" }
  return 1 unless problems.empty?
  puts "dbscheme_check: #{seen.size} tables in #{traps.size} TRAP files agree with #{argv[0]} " \
       "(#{CLI_WRITES.join(", ")} is filled in by the CLI)"
  0
end

exit main(ARGV)
