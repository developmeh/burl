require "./body_write"
require "../table_rows"
require "../table_names"

module Burl
  module Verbs
    # Which of note `note`'s tables a step writes to: the one under the
    # heading its `tb` names, or the first when it names none. Raises
    # `NotThere` when the note has no such table.
    def self.table_index(notes : Notes, note : Note, args : Args) : Int32
      ref = args.raw["tb"]?.try(&.as_s?) || return 0
      pages = notes.pages || return find_table(notes, note, ref)
      pages.table_named(note.id, ref) { find_table(notes, note, ref) }
    end

    private def self.find_table(notes : Notes, note : Note, ref : String) : Int32
      finding = TableNames.find(TableNames.lines_of(notes, note.id), ref)
      if reason = TableNames.reason(finding, note.title)
        raise Refused.new(reason) if finding.status.two?
        raise NotThere.new(reason, finding.status.gone? ? "#{note.title} has no table named #{finding.name}" : nil)
      end
      finding.index
    end

    # The cells row `row` gives, each by its column's place in `table`: an
    # object's by its columns' names, a list's from the left. Raises for a
    # column the table lacks and for more cells than it has columns.
    def self.row_cells(row : JSON::Any, table : BurlMd::Table, note : Note) : Hash(Int32, String)
      if named = row.as_h?
        return named.to_h { |name, cell| {column_index(table, name, note), cell.as_s? || ""} }
      end
      list = row.as_a? || raise Refused.new("the step was given something that is not a row")
      if list.size > table.columns
        has = table.columns == 1 ? "1 column" : "#{table.columns} columns"
        raise Refused.new("this row has #{list.size} cells, and the table in #{note.title} has #{has}")
      end
      list.each_with_index.to_h { |cell, k| {k, cell.as_s? || ""} }
    end

    def self.column_index(table : BurlMd::Table, name : String, note : Note) : Int32
      table.header.index { |column| same_name?(column, name) } ||
        raise Refused.new("the table in #{note.title} has no column #{name}; its columns are #{table.header.join(", ")}")
    end

    def self.same_name?(one : String, other : String) : Bool
      one.compare(other, case_insensitive: true) == 0
    end

    # The day a run fills a Date column with: its own, whatever the clock
    # says by now.
    def self.run_day(args : Args) : String
      args.raw["_run_today"]?.try(&.as_s?) || Time.local.to_s("%Y-%m-%d")
    end

    # The note a cell that is one link leads to, by its id.
    LINK_ID = /\A\[\[.*::([0-9a-f]{32})\]\]\z/

    # Whether a table's `cell` says `text`. A link is to the same note when
    # its id is, whatever title either shows: a rename changes the title a
    # link holds.
    def self.cell_is?(cell : String, text : String) : Bool
      given = text.strip
      return true if cell == given || cell == BurlMd::TableSource.escape(given)
      id = given[LINK_ID, 1]?
      !id.nil? && cell[LINK_ID, 1]? == id
    end

    # rows.add_row and rows.add_note: `Add a row to {n: note} from` a row or
    # a note, and the same to a named table (epic RECIPES 2, slice 2; SPEC 4,
    # *How a row meets a table*). A row whose cells have names goes in by
    # column, and one whose cells have none goes in from the left. A note
    # gives one cell, a link to it (Paul, 2026-12-21, REVIEW 2859 Q3).
    #
    # The table fills a column named Date with the run's day when the row
    # gives none. A row is there already when every column it gives matches
    # (Paul, 2026-12-21, REVIEW 2867 Q4), so a Date the table filled does
    # not count.
    #
    # They are no MCP tools: `burl_table_add_row` adds a row for an agent.
    class RowsAddFrom < BodyWrite
      FROM = {Kind::Row  => {"rows.add_row", "r", "row", "The row to add"},
              Kind::Note => {"rows.add_note", "x", "note", "The note the row links to"}}

      def self.all : Array(VerbForward)
        FROM.keys.flat_map { |kind| [new(kind, false).as(VerbForward), new(kind, true).as(VerbForward)] }
      end

      getter verb_spec : Spec

      def initialize(@from : Kind, named : Bool)
        name, slot, word, given = FROM[@from]
        name += "_in" if named
        params = [Param.new("n", Kind::Note, "The markdown note whose table gets the row"), Param.new(slot, @from, given)]
        params.insert(0, Param.new("tb", Kind::Text, "The table's name, its heading's text")) if named
        table = named ? "the table under a note's heading of that name" : "a note's first table"
        gives = @from.note? ? "a link to the note in the first column" : "each cell in its column, or from the left when the cells have no names"
        @verb_spec = Spec.new(
          name: name,
          pattern: "Add a row to #{"table named {tb: text} in " if named}{n: note} from {#{slot}: #{word}}",
          tool: "burl_#{name.gsub('.', '_')}",
          title: named ? "Add a row to a named table" : "Add a row",
          description: "Add a row to the end of #{table}: #{gives}.",
          params: params,
          writes: true,
          sent: true,
          result: nil,
          guards: "n",
          mcp: false,
          doc: Doc.new(
            summary: "Adds a row to the end of #{table}: #{gives}. A column named Date gets the " \
                     "run's day when the row has none. A row already in the table is skipped.",
            writes: "The table, one row longer.",
            preview: "The note's body with the row added, or nothing for a row already there."),
        )
      end

      def plan(notes : Notes, args : Args) : Plan
        note = writable(notes, args.note(notes, "n"))
        raise Refused.new("#{note.title} has no table") unless note.format == "markdown"
        lines = lines_of(notes, note.id)
        index = Verbs.table_index(notes, note, args)
        table = TableRows.table(lines, index) || raise NotThere.new("#{note.title} has no table")
        given = cells(notes, args, table, note)
        return Plan.new(note.id, "the table has this row") if table.rows.any? { |row| has?(row, given) }
        day = Verbs.run_day(args)
        added = table.header.map_with_index { |name, k| given[k]? || (Verbs.same_name?(name, "date") ? day : "") }
        Plan.new(note.id, TableRows.add(lines, index, added).lines)
      rescue ex : BurlMd::Error
        raise Refused.new(ex.message || "the row could not be written")
      end

      # The cells the step gives, each by its column's place in `table`.
      private def cells(notes : Notes, args : Args, table : BurlMd::Table, note : Note) : Hash(Int32, String)
        return {0 => link(notes, args.note(notes, "x"))} if @from.note?
        row = args.raw["r"]? || raise Refused.new("Add a row takes its row from a recipe step")
        Verbs.row_cells(row, table, note)
      end

      private def link(notes : Notes, id : Int64) : String
        note = notes.find(id) || raise Refused.new("No note with id #{id}")
        "[[#{note.title}::#{note.stable_id}]]"
      end

      private def has?(row : BurlMd::Row, given : Hash(Int32, String)) : Bool
        given.all? { |k, text| Verbs.cell_is?(row.cell(k) || "", text) }
      end
    end
  end
end
