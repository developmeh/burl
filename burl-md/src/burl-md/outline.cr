require "./doc"
require "./board"
require "./table"
require "./named_table"

module BurlMd
  # One thing in a note, as a recipe finds it (epic RECIPES 2, note 2883): a
  # heading, a table, a code block or a line, with the lines it takes
  # and the headings it is under.
  struct Thing
    enum Kind
      Heading
      Table
      Code
      Line
    end

    getter kind : Kind
    # The first of its lines, 0-based, and the last: a heading's own line, a
    # table's rows, a code block's with its fences when it has them.
    getter line : Int32
    getter last : Int32
    # A heading's words, less a mark such as `{board}` at its end; a code
    # block's text; a line's own text.
    getter text : String
    # A heading's level, 0 for anything else.
    getter level : Int32
    # What a code block's fence says after its marker.
    getter language : String
    # The headings it is under, the nearest first.
    getter above : Array(Thing)

    def initialize(@kind : Kind, @line : Int32, @last : Int32, @text : String, @above : Array(Thing),
                   @level : Int32 = 0, @language : String = "")
    end
  end

  module Boards
    def self.level_of(node : Doc::NodeP) : Int32
      heading_level(node)
    end

    # A heading's words, less a mark such as `{board}` at the end.
    def self.words_of(node : Doc::NodeP) : String
      text_of(node).strip.sub(HEADING_MARK, "")
    end
  end

  # What a note holds, in its order: top-level headings, tables and code
  # blocks, and each line that is not blank. A line in a code block is
  # none of these, so nothing inside one is found (SPEC 2, *Finding things
  # in a note*).
  module Outline
    # A line that opens a fenced code block. An indented one has no fence, so
    # it has no language and its first line is its text (note 2877).
    FENCE = /\A {0,3}(?:```|~~~)/

    def self.fenced?(line : String) : Bool
      line.matches?(FENCE)
    end

    def self.read(body : String) : Array(Thing)
      lines = body.split('\n')
      line_of = Doc.line_map(body)
      headings = {} of Int32 => {Int32, String, Int32}
      codes = {} of Int32 => {Int32, String, String}
      Doc.with_tree(body) do |root|
        Doc.children(root) do |node|
          at = line_of[Doc.line(node)]? || next
          type = Doc.type(node)
          if type.heading?
            headings[at] = {Boards.level_of(node), Boards.words_of(node), Math.max(last_of(node, line_of) || at, at)}
          elsif type.code_block?
            last = last_of(node, line_of) || lines.size - 1
            last = {last, at}.max
            # The blank lines under an indented block are not its own.
            while !fenced?(lines[at]) && last > at && lines[last].blank?
              last -= 1
            end
            codes[at] = {last, (Doc.literal(node) || "").chomp, String.new(Doc::Lib.cmark_node_get_fence_info(node)).strip}
          end
        end
      end
      tables = BurlMd.tables(body).to_h { |table| {table.line, table} }
      walk(lines, headings, codes, tables)
    end

    # The 0-based line `node` ends on.
    private def self.last_of(node : Doc::NodeP, line_of : Array(Int32)) : Int32?
      line_of[Doc::Lib.cmark_node_get_end_line(node).to_i - 1]?
    end

    private def self.walk(lines : Array(String), headings : Hash(Int32, {Int32, String, Int32}),
                          codes : Hash(Int32, {Int32, String, String}), tables : Hash(Int32, Table)) : Array(Thing)
      found = [] of Thing
      above = [] of Thing
      n = 0
      while n < lines.size
        if heading = headings[n]?
          level, words, last = heading
          above = above.reject { |over| over.level >= level }
          thing = Thing.new(Thing::Kind::Heading, n, last, words, above, level: level)
          found << thing << Thing.new(Thing::Kind::Line, n, n, lines[n], above)
          above = [thing] + above
        elsif code = codes[n]?
          last, text, language = code
          found << Thing.new(Thing::Kind::Code, n, last, text, above, language: language)
          n = last
        else
          tables[n]?.try { |table| found << Thing.new(Thing::Kind::Table, n, table.last_line, "", above) }
          found << Thing.new(Thing::Kind::Line, n, n, lines[n], above) unless lines[n].blank?
        end
        n += 1
      end
      found
    end
  end

  # What *body* holds, in document order (`Outline`).
  def self.outline(body : String) : Array(Thing)
    Outline.read(body)
  end
end
