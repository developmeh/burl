# The board tools (plan 1009, BOARD-MCP): an agent reads a note's kanban
# boards as columns of cards, and moves one card to another column.
#
# A board is markdown grammar, which `burl-md` owns (BOARD-MODEL), so
# both tools are adapters over it, as the table tools are: nothing here
# finds a `{board}` heading or a `col:` pair. `BurlMd.move` says which
# line changes and how, and the write goes through `#edit_lines`, so
# `base` and `force` mean what they mean on `burl_note_set_line`.
#
# A move on a list board rewrites one line, its `col:` pair (review 1010,
# item 1). On a headings board (plan 1009 slice 16) it rewrites none: the
# card's lines move to the end of the lane, as `BurlMd.move_to_lane` says.
# Either way every line keeps its stable id, so a remark on the card stays
# on it. The tool takes no position: where a card sits among its column's
# cards is its line order, which only a moved card's landing last changes.
require "burl-md"

module Burl
  module MCP
    class Tools
      private def board_read(args : JSON::Any) : String
        note_id = arg_i64(args, "note_id")
        note, hash, conflicts = note_snapshot(fetch(note_id))
        # The text and the line ids come from the one version `hash`
        # names, and a damaged version falls back to its intact rows, for
        # `#table_read`'s reasons.
        blocks =
          begin
            hash.try { |h| @notes.blocks_at(note_id, h) }
          rescue Notes::BaseMismatch
            nil
          end || @notes.blocks.of(note_id)
        # In another format a `{board}` heading and a `[ ]` line are not
        # markdown, so nothing is read as a board.
        boards = note.format == "markdown" ? BurlMd.boards(blocks.map(&.text).join('\n')) : [] of BurlMd::Board
        ids = blocks.map(&.stable_id)
        JSON.build do |json|
          json.object do
            json.field "note_id", note_id
            json.field "title", note.title
            json.field "format", note.format
            json.field "hash", hash
            json.field "write_conflicts", conflicts
            json.field "count", boards.size
            json.field "boards" do
              json.array do
                boards.each_with_index { |board, i| json.object { write_board(json, board, i, ids) } }
              end
            end
          end
        end
      end

      private def write_board(json : JSON::Builder, board : BurlMd::Board, index : Int32, ids : Array(String)) : Nil
        json.field "index", index
        json.field "line", board.line
        json.field "stable_id", ids[board.line]?
        json.field "title", board.title
        json.field "level", board.level
        json.field "form", board.headings? ? "headings" : "list"
        json.field "columns" do
          json.array do
            board.columns.each do |column|
              json.object do
                json.field "name", column.name
                column.line.try { |at| json.field "stable_id", ids[at]? }
                json.field "cards" { json.array { column.cards.each { |card| write_card(json, card, ids) } } }
              end
            end
          end
        end
      end

      private def write_card(json : JSON::Builder, card : BurlMd::Card, ids : Array(String)) : Nil
        json.object do
          json.field "line", card.line
          json.field "stable_id", ids[card.line]?
          json.field "text", card.text
          json.field "done", card.checked?
          json.field "column", card.column
          json.field "placed", card.placed?
          json.field "subtasks", card.subtasks
          json.field "subtasks_done", card.subtasks_done
        end
      end

      private def board_move(args : JSON::Any) : String
        note_id = written_note("burl_board_move", args)
        board_note!(note_id)
        card_id = arg_s(args, "card")
        column = arg_s(args, "column")
        edit_lines(args, note_id, "burl_board_move") do |blocks, forced|
          at = blocks.index { |block| block.stable_id == card_id }
          body = blocks.map(&.text).join('\n')
          found = nil.as({BurlMd::Board, BurlMd::Card}?)
          if at
            BurlMd.boards(body).each do |board|
              card = board.columns.flat_map(&.cards).find { |c| c.line == at }
              break found = {board, card} if card
            end
          end
          unless found
            raise ToolFailure.new(
              "#{card_id} is not a card on a board in this note#{forced ? "" : " as you read it"}. " \
              "Take a card's stable_id from burl_board_read, with that read's hash as base.")
          end
          board, card = found
          lines = blocks.map { |block| {block.stable_id.as(String?), block.text} }
          begin
            if board.headings?
              # A lane is named by its heading's stable_id, or by a name
              # only one lane has (burl-support's H1). Each line moves with
              # its stable id.
              lane = board.columns.find { |c| c.line.try { |heading| blocks[heading]?.try(&.stable_id) } == column } ||
                     lane_named(board, column)
              BurlMd.move_to_lane(body, board, card, lane, nil).try { |shift| lines = BurlMd::Boards.shift(lines, shift) }
            else
              BurlMd.move(body, board, card, column).each do |edit|
                lines[edit.line] = {blocks[edit.line].stable_id.as(String?), edit.after}
              end
            end
          rescue ex : BurlMd::Error
            raise ToolFailure.new(ex.message || "the card could not be moved")
          end
          {lines, card_id}
        end
      end

      private def lane_named(board : BurlMd::Board, name : String) : BurlMd::Column
        BurlMd.lane_named(board, name)
      rescue ex : BurlMd::Error
        message = ex.message || "no such lane"
        raise ex unless message.includes?("lanes on this board are named")
        raise ToolFailure.new("#{message}: pass that lane's stable_id, from burl_board_read, as column")
      end

      private def board_note!(note_id : Int64) : Nil
        note = fetch(note_id)
        return if note.format == "markdown"
        raise ToolFailure.new("note #{note_id} is a #{note.format} note: a board is markdown, " \
                              "so it can only be written in a markdown note")
      end
    end
  end
end
