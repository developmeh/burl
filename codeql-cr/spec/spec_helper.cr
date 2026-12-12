require "spec"
require "file_utils"
require "../src/codeql_cr"
require "../tools/trap_reader"
require "../tools/control_walker"

module CodeqlCrSpecHelper
  # Runs the call walker over `source` and returns the TRAP it wrote, with
  # the file's own rows (files, folders) first, as the extractor does.
  def self.walk(source : String) : String
    trap = CodeqlCr::Trap.new
    file = CodeqlCr.file_label(trap, "x.cr")
    Crystal::Parser.new(source).parse.accept(CodeqlCr::CallWalker.new(trap, file))
    trap.io.to_s
  end

  # The first line where `got` differs from `want`, as one short message,
  # or nil when they are equal. A whole TRAP file in a failure message
  # runs to hundreds of lines.
  def self.first_difference(want : String, got : String) : String?
    return nil if want == got
    a = want.lines
    b = got.lines
    i = (0...Math.max(a.size, b.size)).find { |n| a[n]? != b[n]? } || 0
    "line #{i + 1}: golden #{a[i]?.inspect}, extractor #{b[i]?.inspect} " \
    "(golden #{a.size} lines, extractor #{b.size})"
  end

  # The lines of `trap` that write `table`.
  def self.rows(trap : String, table : String) : Array(String)
    trap.lines.select(&.starts_with?("#{table}("))
  end

  # Runs the AST walker over `source` and returns the TRAP it wrote, after
  # the file's own rows.
  def self.ast(source : String, path : String = "x.cr") : String
    trap = CodeqlCr::Trap.new
    file = CodeqlCr.file_label(trap, path)
    CodeqlCr::AstWalker.new(trap, file).walk(CodeqlCr.parse(source, path))
    trap.io.to_s
  end

  # The arguments of every `table` tuple in `trap`, in file order.
  def self.tuples(trap : String, table : String) : Array(Array(TrapReader::Value))
    found = [] of Array(TrapReader::Value)
    TrapReader.each(trap) { |name, args| found << args if name == table }
    found
  end

  # The location row of node `id` as begin line, begin column, end line,
  # end column, and then the row's origin.
  def self.located(trap : String, id : TrapReader::Value) : Array(TrapReader::Value)
    row = tuples(trap, "crystal_ast_node_location").find!(&.[0].==(id))
    span = tuples(trap, "locations_default").find!(&.[0].==(row[1]))
    span[2..5] + [row[2]]
  end

  # `_def` table => class name, as the control tool builds it.
  def self.def_tables : Hash(String, String)
    CodeqlCr::Ast.classes.reject(&.abstract).to_h { |c| {"#{c.table}_def", c.name} }
  end

  # The extractor's TRAP for the file at `path`, read from the shard.
  def self.extracted(path : String) : String
    work = File.tempname("codeql-cr-spec")
    begin
      CodeqlCr.extract([path], File.join(work, "archive"), File.join(work, "trap"), nil)
      File.read(File.join(work, "trap", path + ".trap"))
    ensure
      FileUtils.rm_rf(work)
    end
  end
end
