module Burl
  # The root `Archive` section (#538): the one place an archived note is
  # drawn, and the identity every layer agrees on.
  #
  # **A constant rather than a title literal, and that is the whole
  # reason this module exists.** Paul's ruling is one root `Archive`
  # section and archived notes reparented under it, so the app draws it,
  # the MCP's archive transition moves notes into it, and a drain has to
  # decide whether two files' sections are the same section. Matching on
  # the *title* would make all three agree only until somebody renames
  # the row, and would make a note somebody happened to call "Archive"
  # into the section by accident.
  #
  # So the section is named by `stable_id`, which is what every other
  # identity question in this file is answered by since ADR-0016 part 1
  # -- `Notes#resolve_stable_id` is the lookup, and it is the same call
  # a `[[Text::id]]` link resolves through.
  module Archive
    # The section's identity: a **well-known** `stable_id` rather than a
    # minted one, which is the one place in this codebase where that is
    # the right answer.
    #
    # `Notes.new_stable_id` mints a fresh UUIDv7 per note precisely so
    # two notes never claim one identity. The Archive section wants the
    # opposite property: two files that have each grown a section must
    # recognise them as **one** section when either is drained into the
    # other, or the merge produces two Archive rows and every archived
    # note under one of them looks moved. A minted id cannot do that --
    # the two files were never in contact when they made it.
    #
    # It is deliberately not a value `.new_stable_id` would produce: 24
    # zero digits, then `0a2c417e`, which is `archive` with the letters
    # SQLite would not accept as hex knocked out. A UUIDv7 hexstring
    # carries a millisecond timestamp in its leading digits and cannot
    # be all zeros, so a file can hold this row and every minted row
    # without the two kinds ever meeting.
    SECTION_STABLE_ID = "0000000000000000000000000a2c417e"

    # What the section is called when it is first made. A *default*, not
    # an identity -- renaming it is a person's business and changes
    # nothing above, which is the point of naming the row by id.
    SECTION_TITLE = "Archive"

    # **Where the section sits: it is appended, so it lands last among
    # the roots at the moment it is made.** A decision, recorded here
    # rather than left to whichever fixture first needed a number.
    #
    # The identity above is a constant and this deliberately is not,
    # and the reason is that the two properties are incompatible:
    # **"the same key in every file" and "last among the roots" cannot
    # both hold, because last depends on which siblings a file has**,
    # and no two files have the same ones. A fixed key would have to
    # name a fixed *position*, which is last in no file in particular.
    #
    # So `Notes#next_sort_key(nil)` produces it — `SortKey.after(MAX)`
    # plus the writing device's suffix — and `Burl::SortKey` stays the
    # only thing that has ever written the column, which is the rule
    # schema.sql states and which a hand-written constant would break.
    #
    # The accepted cost, stated so the next reader meets a decision
    # rather than a surprise: `sort_key` is in `Import::SCALAR_FIELDS`,
    # so two files that each grew a section independently hold that one
    # note at two positions and a drain has to pick one. That is a
    # cosmetic reorder, never data loss — which is the comparison that
    # decided it, since the other option's failure mode is the section
    # not being out of the way at all.
    #
    # **And what a render fixture pins is the fixture, not this.** The
    # demo seed's roots are `V<suffix>` and `W<suffix>`, so the section
    # appends as `X<suffix>` — one character at the front, which is why
    # no existing row index moves — and under `harness.sh`'s pinned
    # `BURL_DEVICE_ID` the seed's suffix and the session's are the same
    # six characters, so a scenario can spell the whole key. In real
    # use the suffix is the writing device's and the key differs per
    # file. A reader meeting a literal key in a seed should not
    # conclude this one is fixed.

    # Whether `note` **is** the Archive section, as opposed to a note
    # archived inside it. The two questions are separate and both have
    # to be askable: the section is a live, editable container, so
    # `note.archived?` is false for it, and the tree draws it as a
    # section rather than as a row.
    def self.section?(note : Note) : Bool
      note.stable_id == SECTION_STABLE_ID
    end

    # Raised when something asks to archive the Archive section, which is
    # the one note that cannot be put inside itself.
    class Error < Exception
    end

    # The transition (#538): the section exists, the note moves into it,
    # the flag goes on it and on every note under it, and each one's
    # unpinned history goes (#564).
    # **The one write an archived note accepts.**
    #
    # It is **not** the only thing that sets the flag true, which this
    # comment claimed until it was checked: `Conflicts.resolve!` does
    # too, at `conflicts.cr:945` --
    # `when "archived" then notes.set_archived(note_id, theirs.archived)`
    # -- and `archived` is in `Import::SCALAR_FIELDS`, so that arm is
    # reachable by any drain whose peer archived a note.
    #
    # The difference matters to a reader: this method is
    # reparent-then-flag-then-squash, and the conflict path is **flag
    # only**. So `archived = 1` does not imply "inside the `Archive`
    # section", and anything inferring one from the other is wrong.
    # Filed as https://todo.sr.ht/~ninjapanzer/burl/562. A descendant
    # this method flags is inside the section by ancestry, not as a
    # direct child of it.
    #
    # **And `Notes#restore` is a third, since #558.** Restoring a
    # deleted archived note has to give the flag back, or the undo
    # silently changes the note and its hash -- so `#restore` sets it
    # from the row it was handed, and `burl_note_restore` reaches that,
    # which means the MCP has a path to an archived note that does not
    # come through here.
    #
    # It differs from the conflict path in the other direction: a
    # restore puts back **both** halves, because it is replaying a pair
    # it captured rather than deciding either. So the three writers are
    # this one (sets both, decides both), `#restore` (sets both,
    # decides neither) and `Conflicts.resolve!` (sets one). #562 is
    # about the third.
    #
    # The order is load-bearing in two places. The move has to happen
    # while the note is still writable, because the refusals decline
    # every other write path on an archived note -- including a move
    # within the Archive -- and the guard is asked inside the window, so
    # "reparent, then flag" is still the order. **And the two are one
    # window** (`Notes#atomically`, plan 285 backlog (b)): a refusal of
    # either leaves neither. Two windows let a failure between them leave
    # a live note under `Archive`, or -- on the un-archive side -- a
    # flagged note outside it, which nothing can reach.
    #
    # **The squash is last, and it has to be.** `#set_archived` ends in
    # `Merkle#touch!`, which rehashes the path and publishes a new live
    # root -- so only after it is the pre-archive object unreachable and
    # the post-archive one live. Squashing first would either delete
    # nothing or delete the version the tree still names.
    #
    # `#squash_note!` keeps every object something still points at, so
    # what this drops is the note's old versions **that nothing else
    # needs**: a version a published copy's fork pin holds as a merge
    # base survives, and the bytes come back when that pin ages out and
    # the next compaction runs. That is Paul's "squash A" and it is why
    # archiving can never make `Import.require_base!` refuse a drain.
    #
    # **Returns how many objects the squashes collected**, summed over the
    # notes it flagged, as `Archived#dropped`, beside the ids it flagged
    # (#538, #564).
    #
    # **Nothing in the UI displays it, deliberately.** #538's gesture
    # reported it in the footer until the premise behind that report was
    # refuted: this count is a strict subset of what `#gc!` deletes on
    # the same reachability, and `Database#compact!` runs `#gc!` unasked
    # behind `App#save_or_compact!`. So the squash collects nothing that
    # was not already going -- it brings one note's collection forward
    # -- and a figure shown at the moment of the gesture attributed a
    # loss to it that it does not cause.
    #
    # The value is still worth returning. It distinguishes "archived,
    # collected nothing" from "did not archive", which a caller reading
    # the tree cannot, and it is the honest measure of what this call
    # freed for anybody counting bytes rather than warning a person.
    def self.archive!(notes : Notes, id : Int64) : Archived
      # Plan 285 (lane-busywrites; the audit, note 404): still more than
      # one window -- the section (when it is new), the move and the
      # subtree's flags (one window since lane-unarchiveone), then the
      # squashes. A squash refused after the flags have committed would leave the note archived
      # with its undo never pushed (the caller raises before `push_edit`),
      # so this waits for the lock even inside a caller's refuse-at-once
      # scope (the UI's frame).
      WriteTransaction.waiting do
        section = notes.archive_section!
        raise Error.new("the Archive section cannot be archived") if id == section.id
        stable_id = notes.find(id).try(&.stable_id) ||
                    raise Error.new("no note #{id} to archive")
        # The flag goes on the whole subtree: `ReadOnly.check!` reads each
        # row's own flag, so a folder flagged alone would leave its
        # children writable (#564, Paul's ruling 2026-09-16). Only the
        # folder moves; its descendants keep their places under it, and
        # `#archive_descendants!` reads them inside this window.
        flagged = [] of Note
        notes.atomically do
          notes.archive_into!(id, section.id, notes.next_sort_key(section.id))
          flagged = notes.archive_descendants!(id)
        end
        # One squash per note this call flagged: the expensive half of a
        # cascade. A descendant flagged before was not changed here.
        dropped = notes.merkle.squash_note!(stable_id) +
                  flagged.sum(0_i64) { |d| notes.merkle.squash_note!(d.stable_id) }
        Archived.new(dropped, [id] + flagged.map(&.id))
      end
    end

    # What `.archive!` did: the objects its squashes collected, and every
    # note it flagged, the target first. An undo clears exactly `flagged`,
    # so it needs no second read of a subtree another process may have
    # changed since.
    record Archived, dropped : Int64, flagged : Array(Int64)

    # The notes at and under `id` whose flag disagrees with where they
    # now are, each with the flag it should have: archived inside the
    # section, live outside it (plan 280, CASCADEDRAIN). A drain and a
    # conflict pick write `parent` and `archived` separately, so either
    # can leave a live note inside the Archive or an archived one
    # outside, and each settles the notes it touched with this. Paul,
    # 2026-10-31: "The place wins", and a live note landing inside is
    # flagged rather than refused.
    #
    # **Inside is `ReadOnly.inside_archive?` of the parent**, the
    # question `ReadOnly.check_enter!` asks before it refuses a move or a
    # create: the section, or an archived note, at or above it. One
    # predicate, so a note a person may not file somewhere is never left
    # live there by a drain. The one shape where it differs from "the
    # section is above" is an archived note outside the section (#562's
    # split, reachable today only by a pick on `archived` alone): a note
    # filed under it is flagged, not left as a live note under a
    # read-only one, which is #564's own defect. Measured 2026-10-31 on
    # burl.burl: 300 archived notes, none outside the section.
    #
    # **The section itself answers nothing.** It is live, and every note
    # under it is settled by its own touch: a drain that makes the
    # section also makes or moves everything it holds. Settling from the
    # section would give each note below the section's own outside place,
    # and the result would then depend on the order notes were touched
    # in. Everywhere else a note's subtree shares its place: the notes
    # between the two all take the same answer.
    #
    # Read only; the caller writes, `Import` raw inside its pass (the
    # pass rehashes the whole tree after) and `Conflicts.resolve!`
    # through `Notes#set_archived`.
    def self.misplaced(conn : DB::Connection | DB::Database, id : Int64) : Array({Int64, Bool})
      row = conn.query_one?("SELECT parent_id, stable_id, archived FROM notes WHERE id = :id", id,
        as: {Int64?, String, Bool})
      return [] of {Int64, Bool} unless row
      parent_id, stable_id, archived = row
      return [] of {Int64, Bool} if stable_id == SECTION_STABLE_ID
      inside = parent_id ? ReadOnly.inside_archive?(conn, parent_id) : false
      out = [] of {Int64, Bool}
      out << {id, inside} if archived != inside
      conn.query(<<-SQL, id, inside ? 1 : 0) do |rs|
        WITH RECURSIVE down(id) AS (
          SELECT id FROM notes WHERE parent_id = ?
          UNION ALL
          SELECT n.id FROM notes n JOIN down ON n.parent_id = down.id
        )
        SELECT notes.id FROM notes JOIN down ON notes.id = down.id WHERE notes.archived != ?
        SQL
        rs.each { out << {rs.read(Int64), inside} }
      end
      out
    end
  end
end
