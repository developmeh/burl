# dbscheme_check DBSCHEME SRC_DIR TRAP_DIR: the tables the extractor
# writes and the tables the dbscheme declares agree, by name and by
# number of columns.
#
# The written side is read off real TRAP, so TRAP_DIR must come from the
# extractor run over inputs that make it write every table. Each table
# named in SRC_DIR as `tuple("<name>"` must appear in that TRAP, so an
# input set that stops exercising a table fails here instead of letting
# the table go unchecked.
#
# Exit 0 when they agree, 1 naming every difference, 2 on usage.
# checks.codeql-cr-dbscheme runs it, then runs it on three planted faults.

# Tables the CodeQL CLI fills in itself, which no extractor writes. The
# CLI writes the source root into sourceLocationPrefix when it finalizes
# a database (a query reading it returned the demo's root, 2026-12-10).
CLI_WRITES = {"sourceLocationPrefix"}

# name => column count, from `name(col, col, ...);` at the start of a
# line. Comments are removed first; `case` and `@a = @b | @c` lines have
# no parenthesis after their first word and are skipped.
def declared(text : String) : Hash(String, Int32)
  text = text.gsub(%r{/\*.*?\*/}m, "").gsub(%r{//[^\n]*}, "")
  tables = {} of String => Int32
  text.scan(/^([A-Za-z_][A-Za-z0-9_]*)\s*\(([^;]*?)\)\s*;/m) do |m|
    tables[m[1]] = m[2].split(',').size
  end
  tables
end

# name => column counts seen, from TRAP tuples `name(arg,arg,...)`. A
# string argument is double-quoted with `"` doubled, and may hold commas,
# parentheses and newlines, so this reads character by character. Label
# definitions (`#1=*`, `#2=@"key"`) start with `#` and hold no tuple.
def written(trap : String, into tables : Hash(String, Set(Int32))) : Nil
  i = 0
  while i < trap.size
    c = trap[i]
    if c == '#'
      i = skip_line(trap, i)
    elsif c.ascii_letter?
      start = i
      while i < trap.size && trap[i] != '('
        i += 1
      end
      name = trap[start...i]
      i, columns = count_columns(trap, i + 1)
      (tables[name] ||= Set(Int32).new) << columns
    else
      i += 1
    end
  end
end

def skip_line(trap : String, i : Int32) : Int32
  in_string = false
  while i < trap.size
    c = trap[i]
    if c == '"'
      in_string = !in_string
    elsif c == '\n' && !in_string
      return i + 1
    end
    i += 1
  end
  i
end

# Returns the index after the closing `)` and the number of arguments.
def count_columns(trap : String, i : Int32) : {Int32, Int32}
  commas = 0
  in_string = false
  empty = true
  while i < trap.size
    c = trap[i]
    if in_string
      in_string = false if c == '"'
    elsif c == '"'
      in_string = true
      empty = false
    elsif c == ','
      commas += 1
    elsif c == ')'
      return {i + 1, empty ? 0 : commas + 1}
    elsif !c.whitespace?
      empty = false
    end
    i += 1
  end
  abort "dbscheme_check: a tuple has no closing parenthesis"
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
  seen = {} of String => Set(Int32)
  traps = Dir.glob(File.join(argv[2], "**", "*.trap"))
  traps.each { |path| written(File.read(path), seen) }

  problems = [] of String
  seen.each do |name, counts|
    if want = schema[name]?
      counts.each do |n|
        problems << "#{name} is written with #{n} columns, and crystal.dbscheme declares #{want}" unless n == want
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
