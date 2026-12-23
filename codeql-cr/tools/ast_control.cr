# ast_control FILE_LIST TRAP_DIR: every node of every listed file is in
# the extractor's TRAP with one location row, and per class the nodes are
# as many as a second, separate walker counts, at the same places
# (plan 2459, slice 3).
#
# FILE_LIST holds one path per line, and TRAP_DIR is where the extractor
# was told to write: the TRAP of PATH is TRAP_DIR/PATH.trap.
# control_walker.cr says what the second walker is and what is compared.
#
# Prints the count of each class and one verdict line. Exit 0 when every
# file agrees, 1 naming each difference, 2 on usage.
# checks.codeql-cr-ast-control runs it over burl's backend/src and over
# Crystal's standard library.
require "../src/codeql_cr/ast"
require "./control_walker"

def main(argv : Array(String)) : Int32
  unless argv.size == 2
    STDERR.puts "usage: ast_control FILE_LIST TRAP_DIR"
    return 2
  end
  files = File.read_lines(argv[0]).map(&.strip).reject(&.empty?)
  classes = CodeqlCr::Ast.classes.reject(&.abstract)
  tables = classes.to_h { |c| {"#{c.table}_def", c.name} }
  tally = AstControl::Tally.new
  problems = [] of String
  files.each do |path|
    trap_path = File.join(argv[1], path + ".trap")
    unless File.exists?(trap_path)
      problems << "#{path}: the extractor wrote no TRAP for it (#{trap_path})"
      next
    end
    problems.concat(AstControl.compare(path, File.read(path), File.read(trap_path), tables, tally))
  end
  problems << "#{argv[0]} lists no files" if files.empty?

  unless problems.empty?
    problems.first(40).each { |p| STDERR.puts "ast_control: #{p}" }
    STDERR.puts "ast_control: ... and #{problems.size - 40} more" if problems.size > 40
    STDERR.puts "ast_control: REFUSED -- #{problems.size} differences between the extractor's TRAP and the control walker"
    return 1
  end

  width = classes.max_of(&.name.size)
  classes.each { |c| puts "  #{c.name.ljust(width)} #{tally.counts[c.name].to_s.rjust(8)}" }
  absent = classes.map(&.name).reject { |name| tally.counts.has_key?(name) }
  puts "ast_control: no node of #{absent.size} classes in these files: #{absent.join(" ")}" unless absent.empty?
  total = tally.counts.values.sum
  puts "ast_control: locations: #{tally.origins[0]} with the parser's start and end, #{tally.origins[1]} with its start only, " \
       "#{tally.origins[2]} taken from the nearest ancestor; the deepest tree is #{tally.deepest} nodes"
  puts "ast_control: #{tally.in_branches} more nodes are code read from the branches of {% if %} blocks, checked for a location and a parent and not compared"
  puts "ast_control: #{tally.files} files (#{tally.unparsed} did not parse), #{total} nodes of #{tally.counts.size} classes: " \
       "each has one location row, and per class the counts and locations equal the control walker's"
  0
end

exit main(ARGV)
