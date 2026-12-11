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

  # The first line where `got` differs from `want`, as one short message,
  # or nil when they are equal. A whole TRAP file in a failure message
  # runs to hundreds of lines, and the nix check's log then cuts off before
  # the summary line.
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
end
