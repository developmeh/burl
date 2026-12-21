module BurlMd
  # A table named by its heading (plan 430, RL9a; Paul, 2026-12-10, REVIEW
  # 2479 item 2: "the name is the heading's text"): a heading ending in
  # `{table}`, and the first table in its section, which runs to the next
  # heading of its level or higher. With two or more tables in the section
  # the first is the one named (Paul, 2026-12-21, REVIEW 2792 Q2), and with
  # none, `table` is nil.
  struct NamedTable
    # The heading's text, less the marker, as written.
    getter name : String
    # 0-based line of the heading.
    getter line : Int32
    getter level : Int32
    getter table : Table?
    # How many tables the section holds.
    getter count : Int32

    def initialize(@name : String, @line : Int32, @level : Int32, @table : Table?, @count : Int32)
    end
  end

  module Boards
    # The marker at the end of a heading's text, lowercase exactly, as
    # `{board}` is.
    TABLE_MARKER = /(?:\A|\s)(\{table\})\z/

    def self.named_tables(body : String) : Array(NamedTable)
      lines = body.split('\n')
      line_of = Doc.line_map(body)
      tables = Tables.read(body)
      found = [] of NamedTable
      Doc.with_tree(body) do |root|
        # Top-level headings only, as boards are read.
        blocks = [] of Doc::NodeP
        Doc.children(root) { |c| blocks << c }
        blocks.each_with_index do |node, i|
          next unless Doc.type(node).heading?
          name = marker(node, lines, line_of, TABLE_MARKER).try(&.[0]) || next
          line = line_of[Doc.line(node)]? || next
          level = heading_level(node)
          ending = lines.size
          blocks[(i + 1)..].each do |block|
            next unless Doc.type(block).heading? && heading_level(block) <= level
            ending = line_of[Doc.line(block)]? || ending
            break
          end
          inside = tables.select { |t| t.line > line && t.line < ending }
          found << NamedTable.new(name, line, level, inside.first?, inside.size)
        end
      end
      found
    end
  end

  # Every `{table}` heading in *body*, in document order.
  def self.named_tables(body : String) : Array(NamedTable)
    Boards.named_tables(body)
  end
end
