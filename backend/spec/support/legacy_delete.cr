require "../../src/burl/mcp"

# `burl_note_delete` as it answered before Deleted (ADR-0065): the note
# and its subtree removed from the file, and every removed row returned
# with its body and its blocks. `burl_note_restore` still takes that
# payload, from an agent or a transcript that kept one, so the specs of
# that path need one -- and only an older server makes it now. The body
# is the old handler's, verbatim but for the name.
class Burl::MCP::Tools
  def spec_legacy_delete(id : Int64) : String
    note = fetch(id)
    captured = [note] + @notes.subtree(id, UNBOUNDED_DEPTH)
    blocks = @notes.subtree_blocks(id)
    @notes.delete(id)

    JSON.build do |json|
      json.object do
        json.field "deleted", captured.size
        json.field "notes" do
          json.array { captured.each { |n| write_note(json, n, body: true) } }
        end
        json.field "blocks" do
          json.array do
            blocks.each do |block|
              json.object do
                json.field "note_id", block.note_id
                json.field "stable_id", block.stable_id
                json.field "ordinal", block.ordinal
                json.field "text", block.text
                json.field "rich_spans", block.rich_spans
              end
            end
          end
        end
      end
    end
  end
end
