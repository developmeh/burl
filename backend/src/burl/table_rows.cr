require "burl-md"

module Burl
  # Adding a row to a markdown table, as a note's lines (plan 1009's
  # TABLE-MCP, moved out of `burl_table_add_row` in plan 430 RL5 so the
  # recipe step `Add rows to` writes rows the same way). Table grammar is
  # burl-md's: it says where the row goes and spells it; this only splices
  # the new line into the note's lines, with no id, so the lines around it
  # keep theirs.
  module TableRows
    # The table asked for is not there: `count` is how many the note has.
    class NoTable < Exception
      getter count : Int32

      def initialize(@count : Int32, which : Int32)
        super("has #{count} table#{count == 1 ? "" : "s"}, so there is no table #{which}")
      end
    end

    # The note's lines with the row in, and the index of the line it went
    # after.
    record Added, lines : Array({String?, String}), after : Int32

    # Table `which` of the note whose lines these are (0-based, in the
    # order `BurlMd.tables` reads them), or nil.
    def self.table(lines : Array({String?, String}), which : Int32) : BurlMd::Table?
      return nil if which < 0
      BurlMd.tables(lines.map(&.[1]).join('\n'))[which]?
    end

    # `lines` with `cells` added as table `which`'s new last row. Raises
    # `NoTable`, and burl-md's `BurlMd::Error` for cells the table cannot
    # take.
    def self.add(lines : Array({String?, String}), which : Int32, cells : Array(String)) : Added
      body = lines.map(&.[1]).join('\n')
      tables = BurlMd.tables(body)
      table = (which >= 0 ? tables[which]? : nil) || raise NoTable.new(tables.size, which)
      insertion = BurlMd.add_row(body, table, cells)
      spliced = lines.dup
      spliced.insert(insertion.after + 1, {nil.as(String?), insertion.text})
      Added.new(spliced, insertion.after)
    end
  end
end
