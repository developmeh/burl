module Burl
  module MCP
    class Tools
      # The note a write tool writes to. The guard that refuses a write to
      # a note that is put away and the tool itself both ask this, so the
      # two cannot read different arguments. A tool it does not know is
      # refused.
      private def written_note(tool : String, args : JSON::Any) : Int64
        case tool
        when "burl_note_set_line", "burl_note_append" then id_arg(args)
        when "burl_attachment_add"                    then note_arg(args)
        when "burl_note_set_body", "burl_note_insert_lines", "burl_note_replace_lines",
             "burl_note_set_format", "burl_note_delete", "burl_note_move",
             "burl_guidance_write", "burl_annotation_add"
          arg_i64(args, "id")
        when "burl_attachment_delete", "burl_task_complete", "burl_task_create",
             "burl_task_edit", "burl_task_delete", "burl_task_move",
             "burl_question_ask", "burl_question_stale", "burl_table_set_cell",
             "burl_table_add_row", "burl_board_move"
          arg_i64(args, "note_id")
        else
          raise ToolFailure.new("#{tool} writes and names no note to check, so it is rejected: a fault in burl-mcp.")
        end
      end

      # The note a new or moved note goes under, when it names one.
      private def parent_arg(args : JSON::Any) : Int64?
        arg_i64?(args, "parent_id")
      end

      # The remark an annotation tool is about.
      private def remark_arg(args : JSON::Any) : String?
        arg_s?(args, "stable_id")
      end

      # The one of `keys` that is given, with its name. Two with different
      # values are refused, naming both; the same value twice is one.
      private def one_named(args : JSON::Any, keys : Tuple, what : String,
                            show : Bool = true) : {String, JSON::Any}?
        given = keys.compact_map do |key|
          value = args[key]?
          {key, value} unless value.nil? || value.raw.nil?
        end
        first = given.first? || return
        if other = given.find { |_, value| value.raw != first[1].raw }
          values = show ? " (#{first[1].raw} and #{other[1].raw})" : ""
          raise ToolFailure.new("#{first[0]} and #{other[0]} name different #{what}#{values}; pass one of them")
        end
        first
      end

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
      # which is how agents sent `id`. Nil when it is absent. `canonical`
      # is the name the refusal gives the argument.
      private def whole_number_arg(args : JSON::Any, key : String, canonical : String = "note_id") : Int64?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        value.as_i64? || value.as_s?.try(&.to_i64?) || raise ToolFailure.new("#{canonical} must be an integer: #{key} was #{value.to_json}")
      end

      # The note a tool names `id`, also taken as `note_id` or `note`
      # (MCP-SHAPES-3, plan 2270): burl_note_append, burl_note_read,
      # burl_guidance_read and burl_note_set_line were called with those 23
      # times, the names the attachment and task tools use.
      ID_REQUIRED = "id is required: the note's integer id, as burl_tree or burl_search gives it. " \
                    "note_id and note are taken as the same thing."

      private def id_arg(args : JSON::Any) : Int64
        given = {"id", "note_id", "note"}.compact_map do |key| # rule:idalias
          whole_number_arg(args, key, "id").try { |value| {key, value} }
        end
        first = given.first? || raise ToolFailure.new(ID_REQUIRED)
        if second = given.find { |_, value| value != first[1] }
          raise ToolFailure.new("#{first[0]} and #{second[0]} name different notes (#{first[1]} and #{second[1]}); pass one of them")
        end
        first[1]
      end

      # The text a write adds, also taken as `body` (burl_note_append was
      # called with `body`, burl_note_set_body's name, 10 times).
      private def text_arg(args : JSON::Any) : String
        given = one_named(args, {"text", "body"}, "texts", show: false) # rule:bodyalias
        given.try { |name, _| arg_s?(args, name) } ||
          raise ToolFailure.new("text is required: the text to write. body is taken as the same thing.")
      end

      # The line a write names, also taken as `line_id` or `line` when it is
      # a stable id (burl_note_set_line was called with those 7 times). A
      # line NUMBER is refused, naming where stable ids come from: a number
      # names a different line after any insert above it.
      STABLE_ID_SOURCES = "get it from burl_note_read's blocks, or burl_note_grep's stable_id for a line that matches"

      private def stable_id_arg(args : JSON::Any) : String
        if given = one_named(args, {"stable_id", "line_id", "line"}, "lines") # rule:linealias
          key, value = given
          if value.as_i64? || value.as_s?.try { |s| s.size < 10 && s.to_i64? }
            raise ToolFailure.new("stable_id takes a line's stable_id, not its number: #{STABLE_ID_SOURCES}.")
          end
          return value.as_s? || raise ToolFailure.new("stable_id must be a string: #{key} was #{value.to_json}")
        end
        raise ToolFailure.new("stable_id is required: the line's id; #{STABLE_ID_SOURCES}. " \
                              "line_id and line are taken as the same thing.")
      end

      # burl_attachment_add's file, from `path` or `file_path`, the name
      # agents also reached for.
      private def path_arg(args : JSON::Any) : String
        given = one_named(args, {"path", "file_path"}, "files")
        given.try { |name, _| arg_s?(args, name) } ||
          raise ToolFailure.new("path is required: the file's absolute path, on the machine running burl-mcp. " \
                                "file_path is taken as the same thing.")
      end
    end
  end
end
