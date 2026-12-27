module Burl
  struct Note
    # Every legal value of `format`, and the one place any *set* of them
    # is written down (ticket #170). Beside `Note` rather than in the UI
    # or the MCP layer because the schema is the authority and both of
    # those are downstream of it: `ui/` links `burl-backend` in-process
    # (ADR-0012) and `Burl::MCP::Tools` is in this shard.
    #
    # **schema.sql's `CHECK (format IN (...))` is still the authority,**
    # and this is a mirror of it rather than its source — the CHECK is
    # SQL text applied by SQLite before any Crystal runs, so it cannot
    # be interpolated from here. `formats_spec.cr` parses the CHECK out
    # of `Database::SCHEMA_SQL` and asserts the two agree, which is what
    # makes a mirror safe: adding a value to either one alone fails the
    # suite.
    #
    # What must derive from this list, and therefore cannot go stale:
    # `Burl::MCP::Tools::FORMATS`, the `format` enum in every MCP tool
    # schema (interpolated, not hand-written — three hand-written copies
    # inside JSON string literals is what #170 was filed about), and
    # `App::CONTEXT_MENU_FORMATS`, which is an *ordering over* this list
    # so a new format can be unordered but never missing.
    #
    # What must **not** derive from it: the `CHECK` inside each
    # `Migrate` step and `spec/fixtures/*.sql`. Those are snapshots of
    # what the schema was, not statements of what it is; each carries a
    # comment saying so.
    #
    # Per-format *behaviour* is deliberately not derived either —
    # `app_body.cr`'s renderer dispatch and `app_actions.cr`'s
    # `set-format-*` entries are one arm per format by nature, and a
    # format whose renderer was inferred would be a worse bug than a
    # missing menu row. This constant is about the places that enumerate
    # the set, not the places that switch on it.
    #
    # 'plain', 'markdown', 'todotxt' and 'richtext' are ticket #2;
    # 'code' joined them with #160, and 'recipe' with plan 430 slice 2.
    FORMATS = %w[plain markdown todotxt richtext code recipe]

    # A smart view (#500): a note whose body is one filter clause per
    # line (`Burl::SmartView`), hidden from every selection surface by
    # `Notes#all`. Deliberately **not** in `FORMATS`: that list is what a
    # person or an assistant may *set* a note to, and a view is made by
    # keeping a search, never by switching a note's format. The schema's
    # CHECK admits both sets; `formats_spec.cr` says so.
    VIEW_FORMAT = "view"

    getter id : Int64
    getter parent_id : Int64?
    # A `Burl::SortKey` fractional index, not a number: siblings order by
    # plain string comparison, and the only thing allowed to produce one
    # is that module. See schema.sql's comment on the column for why the
    # REAL it replaced could neither stay dense nor converge across two
    # devices.
    getter sort_key : String
    getter title : String
    getter body : String
    getter icon : String?
    getter created_at : String
    getter updated_at : String
    # The identity that travels with the note (ADR-0016 part 1): 32
    # lowercase hex characters, no dashes. `id` above is a rowid and is
    # local to one database — two devices offline both create a note and
    # both get 42 — so this is what a `[[Text::id]]` link and a content
    # hash are allowed to name.
    getter stable_id : String
    # How `body` is meant to be read: one of `FORMATS` above, which
    # schema.sql's CHECK constraint is the authority on. Last, not next
    # to `body`, because `notes` appends it last — see below.
    getter format : String
    # Styling runs for a `"richtext"` body, as the JSON
    # `ui/src/burl_ui/rich_text.cr` writes; `nil` for a note that has never
    # been styled, which is every note of any other format. Deliberately a
    # raw `String?` and not a parsed structure: the backend stores it, the
    # UI owns its meaning (the same division `format` already keeps), and
    # `burl-backend` has no business depending on the renderer's model.
    getter rich_spans : String?
    # The file extension a `"code"` note carries — `".cr"`, `".py"` —
    # and `nil` for a note that has never been given one, which is every
    # note of every other format. It is what picks the highlighting
    # profile; `RaylibWidgets::SyntaxHighlighter.language` owns what a
    # given string means and answers `nil` with its language-less rules,
    # so there is deliberately no validation and no enumeration here.
    #
    # A raw `String?` for the same reason `rich_spans` above is one: the
    # backend stores it and the UI owns its meaning, and `burl-backend`
    # has no business knowing what languages the renderer can colour.
    getter extension : String?
    # Which *view* the note's body is drawn in when it is read (ticket
    # #325) -- `"matrix"` for the Eisenhower matrix over a todo.txt
    # note, `nil` for the format's own rendering, which is every note
    # that has never been switched.
    #
    # A raw `String?` with no enumeration, for the third time and for
    # `rich_spans`' and `extension`'s reason: the backend stores it and
    # the UI owns what it means. `burl-backend` has no renderer and no
    # business holding the list of them -- and unlike `format`, whose
    # set schema.sql's CHECK is the authority on, an unknown view is not
    # an invalid file. It falls back to the format's own rendering, so a
    # `.burl` written by a build with one more view than this one still
    # opens.
    #
    # **It is not in `Merkle.serialize_note` and must not join it.**
    # schema.sql's comment on the column argues that at length; the
    # short version is that two files disagreeing only about which view
    # somebody has open have not disagreed about the note, and a drain
    # that "resolved" it would change a screen nobody asked it to.
    getter view : String?

    # Whether the note is archived (#538): a decision about what may be
    # written to it, not about where it sits. An archived note is
    # read-only in the app and in the MCP, is drawn only under the root
    # `Archive` section (`Burl::Archive`), and is excluded from search
    # unless a query asks for it.
    #
    # A predicate rather than a raw getter because every caller asks the
    # yes/no question and none of them wants the 0/1 the column stores.
    # schema.sql's comment on the column argues why the column is the
    # source of truth rather than ancestry under the Archive section;
    # the short version is that search asks this on every query and a
    # reparent is an organisational act.
    #
    # **The Archive section itself is not archived.** It is a container
    # a person made room in, so it stays renameable and movable; only
    # what is put inside it carries this flag. `Burl::Archive.section?`
    # is the other question and answers it by identity.
    getter? archived : Bool

    # Whether the note is in Deleted (ADR-0066): set on a deleted note,
    # everything under it, and the Deleted section itself. Separate from
    # `archived?`, so a note archived before it was deleted keeps that.
    getter? deleted : Bool

    # Whether nothing may write to the note: archived, or in Deleted.
    # Lists that leave out archived notes leave these out, for the same
    # reason.
    def read_only? : Bool
      archived? || deleted?
    end

    # Why `#read_only?` holds, for a refusal to say: "in Deleted" or
    # "archived".
    def read_only_word : String
      deleted? ? "in Deleted" : "archived"
    end

    # `stable_id` is required and sits before the two defaulted
    # parameters, which is a deliberate difference from the column order
    # below: a `Note` with no identity is exactly the bug ADR-0016 part 1
    # exists to prevent, so there is nothing sensible to default it to.
    # Every caller passes arguments by name, so the parameter order here
    # is free to say that while `#from_result_set` keeps the column order.
    def initialize(@id, @parent_id, @sort_key, @title, @body, @icon, @created_at, @updated_at,
                   @stable_id : String, @format = "markdown", @rich_spans = nil,
                   @extension = nil, @view = nil, @archived = false, @deleted = false)
    end

    # This note under another title, everything else unchanged: how the
    # window shows a rename that waits in its queue (ADR-0074 section 6,
    # Q6) before the notebook has it.
    def with_title(title : String) : Note
      Note.new(id: @id, parent_id: @parent_id, sort_key: @sort_key, title: title, body: @body, icon: @icon,
        created_at: @created_at, updated_at: @updated_at, stable_id: @stable_id, format: @format,
        rich_spans: @rich_spans, extension: @extension, view: @view, archived: @archived, deleted: @deleted)
    end

    # This note with each byte that is not UTF-8 shown as U+FFFD, for output
    # that must be text. The stored note keeps its bytes.
    def scrubbed : Note
      return self if title.valid_encoding? && body.valid_encoding?
      Note.new(id: @id, parent_id: @parent_id, sort_key: @sort_key, title: title.scrub, body: body.scrub,
        icon: @icon, created_at: @created_at, updated_at: @updated_at, stable_id: @stable_id, format: @format,
        rich_spans: @rich_spans, extension: @extension, view: @view, archived: @archived, deleted: @deleted)
    end

    # Reads one row in `notes`' own column order (`id, parent_id,
    # sort_key, title, body, icon, created_at, updated_at, format,
    # rich_spans, stable_id, extension, view, archived`) — every
    # query in `Notes` that returns full rows does `SELECT n.*` against
    # exactly that order (see backend/db/queries.sql), and
    # `Notes::RETURNING_NOTE` spells the same order out by hand. All three
    # move together or none of them do.
    # Every column is read into a local first, in column order, and only
    # then assembled. Reading them inline as named arguments would work —
    # Crystal evaluates arguments in source order — but it would make the
    # correctness of this method depend on the order the *arguments* are
    # written in rather than on the order the columns are named, and
    # `stable_id` is deliberately not in the same place in both.
    def self.from_result_set(rs : DB::ResultSet) : Note
      id = rs.read(Int64)
      parent_id = rs.read(Int64?)
      sort_key = rs.read(String)
      title = rs.read(String)
      body = rs.read(String)
      icon = rs.read(String?)
      created_at = rs.read(String)
      updated_at = rs.read(String)
      format = rs.read(String)
      rich_spans = rs.read(String?)
      stable_id = rs.read(String)
      extension = rs.read(String?)
      view = rs.read(String?)
      # SQLite has no boolean and `notes` is STRICT, so the column is
      # the 0/1 schema.sql's CHECK admits and this is where it stops
      # being one.
      archived = rs.read(Int64) != 0
      deleted = rs.read(Int64) != 0
      Note.new(
        id: id,
        parent_id: parent_id,
        sort_key: sort_key,
        title: title,
        body: body,
        icon: icon,
        created_at: created_at,
        updated_at: updated_at,
        stable_id: stable_id,
        format: format,
        rich_spans: rich_spans,
        extension: extension,
        view: view,
        archived: archived,
        deleted: deleted,
      )
    end
  end
end
