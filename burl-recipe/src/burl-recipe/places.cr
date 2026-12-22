require "json"
require "./set_value"

module BurlRecipe
  # One heading, line or code block of a note, as a name holds it (SPEC 1;
  # epic RECIPES 2). `line` is the stable id of its line, a code block's
  # opening fence, which is how a later step finds it again.
  record HeadingItem, note : Int64, line : String, words : String, level : Int32

  record LineItem, note : Int64, line : String, text : String

  record CodeItem, note : Int64, line : String, language : String, text : String

  # Lists of them, in the order of their note.
  record Headings, all : Array(HeadingItem), from : Int32 = 0 do
    include SetValue
    SetValue.held(HeadingItem)
    def_equals items

    def label_of(item : HeadingItem) : String
      item.words
    end

    def item_word : String
      "heading"
    end
  end

  record Lines, all : Array(LineItem), from : Int32 = 0 do
    include SetValue
    SetValue.held(LineItem)
    def_equals items

    def label_of(item : LineItem) : String
      item.text
    end

    def item_word : String
      "line"
    end
  end

  record Codes, all : Array(CodeItem), from : Int32 = 0 do
    include SetValue
    SetValue.held(CodeItem)
    def_equals items

    # A code block's first line: its text is many.
    def label_of(item : CodeItem) : String
      item.text.each_line.first? || item.language
    end

    def item_word : String
      "code block"
    end
  end

  # How one slot of burl's own patterns takes more than one token. A
  # person's verb has none: each of its slots is one value.
  enum Shape
    # A place in one note: `heading named "Log" in [[Plan]]`, a query and
    # its note, or a name that holds one thing.
    Place
    # The same in a list of notes, as `Find` takes.
    Places
    # One value or several, joined by `and`: `with columns "a" and "b"`.
    Each
    # What `Rows from ... taking` takes: `.link`, a query, or `count` and a
    # query, joined by `and`; `or blank` may stand after each.
    Taking
    # A text written as typed, no braces filled: `with literal "{n}"`.
    Literal
    # Text under the step alone, a text block or a code fence:
    # `Add text to [[Plan]]:`.
    Under
    # The same, written as typed: `Add text to [[Plan]] with literal:`.
    UnderLiteral
    # A whole number from 1, as `First 3 of calls`.
    Number
  end

  # Which part of a place, or of what `taking` takes, a value is.
  enum Role
    # The words after `named`, `like` or `matching`.
    Words
    Query
    # The note, or the list of notes, after `in`.
    Source
    # A name that holds the thing itself.
    Held
    # `.link`, a field of each item.
    Field
    # The query after `count`.
    Count
  end

  # A slot's part in the place written for the pattern's slot `slot`:
  # `type` and `how` are the step's own words, `heading` and `named`.
  # `blank` is set when `or blank` stands after it.
  record Part, slot : String, role : Role, type : String? = nil, how : String? = nil, blank : Bool = false

  # Naming a thing in a note (SPEC 2, *Finding things in a note* and
  # *Places*).
  module Places
    HEADINGS = %w[heading h1 h2 h3 h4 h5 h6]
    TYPES    = HEADINGS + %w[table code line task note attachment]
    HOWS     = %w[named like matching]

    # The kinds a name can hold and be a place. Rows do not say which table
    # they came from, so a table is a place only in words or a query.
    HELD = {Kind::Heading, Kind::Line, Kind::Code, Kind::Task}

    NOT_A_PLACE = "This names nothing in a note. Say what and where, as heading named \"Log\" in [[Plan]], " \
                  "or give a name that holds one heading, line, code block or task."

    # Whether a name of kind `kind` can be a place: one thing, or a list
    # that may hold one.
    def self.held?(kind : Kind) : Bool
      return true if HELD.includes?(kind)
      item = kind.set? ? kind.pair : nil
      item ? HELD.includes?(item) : false
    end

    # How a type is told apart.
    def self.hows(type : String) : Array(String)
      case type
      when "line" then ["like"]
      when "task" then ["like", "matching"]
      else             ["named", "like"]
      end
    end

    # The kind one of a type is. A table's is its rows, which are a list.
    def self.kind(type : String) : Kind
      case type
      when "table"      then Kind::Rows
      when "code"       then Kind::Code
      when "line"       then Kind::Line
      when "task"       then Kind::Task
      when "note"       then Kind::Note
      when "attachment" then Kind::Attachment
      else                   Kind::Heading
      end
    end

    # What a note of `format` has none of, for `type`: "headings". Nil when
    # it can have some.
    def self.missing(type : String, format : String) : String?
      case type
      when "line", "note", "attachment" then nil
      when "task"                       then format.in?("markdown", "todotxt") ? nil : "tasks"
      when "table"                      then format == "markdown" ? nil : "tables"
      when "code"                       then format == "markdown" ? nil : "code blocks"
      else                                   format == "markdown" ? nil : "headings"
      end
    end

    # "line takes like, not named.", or nil when the type takes it.
    def self.problem(type : String, how : String) : String?
      return nil if hows(type).includes?(how)
      "#{type} takes #{hows(type).join(" or ")}, not #{how}."
    end

    # A place as a step wrote it: its type and how it is told apart, and
    # the value filling each of its parts.
    record Written, type : String? = nil, how : String? = nil, words : {Slot, Token}? = nil,
      query : {Slot, Token}? = nil, source : {Slot, Token}? = nil, held : {Slot, Token}? = nil

    # The place `slots` hold for the pattern's slot `name`.
    def self.of(slots : Array({Slot, Token}), name : String) : Written
      written = Written.new
      slots.each do |filled|
        part = filled[0].part
        next unless part && part.slot == name
        case part.role
        when .words?  then written = written.copy_with(words: filled)
        when .query?  then written = written.copy_with(query: filled)
        when .source? then written = written.copy_with(source: filled, type: part.type, how: part.how)
        when .held?   then written = written.copy_with(held: filled)
        end
      end
      written
    end
  end
end
