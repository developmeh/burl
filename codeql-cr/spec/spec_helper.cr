require "spec"
require "file_utils"
require "../src/codeql_cr"

module CodeqlCrSpecHelper
  # Runs the call walker over `source` and returns the TRAP it wrote, with
  # the file's own rows (files, folders) first, as the extractor does.
  def self.walk(source : String) : String
    trap = CodeqlCr::Trap.new
    file = CodeqlCr.file_label(trap, "x.cr")
    Crystal::Parser.new(source).parse.accept(CodeqlCr::CallWalker.new(trap, file))
    trap.io.to_s
  end

  # The lines of `trap` that write `table`.
  def self.rows(trap : String, table : String) : Array(String)
    trap.lines.select(&.starts_with?("#{table}("))
  end
end
