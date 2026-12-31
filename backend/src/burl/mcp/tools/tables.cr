# The table tools (plan 1009, TABLE-MCP): an agent reads a markdown
# table as rows keyed by column name, and changes one cell or adds a
# row.
#
# A table is markdown grammar, which `burl-md` owns (TABLE-MODEL), so
# all three tools are adapters over it, as the question tools are:
# nothing here splits a row or escapes a cell. `BurlMd.set_cell` and
# `BurlMd.add_row` say which line changes and how, and the write goes
# through `#edit_lines`, the path every line write takes, so `base` and
# `force` mean what they mean on `burl_note_set_line` and a person's edit
# to another cell of the same row since the read survives (the line
# merges character by character, as TABLE-MERGE measured).
#
# A row is named by its line's stable_id, not by a number: an id
# survives a row inserted above it, and it already names the table the
# row is in. `burl_table_add_row` names a table by its index among the
# note's tables, as `burl_table_read` reports it.
require "burl-md"
require "../../json_whole"
require "../../table_rows"

module Burl
  module MCP
    class Tools
      private def table_read(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        note, hash, conflicts = note_snapshot(fetch(note_id))
        # The text and the line ids come from ONE version, the one `hash`
        # names, so a row's cells and its id cannot come from two reads
        # with a person's write between them (burl-support, 2026-10-31:
        # a line inserted above shifted every id onto the wrong row).
        #
        # A version whose stored object does not parse (`Notes::BaseUnreadable`,
        # a `BaseMismatch`) still has intact rows, and a read answers from
        # them, as it does for a version a compaction freed (burl-support,
        # 2026-10-31: raising here turned a damaged note's tables into an
        # error the note's own text never caused).
        blocks =
          begin
            hash.try { |h| @notes.blocks_at(note_id, h) }
          rescue Notes::BaseMismatch
            nil
          end || @notes.blocks.of(note_id)
        # Table grammar is markdown's: in another format the same pipes
        # are a todo.txt line or plain text, so nothing is read as one.
        tables = note.format == "markdown" ? BurlMd.tables(blocks.map(&.text).join('\n')) : [] of BurlMd::Table
        ids = blocks.map(&.stable_id)
        JSON.build do |json|
          json.object do
            json.field "note_id", note_id
            json.field "title", note.title
            json.field "format", note.format
            json.field "hash", hash
            json.field "write_conflicts", conflicts
            json.field "count", tables.size
            json.field "tables" do
              json.array do
                tables.each_with_index { |table, i| json.object { write_table(json, table, i, ids) } }
              end
            end
          end
        end
      end

      # One table. `by_column` keys each row's cells by header name, and
      # leaves out a name two columns share, which `ambiguous_columns`
      # lists: a value under such a key would be one of two cells, and
      # which one would be a guess. `cells` has every cell in order.
      private def write_table(json : JSON::Builder, table : BurlMd::Table, index : Int32, ids : Array(String)) : Nil
        names = table.header
        ambiguous = names.select { |n| names.count(n) > 1 }.uniq!
        json.field "index", index
        json.field "line", table.line
        json.field "stable_id", ids[table.line]?
        json.field "columns", names
        json.field "alignments", table.alignments.map(&.to_s.downcase)
        json.field "ambiguous_columns", ambiguous
        json.field "rows" do
          json.array do
            table.rows.each do |row|
              json.object do
                json.field "line", row.line
                json.field "stable_id", ids[row.line]?
                json.field "cells", row.cells
                json.field "by_column" do
                  json.object do
                    names.each_with_index do |name, i|
                      next if ambiguous.includes?(name)
                      json.field name, row.cell(i)
                    end
                  end
                end
              end
            end
          end
        end
      end

      private def table_set_cell(args : JSON::Any) : String
        note_id = written_note("burl_table_set_cell", args)
        markdown_note!(note_id)
        row_id = arg_s(args, "row")
        column = table_column(args)
        text = arg_s(args, "text")
        edit_lines(args, note_id, "burl_table_set_cell") do |blocks|
          at = blocks.index { |block| block.stable_id == row_id }
          body = blocks.map(&.text).join('\n')
          tables = BurlMd.tables(body)
          found = at && tables.each_with_index.find { |(t, _)| t.rows.any? { |r| r.line == at } }
          unless found
            raise ToolFailure.new(
              "#{row_id} is not a row of a table in this note#{blocks.empty? ? "" : " as you read it"}. " \
              "Take a row's stable_id from burl_table_read, with that read's hash as base.")
          end
          table, _ = found
          index = table.rows.index! { |r| r.line == at }
          edit = table_edit(table) { BurlMd.set_cell(body, table, index, column, text) }
          lines = blocks.map { |block| {block.stable_id.as(String?), block.text} }
          lines[edit.line] = {blocks[edit.line].stable_id.as(String?), edit.after}
          {lines, row_id}
        end
      end

      private def table_add_row(args : JSON::Any) : String
        note_id = written_note("burl_table_add_row", args)
        markdown_note!(note_id)
        which = arg_i64(args, "table").to_i
        cells = arg_strings?(args, "cells") || raise ToolFailure.new("burl_table_add_row needs cells, an array of strings, one per column.")
        edit_lines(args, note_id, "burl_table_add_row") do |blocks|
          # The row-append core is `TableRows`, which the recipe step `Add
          # rows to` shares (plan 430, RL5).
          lines = blocks.map { |block| {block.stable_id.as(String?), block.text} }
          added = begin
            table = TableRows.table(lines, which)
            table ? table_edit(table) { TableRows.add(lines, which, cells) } : TableRows.add(lines, which, cells)
          rescue ex : TableRows::NoTable
            raise ToolFailure.new("note #{note_id} #{ex.message}. " \
                                  "Tables are numbered from 0, in the order burl_table_read lists them.")
          end
          {added.lines, blocks[added.after].stable_id}
        end
      end

      # `column` as a header name or a 0-based index.
      private def table_column(args : JSON::Any) : String | Int32
        value = args["column"]? || raise ToolFailure.new("burl_table_set_cell needs column, a header name or a 0-based index.")
        value.as_s? || JsonWhole.of(value) ||
          raise ToolFailure.new("column must be a header name or a 0-based index, not #{value.to_json}.")
      end

      private def markdown_note!(note_id : Int64) : Nil
        note = fetch(note_id)
        return if note.format == "markdown"
        raise ToolFailure.new("note #{note_id} is a #{note.format} note: a table is markdown, " \
                              "so it can only be written in a markdown note")
      end

      # A refusal from burl-md, said as a tool failure. A column name the
      # table does not have is answered with the names it does have.
      private def table_edit(table : BurlMd::Table, &)
        yield
      rescue ex : BurlMd::Error
        message = ex.message || "the table could not be written"
        message += ". Its columns are: #{table.header.join(", ")}" if message.includes?("no column named")
        raise ToolFailure.new(message)
      end
    end
  end
end
