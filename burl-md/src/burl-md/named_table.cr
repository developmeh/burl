module BurlMd
  # A table named by the heading above it (plan 430, RL9; Paul, REVIEW 2479
  # item 2: "the name is the heading's text"; REVIEW 2867 Q6: the heading
  # carries no mark): a heading, and the first table in its section, which
  # runs to the next heading of its level or higher. With two or more
  # tables in the section the first is the one named (REVIEW 2792 Q2), and
  # with none, `table` is nil.
  struct NamedTable
    # The heading's text, less a mark such as `{board}` at its end.
    getter name : String
    # 0-based line of the heading.
    getter line : Int32
    getter level : Int32
    getter table : Table?

    def initialize(@name : String, @line : Int32, @level : Int32, @table : Table?)
    end
  end

  module Boards
    # The marks a heading's text may end in, which are no part of its name.
    HEADING_MARK = /(?:\A|\s+)\{(?:board(?::[^{}]*)?|swimlane|(?:single|multi)(?: stale)?)\}\z/

    def self.named_tables(body : String) : Array(NamedTable)
      line_of = Doc.line_map(body)
      # Each top-level heading's name, line and level. Top level only, as
      # boards and tables are read.
      headings = [] of {String, Int32, Int32}
      Doc.with_tree(body) do |root|
        Doc.children(root) do |node|
          next unless Doc.type(node).heading?
          line = line_of[Doc.line(node)]? || next
          headings << {text_of(node).strip.sub(HEADING_MARK, ""), line, heading_level(node)}
        end
      end
      return [] of NamedTable if headings.empty?
      tables = Tables.read(body)
      found = [] of NamedTable
      headings.each_with_index do |(name, line, level), i|
        next if name.empty?
        after = (i + 1...headings.size).find { |j| headings[j][2] <= level }
        ending = after ? headings[after][1] : Int32::MAX
        found << NamedTable.new(name, line, level, tables.find { |t| line < t.line < ending })
      end
      found
    end
  end

  # Every top-level heading in *body* that has words, in document order,
  # each with the table it names, if any.
  def self.named_tables(body : String) : Array(NamedTable)
    Boards.named_tables(body)
  end
end
