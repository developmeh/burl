module Burl
  module MCP
    class Tools
      # The note a tool is about, from `note_id` or from `id` (MCP-SHAPES-2,
      # plan 2270). Agents called burl_attachment_list, burl_attachment_add
      # and burl_question_answers with `id`, usually as a string of digits,
      # 52 times in about 40 sessions, and this server refused each one with
      # "Missing required argument: note_id" (`arg_i64`). So these tools take
      # either name, and their schemas list both and require neither, so a
      # client that checks the schema first cannot refuse the call before it
      # gets here. A call with neither is refused here, the fix first.
      NOTE_REQUIRED = "note_id is required: the note's integer id, as burl_note_read or burl_tree gives it. " \
                      "id is taken as the same thing."

      private def note_arg(args : JSON::Any) : Int64
        by_note_id = whole_number_arg(args, "note_id")
        by_id = whole_number_arg(args, "id")          # rule:noteidalias
        if by_note_id && by_id && by_note_id != by_id # rule:notedisagree
          raise ToolFailure.new("note_id and id name different notes (#{by_note_id} and #{by_id}); pass one of them")
        end
        by_note_id || by_id || raise ToolFailure.new(NOTE_REQUIRED)
      end

      # `key` as a whole number, taking an integer or a string of digits,
      # which is how agents sent `id`. Nil when it is absent.
      private def whole_number_arg(args : JSON::Any, key : String) : Int64?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        value.as_i64? || value.as_s?.try(&.to_i64?) || raise ToolFailure.new("note_id must be an integer: #{key} was #{value.to_json}")
      end

      # burl_attachment_add's file, from `path` or `file_path`, the name
      # agents also reached for.
      private def path_arg(args : JSON::Any) : String
        arg_s?(args, "path") || arg_s?(args, "file_path") ||
          raise ToolFailure.new("path is required: the file's absolute path, on the machine running burl-mcp. " \
                                "file_path is taken as the same thing.")
      end
    end
  end
end
