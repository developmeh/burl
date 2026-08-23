p = "/home/paulscoder/repos/burl/.claude/worktrees/agent-a39b848fd8b3f1d47/backend/src/burl/mcp/tools.cr"
s = open(p).read()

def sub(old, new):
    global s
    assert old in s, old[:70]
    s = s.replace(old, new, 1)


# --- the authority list -------------------------------------------------
sub(
    '''      FORMATS = {"plain", "markdown", "todotxt", "richtext"}
''',
    '''      # schema.sql's `CHECK (format IN (...))` is the authority on the
      # set; this is the copy the tool surface validates against so a
      # model gets a `ToolFailure` it can act on rather than a raw
      # SQLite constraint error. `'code'` joined it with ticket #160.
      FORMATS = {"plain", "markdown", "todotxt", "richtext", "code"}
''',
)

# --- create takes an extension -----------------------------------------
sub(
    '''          body: arg_s?(args, "body") || "", format: format)''',
    '''          body: arg_s?(args, "body") || "", format: format,
          extension: arg_s?(args, "extension"))''',
)

# --- set_format optionally sets the extension in the same call ---------
sub(
    '''      private def note_set_format(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        format = arg_s(args, "format")
        check_format(format)
        @notes.set_format(id, format)
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end
''',
    '''      private def note_set_format(args : JSON::Any) : String
        id = arg_i64(args, "id")
        fetch(id)
        format = arg_s(args, "format")
        check_format(format)
        @notes.set_format(id, format)

        # `extension` rides on this tool rather than getting one of its
        # own (ticket #160), and that is a decision rather than a
        # shortcut. The two answer one question -- what this note *is* --
        # and the only moment a model has to set an extension is the
        # moment it makes a note a `'code'` note. A separate
        # `burl_note_set_extension` would be a sixth note-mutating tool
        # for one nullable column, and would make the obvious sequence
        # ("make it code, call it Crystal") two round trips with a note
        # that has no highlighting in between.
        #
        # **Presence, not truthiness.** `#arg_s?` folds an absent key and
        # an explicit `null` into the same `nil`, and here they have to
        # mean different things: absent leaves whatever the note had,
        # `null` clears it. Without the distinction there would be no way
        # to take an extension back off a note, and no way to switch a
        # note's format without disturbing one.
        if extension_given?(args)
          @notes.set_extension(id, arg_s?(args, "extension"))
        end
        JSON.build { |json| write_note(json, fetch(id), body: false) }
      end

      # Was `extension` written in the arguments at all, whatever its
      # value? See `#note_set_format` for why the question is worth
      # asking separately from what `#arg_s?` answers.
      private def extension_given?(args : JSON::Any) : Bool
        hash = args.as_h?
        return false unless hash
        hash.has_key?("extension")
      end
''',
)

# --- write_note reports it ---------------------------------------------
sub(
    '''          json.field "format", note.format
          json.field "sort_key", note.sort_key''',
    '''          json.field "format", note.format
          # Emitted for every note, not only a `'code'` one, and always
          # -- `null` included. A field that vanished when it was unset
          # would make "this note has no extension" and "this build does
          # not report extensions" the same observation, and
          # `#note_from` below has to read it back off exactly this
          # shape for `burl_note_restore` to be lossless.
          json.field "extension", note.extension
          json.field "sort_key", note.sort_key''',
)

# --- restore round-trips it --------------------------------------------
sub(
    '''      # `rich_spans` included, or a richtext note
      # would come back with its text and none of its styling.''',
    '''      # `rich_spans` included, or a richtext note
      # would come back with its text and none of its styling -- and
      # `extension`, or a restored `'code'` note would come back still
      # calling itself code and having lost the one thing that says what
      # language it is in.''',
)

sub(
    '''          format: arg_s?(row, "format") || "markdown",''',
    '''          format: arg_s?(row, "format") || "markdown",
          extension: arg_s?(row, "extension"),''',
)

# --- the two schemas ---------------------------------------------------
sub(
    '''               "format":{"type":"string","enum":["plain","markdown","todotxt","richtext"],"description":"How the body is read; defaults to markdown"}},
             "required":["title"]}''',
    '''               "format":{"type":"string","enum":["plain","markdown","todotxt","richtext","code"],"description":"How the body is read; defaults to markdown"},
               "extension":{"type":"string","description":"File extension for a code note, e.g. \\\\".cr\\\\" or \\\\".py\\\\"; selects the highlighting"}},
             "required":["title"]}''',
)

sub(
    '''          description: "Create a note as the last child of parent_id, or as a new root " \\
                       "note when parent_id is omitted. Bodies are markdown unless told " \\
                       "otherwise, and [[Wiki links]] written in the body become real " \\
                       "links immediately.",''',
    '''          description: "Create a note as the last child of parent_id, or as a new root " \\
                       "note when parent_id is omitted. Bodies are markdown unless told " \\
                       "otherwise, and [[Wiki links]] written in the body become real " \\
                       "links immediately. A code note is a whole source file rather " \\
                       "than prose quoting one: give it an extension and the body is " \\
                       "highlighted as that language, with no fences around it.",''',
)

sub(
    '''          description: "Change a note's format. Body text is never rewritten and rich-text " \\
                       "styling is kept, so switching away and back is lossless.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "format":{"type":"string","enum":["plain","markdown","todotxt","richtext"],"description":"How the body should be read"}},
             "required":["id","format"]}''',
    '''          description: "Change a note's format. Body text is never rewritten in any " \\
                       "direction -- no fences are added or stripped when a note becomes " \\
                       "code, and rich-text styling is kept -- so switching away and back " \\
                       "is lossless. Pass extension alongside format:\\\\"code\\\\" to say " \\
                       "which language; pass it as null to clear it, or omit it to leave " \\
                       "it alone.",
          input_schema: <<-JSON
            {"type":"object",
             "properties":{
               "id":{"type":"integer","description":"Note id"},
               "format":{"type":"string","enum":["plain","markdown","todotxt","richtext","code"],"description":"How the body should be read"},
               "extension":{"type":"string","description":"File extension for a code note, e.g. \\\\".cr\\\\" or \\\\".py\\\\"; null clears it, omitted leaves it unchanged"}},
             "required":["id","format"]}''',
)

open(p, "w").write(s)
print("ok")
