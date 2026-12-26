# The reintegration tools, and they are READ-ONLY on purpose (#149).
#
# `burl_merge_report` says what a drain would do; `burl_conflict_list`
# and `burl_write_conflict_list` say what a past drain and a live
# collision left queued. Nothing here drains a copy or resolves a
# conflict, though `Import.apply!` and `Conflicts.resolve!` are
# each one method call away. Both answers to a conflict discard
# something somebody wrote, which is why burl's own resolver
# binds neither to `Enter` -- so that decision stays with the
# person at the screen. `mcp_spec.cr` asserts no tool name matches
# `resolve|import|drain`, so adding one has to be a decision rather
# than a drift.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 3493-3926 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/reintegration.cr | tail -1)
#     git log -L 3493,3926:backend/src/burl/mcp/tools.cr "$split^"
#
# **The commit is derived rather than written down.** A sha in a
# comment is a fact about the world, and a rebase expires it
# silently with nothing red: this branch cited one, was rebased
# once before it landed, and the sha it quoted stopped being on
# any branch. Deriving it from the file's own creation commit
# cannot go stale that way.
#
# Per line, `git blame -C -C` on this file reaches those commits
# directly. Plain `blame` credits the split, and `git log --follow`
# is the wrong instrument here -- a split is not a rename, and it
# was already losing 7 of tools.cr's 60 commits before one was made.

module Burl
  module MCP
    class Tools
      #
      # Two tools over #149's merge engine, and the first thing to say
      # about them is what is *not* here: nothing in this section drains
      # a copy, resolves a conflict, or writes a byte. `Import.apply!`
      # and `Conflicts.resolve!` are both one method call away and both
      # deliberately unreachable from the tool table.
      #
      # ## Why reading a merge is useful and performing one is not
      #
      # A drain is irreversible-in-feel even though it is technically
      # revertible: it rewrites bodies across the whole tree, and the
      # person who has to live with the result is the one sitting in
      # front of burl, not the model. Two of `Conflicts::Resolution`'s
      # three members are Mine and Theirs, and *both answers lose
      # something somebody wrote* — the resolver in the UI refuses to
      # bind either of them to Enter for that reason
      # (`docs/how-to/reintegrate-a-copy.md`) — and a model picking one
      # silently is that same affordance with nobody watching it get
      # pressed. The third, Edited (#215), is a person's own typed text,
      # which changes nothing about this argument: an assistant composing
      # that text unsupervised is the same affordance again, just typed
      # instead of clicked.
      #
      # What a model can do well is the part a person is bad at: reading
      # a three-way diff and saying, in words, what is in it. So this is
      # the read half, whole, and the write half not at all. The
      # precedent is `burl_task_complete`, which is a write and is in the
      # table because ticking a box is *the same edit* the app makes and
      # loses nothing; there is no equivalent sentence for resolving
      # somebody's merge.
      #
      # Ticket #149 states the read-only rule for this piece directly.
      # It is restated here rather than only in the ticket because a
      # ticket is closed and this file is not, and the next person with
      # a `Database` in hand and an obvious method on it will read this.
      #
      # ## `burl_merge_report` names a file, and ADR-0015 has an opinion
      #
      # `path` is the second argument in this table to name a `.burl`
      # other than the served one (`burl_database_create` was the
      # first), and 0015's amended boundary — **reach, not authorship**
      # — is the test it has to pass. It does, for a reason that is
      # structural rather than a promise:
      #
      # - Nothing is rebound. `@notes` and `@db` are fixed in
      #   `initialize`; this reads a report *about* a file and every
      #   other tool goes on acting on the served database, exactly as
      #   after a create.
      # - The engine's own lineage gate does the containment. A report
      #   is only produced for a `.burl` that **shares history with this
      #   database** — either a published copy of it (a
      #   `published_copies` row for the source's `copy_id`, and a
      #   matching `fork:<copy_id>` pin) or a file whose store names a
      #   tree this one also names. An arbitrary `.burl` on the host, or
      #   somebody else's notes, is a refusal and not a listing. That is
      #   the difference between this and a tool that reads any database
      #   given a path, and it is why this one is not the latter wearing
      #   a different name.
      #
      #   #195 widened that gate from "burl stamped this file" to "these
      #   two files share a tree" — a *weaker* claim about provenance and
      #   the same claim about reach, since a stranger's `.burl` names no
      #   tree this one names and is refused exactly as before. What the
      #   widening had to keep, and what `import_spec.cr` asserts by
      #   counting objects *and* grepping for the stranger's text, is
      #   that the check still runs before the adoption noted below,
      #   reading root hashes and nothing else. A refusal that had
      #   already adopted the source's objects would make this tool the
      #   arbitrary-`.burl` read it is not.
      # - The result is a report, not a handle: no id, no session, and
      #   nothing a later call could name to reach that file again.
      #
      # The refusals do widen *disclosure* slightly, the same way
      # `burl_database_create`'s do — "does not exist" versus "was not
      # published from this database" answers a question about the host.
      # It is the class of answer `burl_attachment_add` already gives,
      # and it is bounded by the lineage gate above: everything past
      # existence requires a file this database itself published.
      #
      # ## Neither is in `MUTATING`
      #
      # For the plain reason that list exists: it means "the served
      # database changed, rewrite its lean tail". Neither of these
      # changes it. A `#save` after a read would be a save nobody asked
      # for on a file burl may be holding.
      #
      # The report writes nothing to home at all: `Import.report` drains
      # into a throwaway `VACUUM INTO` mirror of home and reports what that
      # drain did, so theirs' objects are adopted into the mirror, never
      # into home's store. (This used to say a report adopted them into
      # home; that stopped being true when the dry run moved to the mirror.)

      # What draining `path` would do, without doing it.
      #
      # `Database#import_report` is the whole of the work; this is
      # argument shape, a refusal channel and JSON, which is what every
      # tool in this table is over the method it wraps.
      # `burl_merge_report`'s `trust` when this computer has no key for the
      # notebook: levels are read as a key, so there is none to read them as.
      TRUST_NOT_ASKED = "Not asked: this computer has no key for this notebook, so the " \
                        "trust levels this copy changes are not known here. burl's " \
                        "import preview names them."

      private def merge_report(args : JSON::Any) : String
        path = arg_s(args, "path")

        # Absolute only, and the argument is `burl_database_create`'s
        # verbatim: MCP's stdio transport means the client launched this
        # process and cannot see its working directory, so a relative
        # path resolves somewhere neither party can predict. The failure
        # mode is the bad kind — here it would be a "not a copy of this
        # database" refusal about a file that was never looked at, which
        # reads exactly like a real lineage mismatch.
        unless Path[path].absolute?
          raise ToolFailure.new("path must be absolute, got #{path.inspect} — it is resolved on " \
                                "the machine running burl-mcp, whose working directory the client " \
                                "cannot see. ~ is not expanded; write the full path")
        end

        limit = change_limit(args)

        # Any folder (Paul, 2026-12-24), links followed. Only a regular file
        # is opened: a pipe or a device would never end.
        path = PathRoots.resolve(path) || path
        if (info = File.info?(path)) && !info.type.file?
          raise ToolFailure.new("#{path} is not a regular file, so it cannot be compared")
        end

        report =
          begin
            @db.import_report(path)
          rescue error : Import::Error
            # Every gate the engine has speaks through this one channel,
            # and its own wording is kept rather than re-phrased: the
            # messages name which precondition failed ("was not published
            # from this database", "is not at rest", "fork pins
            # disagree"), and a model can act on that where it could not
            # act on "import failed". `Refused` is a subclass, so this
            # catches both it and anything else the engine calls an
            # error.
            raise ToolFailure.new(error.message || "the copy could not be read")
          end

        # Asked as the key `Import.report` read the levels as. With none, the
        # report's list is empty because nothing was asked (REVIEW 3054).
        trust_asked = !Import.home_key(@db.path).nil?
        trust = report.identity_trust
        notes = report.notes
        blocks = report.blocks

        JSON.build do |json|
          json.object do
            json.field "path", path
            json.field "copy_id", report.copy_id
            json.field "base_root", report.base_root
            # How that base was arrived at (#430): the name and kind of
            # the earliest row home holds for it, and home's clock on
            # that row. An assistant reading this over a `.burl` it did
            # not watch being written has the hash and nothing else, and
            # a base chosen wrongly and one chosen rightly are the same
            # 64 characters -- `kind` is what makes the difference
            # askable. Null when the row has been pruned since.
            json.field "base_name", report.base_name
            json.field "base_kind", report.base_kind
            json.field "base_created_at", report.base_created_at
            json.field "theirs_root", report.theirs_root
            # The friendly non-event, forwarded rather than flattened
            # into an empty listing: "this copy has not moved since you
            # last drained it" and "this copy changed nothing" are
            # different answers, and `detail` names the import that
            # consumed it.
            json.field "nothing_to_do", report.nothing_to_do
            json.field "detail", report.detail
            # The two questions worth asking before a drain, answered as
            # booleans so they cannot be got wrong by counting: would
            # anything conflict, and would anything change at all.
            json.field "clean", report.clean?
            json.field "empty", report.empty?
            json.field "decoration", report.decoration
            # The terminal report's words: the count line, then a row for each
            # person or agent. Null rows when nothing was asked.
            json.field "trust_asked", trust_asked
            json.field "trust", trust_asked ? report.trust_line : TRUST_NOT_ASKED
            json.field "trust_count", trust_asked ? trust.size : nil
            json.field "trust_rows" do
              if trust_asked
                json.array { trust.first(limit).each { |change| json.string change.row_text } }
              else
                json.null
              end
            end
            json.field "conflict_count", report.conflict_count
            json.field "attachment_count", report.attachment_count
            json.field "attachment_bytes", report.attachment_bytes
            json.field "settings_count", report.settings_count
            # A fork names itself in the window's words (plan 280 backlog):
            # `line`, `outside` (what the import does outside the fork, or
            # that it touches nothing there) and `linked` (null when its
            # *Linked from home* folder was found). Null for a whole-notebook
            # copy. A row whose note is outside the fork has `outside: true`.
            json.field "fork" do
              if fork = report.fork
                json.object do
                  json.field "line", fork.line(File.basename(path))
                  json.field "outside", fork.outside_line
                  json.field "linked", fork.linked_line
                end
              else
                json.null
              end
            end
            json.field "note_count", notes.size
            json.field "block_count", blocks.size
            json.field "truncated", notes.size > limit || blocks.size > limit || trust.size > limit
            json.field "notes" do
              json.array do
                notes.first(limit).each do |change|
                  json.object do
                    json.field "stable_id", change.stable_id
                    json.field "title", change.title
                    json.field "kind", change.kind
                    json.field "outside", change.outside
                  end
                end
              end
            end
            json.field "blocks" do
              json.array do
                blocks.first(limit).each do |change|
                  json.object do
                    json.field "note_stable_id", change.note_stable_id
                    json.field "note_title", change.note_title
                    json.field "block_stable_id", change.block_stable_id
                    json.field "kind", change.kind
                    json.field "outside", change.outside
                    json.field "preview", change.preview
                    # A table row listed by cell (plan 1009, TABLE-RESOLVE):
                    # the cell's index, with `preview` naming the row and
                    # its column.
                    change.cell.try { |cell| json.field "cell", cell }
                  end
                end
              end
            end
            # Said in the result and not only in the schema, for
            # `burl_database_create`'s `serving` reason: a model that has
            # just been handed a merge plan has every reason to try
            # applying it next, and it needs to learn here that there is
            # nothing here to apply it with.
            json.field "applied", false
            json.field "note", "Nothing was written. This is a preview: burl-mcp has no tool " \
                               "that drains a copy. Import from a copy... in burl's F10 menu is " \
                               "where a person does it."
          end
        end
      end

      # The conflict queue a drain already left behind.
      #
      # The report above is the future tense of a merge; this is the
      # past tense of one, and without it a model can be told
      # `conflict_count: 3` by a report and then has no way to learn
      # what those three are. `Database#pending_conflicts` resolves all
      # three sides out of the object store — which is the reason it
      # exists and the reason the queue holds hashes rather than copies
      # of the text — so what comes back here is base, mine and theirs
      # as text, not as identifiers a model would have to chase.
      #
      # `scalar` is forwarded and is not decoration. A scalar row is a
      # note field both sides changed (title, parent, format, icon,
      # sort key), and `Import` parks the *note's* stable id in
      # `block_stable_id` for it; its three texts are rendered
      # `field: value` lines rather than block text. A reader that
      # assumed every row was a line of a body would describe a retitle
      # as a body conflict.
      private def conflict_list(args : JSON::Any) : String
        limit = change_limit(args)
        rows = @db.pending_conflicts

        JSON.build do |json|
          json.object do
            # From the list rather than from `#pending_conflict_count`,
            # which is a second query against a database burl may be
            # writing to between the two. One read, one number, and no
            # window in which the count contradicts the rows beside it.
            json.field "count", rows.size
            json.field "truncated", rows.size > limit
            json.field "conflicts" do
              json.array do
                rows.first(limit).each do |row|
                  json.object do
                    json.field "id", row.id
                    json.field "import_id", row.import_id
                    json.field "note_stable_id", row.note_stable_id
                    json.field "note_title", row.note_title
                    json.field "block_stable_id", row.block_stable_id
                    json.field "scalar", row.scalar?
                    # Which block set `block_stable_id` names (#525).
                    # Emitted beside `scalar` rather than folded into
                    # it, because before this field `scalar: false`
                    # *meant* "a block in `blocks`" on the wire, and a
                    # guidance row would have inherited that reading
                    # silently. An assistant is the audience most likely
                    # to be reading a note's guidance in the first
                    # place, so this is the surface where the
                    # distinction is least affordable to leave implicit.
                    #
                    # `'body'` on a scalar row, where the column is
                    # inert -- `scalar` is the field that answers that
                    # row, and this one is only meaningful when it is
                    # false.
                    json.field "block_set", row.block_set
                    # `base` and `mine` are nullable for two different
                    # reasons and the distinction survives the wire:
                    # a null `base` means the block is new on both sides
                    # and has no common ancestor to show; a null `mine`
                    # means mine deleted it and theirs edited it, which
                    # the engine settled as deletion-loses-to-edit and
                    # queued so the override is visible.
                    #
                    # `mine` is read **live** since #384 — the block or
                    # the note as it stands now, not as it stood when
                    # the drain queued the row — which matters more here
                    # than on any other surface: an assistant reading
                    # this table is a second writer on a file whose
                    # owner is editing it (ADR-0015), so a queue-time
                    # copy could have been stale before the answer was
                    # composed.
                    json.field "base", row.base_text
                    json.field "mine", row.mine_text
                    json.field "theirs", row.theirs_text
                    # A table cell's row (plan 1009, TABLE-RESOLVE): the
                    # three texts above are that one cell's values, and
                    # answering it changes that cell alone. Absent on a
                    # whole-line row.
                    if cell = row.cell
                      json.field "cell", cell
                      json.field "column", row.column
                      json.field "row", row.row_label
                    end
                    # A card both copies moved to different lanes: the three texts
                    # are the card's own line, and the lanes are named here.
                    if lane = row.lane
                      json.field "lanes" do
                        json.object do
                          json.field "base", lane.base
                          json.field "mine", lane.mine
                          json.field "theirs", lane.theirs
                        end
                      end
                    end
                    # ADR-0055: the file an attachment row is about, and
                    # whether theirs' bytes are here to take.
                    json.field "attachment", row.attachment
                    json.field "theirs_present", row.attachment_theirs.try(&.present)
                    # A scalar row's two field lists (#385), empty for a
                    # block row. The three texts above render
                    # `asked_fields` and nothing else: those are the
                    # fields the note does *not* hold theirs' value for,
                    # so they are what answering this row decides.
                    # `settled_fields` is the rest of what the row was
                    # queued for — the note already carries theirs'
                    # value there, usually because the drain applied it
                    # on its way past.
                    #
                    # Reported rather than dropped because a reader that
                    # only saw the texts would describe a two-field row
                    # as a one-field one. Reported *separately* because
                    # before #385 they were one list and `mine` named a
                    # value the database no longer held.
                    json.field "asked_fields" do
                      json.array { row.asked_fields.each { |f| json.string f } }
                    end
                    json.field "settled_fields" do
                      json.array { row.settled_fields.each { |f| json.string f } }
                    end
                    json.field "created_at", row.created_at
                  end
                end
              end
            end
            json.field "resolvable_here", false
            json.field "note", "Read-only. burl-mcp has no tool that resolves a conflict — " \
                               "both answers discard something somebody wrote, so the resolver " \
                               "in burl is where a person answers these."
          end
        end
      end

      # The *other* conflict queue: the one a concurrent write leaves
      # behind while somebody is sitting in front of the file (#365).
      #
      # `#conflict_list` above reads `merge_conflicts`, which is what a
      # drain parks. #338's rows go to `write_conflicts`, which is a
      # different table asking a different question, and until this tool
      # nothing on this side of the wire could read one back. That gap
      # was found live and it is worse than a missing listing: a
      # `burl_note_set_body` answers `awaiting_resolution: true`, and
      # that response is the *only* notice the MCP side ever gets. The
      # session that received it can behave; the next session is blind,
      # and its most likely next move is another write over the very
      # lines a person has not answered yet.
      #
      # Deliberately a separate tool rather than a flag on
      # `#conflict_list`. `Burl::WriteConflicts`' module comment argues
      # the two mechanisms apart at length -- one is anchored to an
      # import, the other to a block; one is answered in a modal, the
      # other in the body editor's gutter; one stores hashes, the other
      # is the only copy of its text -- and a row shape that had to
      # carry `import_id` *or* `number` depending on a parameter would
      # be one listing pretending to be two.
      #
      # Read-only for #149's reason, exactly as its sibling is.
      # `Database#resolve_write_conflict!` is one call from here, and
      # every answer it takes discards a version somebody wrote -- which
      # is why burl's own resolver binds neither answer to Enter. The
      # decision stays with the person at the screen; this tool is only
      # how a later session learns that it is owed.
      private def write_conflict_list(args : JSON::Any) : String
        limit = change_limit(args)
        rows = @db.write_conflicts
        listed = rows.first(limit)

        # Rowids, resolved once per *note* rather than once per row. A
        # line carrying three incoming versions is three rows naming one
        # note and `limit` is 200 by default, so the obvious inline
        # lookup is a query per row for an answer that repeats.
        note_ids = {} of String => Int64?
        listed.each do |row|
          note_ids.put_if_absent(row.note_stable_id) do
            @notes.resolve_stable_id(row.note_stable_id)
          end
        end

        JSON.build do |json|
          json.object do
            # `count` is rows and `lines` is decisions, and they differ
            # whenever a line collected more than one incoming version.
            # Both are here because both are true answers to different
            # questions: a caller sizing its own output wants rows, and
            # a caller telling a person how much they are owed wants
            # lines -- which is the number burl's own footer shows, one
            # per mark in the gutter.
            #
            # Both derived from the one list rather than from
            # `#write_conflict_count`, which is a second query against a
            # database burl may be writing to between the two. One read,
            # and no window in which a number contradicts the rows
            # beside it -- `#conflict_list`'s reason for the same
            # choice.
            json.field "count", rows.size
            json.field "lines", rows.map(&.block_stable_id).to_set.size
            json.field "truncated", rows.size > limit
            json.field "conflicts" do
              json.array do
                listed.each do |row|
                  json.object do
                    json.field "id", row.id
                    # The rowid beside the stable id, resolved rather
                    # than carried on the row, because every other tool
                    # here takes an integer `id` -- `burl_note_read`
                    # included. Without it this listing names a note no
                    # other tool in the table can be pointed at, which
                    # would leave a client knowing a decision is owed
                    # and unable to go and look at it. Null is possible
                    # in principle and means the note is gone from
                    # `notes` while its block is not; a reader should
                    # treat the stable id as the identity either way.
                    json.field "note_id", note_ids[row.note_stable_id]?
                    json.field "note_stable_id", row.note_stable_id
                    json.field "note_title", row.note_title
                    json.field "block_stable_id", row.block_stable_id
                    # A row is one version of a line, not one decision.
                    # `number` is its place in that line's list, 1-based
                    # and oldest first, and `of_line` is how many the
                    # line carries -- so a reader can say "2 of 3"
                    # without grouping the array itself. The body's own
                    # text is version 0 and is never a row here.
                    json.field "number", row.number
                    json.field "of_line", row.of_line
                    # How this version arrived, which #338 records
                    # rather than lets anybody infer from which side
                    # kept the block's stable id. "submitted" is a
                    # writer sending this line while the owner had their
                    # own on screen; "stored" is work already saved in
                    # the file when the owner's editor flushed over it.
                    json.field "origin", row.origin.to_column
                    # `base` is null when the line is new on both sides
                    # and there is no common ancestor to show. `mine`
                    # never is: it is read live out of `blocks` through
                    # a JOIN, so it describes the line as it stands now
                    # rather than as it stood when the row was queued,
                    # and a row whose line has been deleted is not
                    # returned at all.
                    #
                    # The drain queue reads mine live too since #384,
                    # and this comment used to name that as the
                    # difference between the two tables. What is left of
                    # it is storage: there is no copy of mine here
                    # because the live block *is* mine, where
                    # `merge_conflicts` keeps a hash its own field rule
                    # still needs. `Burl::Conflicts`' module comment
                    # carries both halves.
                    json.field "base", row.base_text
                    json.field "mine", row.mine_text
                    json.field "theirs", row.theirs_text
                    json.field "created_at", row.created_at
                  end
                end
              end
            end
            json.field "resolvable_here", false
            json.field "note", "Read-only. mine is what the note holds now; theirs is a " \
                               "version that was never applied and this queue is its only " \
                               "copy in the file. burl-mcp has no tool that answers one — " \
                               "both answers discard something somebody wrote, so the person " \
                               "at the screen answers these in burl's gutter. Do not rewrite " \
                               "a note listed here to \"fix\" it: a second write takes that " \
                               "decision away from them."
          end
        end
      end
    end
  end
end
