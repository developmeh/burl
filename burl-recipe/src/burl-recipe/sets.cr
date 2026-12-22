require "json"
require "./set_value"

module BurlRecipe
  # One row: its cells by field, in the order the fields are written. A
  # cell is text (ADR-0064, ruling 10), filled as a quote is when the step
  # runs.
  # `note` and `id` are the note and the line the row was read from; a row
  # typed under a step or declared has neither.
  #
  # A row that is not `named` has cells with a place and no name, as
  # `Declare` makes them: it goes into a table from the left. Its keys are
  # the places, from "1".
  record Row, cells : Hash(String, String), note : Int64? = nil, id : String? = nil, named : Bool = true do
    # The row's value in `column`, the first column by default: what tells
    # one row from another (ruling 7), and how the run panel labels it.
    def key(column : String? = nil) : String
      column ? cells[column]? || "" : cells.first_value? || ""
    end

    # The row as a verb is given it: an object of its cells by name, or a
    # list of them when they have none. Their text was filled where the row
    # was read or made, and is not read again.
    def to_json_any : JSON::Any
      return JSON::Any.new(cells.values.map { |cell| JSON::Any.new(cell) }) unless named
      JSON::Any.new(cells.transform_values { |cell| JSON::Any.new(cell) })
    end
  end

  # Rows: a Data Table under a step, or JSON on its line or in a text block
  # under it (ruling 6's `rows`). `columns` are the field names in order.
  record Rows, columns : Array(String), all : Array(Row), from : Int32 = 0 do
    include SetValue
    SetValue.held(Row)
    def_equals columns, items

    def label_of(item : Row) : String
      item.key
    end

    def item_word : String
      "row"
    end
  end

  # A note's attached files, in the order the note lists them, each with
  # the note it is on (`Attachments of {n: note}`, RL8 unit 5). They are
  # counted in files, as the run panel says them.
  record Attachments, all : Array(Run::Attached), from : Int32 = 0 do
    include SetValue
    SetValue.held(Run::Attached)
    def_equals items

    def label_of(item : Run::Attached) : String
      item.filename
    end

    def item_word : String
      "file"
    end
  end

  # One note of a list `Notes of` gives: its id, which a note slot takes,
  # its title, by which the run panel labels it and `with title` keeps it,
  # and whether it is archived, or in Deleted, which `with status` reads
  # (RL8 unit 5c). One in Deleted is neither live nor archived. `format`
  # says what it can hold (`Places.missing`); nil when it is not known, and
  # then it is asked.
  record NoteItem, id : Int64, title : String, archived : Bool, format : String? = nil, deleted : Bool = false

  # The notes directly under a note, in tree order, archived ones
  # included (`Notes of {x: note}`; REVIEW 2772 Q3), or a list of them.
  record Notes, all : Array(NoteItem), from : Int32 = 0 do
    include SetValue
    SetValue.held(NoteItem)
    def_equals items

    def label_of(item : NoteItem) : String
      item.title
    end

    def item_word : String
      "note"
    end
  end

  # Reading rows from what a step is given (plan 430, RL4).
  module Sets
    BAD_JSON = "Fix this JSON value: check its brackets, quotes and commas"

    # A Data Table's rows: its first row names the fields. A row with too
    # few cells is filled with blanks and one with too many is cut; the
    # parser has marked both already, so neither runs.
    def self.from_table(table : DataTable) : Rows
      items = table.rows.map do |cells|
        Row.new(table.fields.each_with_index.to_h { |field, k| {field, cells[k]? || ""} })
      end
      Rows.new(table.fields, items)
    end

    # JSON's rows, or the reason it is not rows: an object is one row and a
    # list of objects is rows. A number, true, false or null in a cell is
    # its JSON text; a list or an object in a cell is not a cell.
    def self.from_json(text : String) : Rows | String
      value = begin
        JSON.parse(text)
      rescue JSON::ParseException
        return BAD_JSON
      end
      if value.as_h?
        row = row(value) || return cell_problem(value)
        return Rows.new(row.cells.keys, [row])
      end
      list = value.as_a? || return "Write rows as an object of fields, or a list of them"
      return "Give this at least one row" if list.empty?
      return "Write each row as an object of fields, as in {\"name\": \"Ana\"}" unless list.all?(&.as_h?)
      rows = [] of Row
      list.each do |item|
        rows << (row(item) || return cell_problem(item))
      end
      first = rows[0].cells.keys
      rows.each_with_index do |item, k|
        next if item.cells.keys.sort! == first.sort
        return "Give every row the same fields: row 1 has #{first.join(", ")}, row #{k + 1} has #{item.cells.keys.join(", ")}"
      end
      Rows.new(first, rows)
    end

    # Whether `text` is JSON at all.
    def self.parses?(text : String) : Bool
      JSON.parse(text)
      true
    rescue JSON::ParseException
      false
    end

    # Every field any object in `text` names, in the order first named;
    # none when it does not parse.
    def self.fields(text : String) : Array(String)
      value = begin
        JSON.parse(text)
      rescue JSON::ParseException
        return [] of String
      end
      objects = value.as_a? || [value]
      objects.flat_map { |item| item.as_h?.try(&.keys) || [] of String }.uniq!
    end

    # The text a step's JSON token stands for, as rows: a table under the
    # step is written as JSON, so one path reads both.
    def self.table_json(table : DataTable) : String
      rows = from_table(table)
      rows.items.map(&.cells).to_json
    end

    private def self.row(value : JSON::Any) : Row?
      cells = {} of String => String
      value.as_h.each do |key, cell|
        return nil if cell.as_a? || cell.as_h?
        cells[key] = cell.as_s? || cell.to_json
      end
      Row.new(cells)
    end

    private def self.cell_problem(value : JSON::Any) : String
      key = value.as_h.find { |_, cell| cell.as_a? || cell.as_h? }.try(&.[0]) || ""
      "Give #{key.inspect} text, a number, true, false or null; a cell cannot hold a list or an object"
    end
  end
end

module BurlRecipe
  struct Step
    # The step's values as a verb's pattern reads them: its tokens, and what
    # sits under it as one value after the last (it stands where the `:`
    # was). A table is JSON. A text block or a code fence is text, or JSON
    # when the slot it fills takes no text (`Token#read_by`).
    def values : Array(Token)
      last = tokens.last? || return tokens
      case block = attached
      in Nil       then tokens
      in DataTable then tokens + [Token.new(TokenKind::Json, Sets.table_json(block), last.stop, last.stop + 1)]
      in DocString then tokens + [Token.new(TokenKind::Block, block.text, last.stop, last.stop + 1, block: block)]
      end
    end
  end

  struct Token
    # The value as `slot` reads it: a text block given to a slot for rows is
    # their JSON, unless it is a fence or names another format.
    def read_by(slot : Slot) : Token
      under = block
      return self if under.nil? || slot.kind.text? || under.fence || !{nil, "json"}.includes?(under.format)
      copy_with(kind: TokenKind::Json, block: nil)
    end
  end
end
