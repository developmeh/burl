# The reading and editing topics (plan 1689). Topic text for `burl_help`; see help_topics.cr.
module Burl
  module MCP
    module HelpText
      READING_EDITING = {
        "reading" => <<-TEXT,
          burl_note_read: how a note comes back.

          Versions. `hash` names the exact version you read. Pass it back as
          burl_note_set_body's `base` and your rewrite is merged with anything
          written in between instead of replacing it. Every page of one read is
          the same version: the cursor carries the version the first page came
          from, every later page is cut from it, and every page's `hash` is that
          version, so the pages joined in order are one body and `hash` is what
          burl_note_set_body takes as `base` for it. `current_hash` is the note's
          live version: when it differs from `hash`, somebody changed the note
          since your first page, and a write with `hash` as `base` merges with
          their change rather than undoing it. A read whose version can no longer
          be read is rejected, and you must start again without `after`.

          Lines. `blocks` lists this body's line ids IN ORDER, and by default it is
          those ids and nothing else: an array of strings that lines up one for
          one with `body` split on newlines, because that split is exactly how the
          note is stored. Pass an id back in burl_note_set_body's `lines`
          argument, or to burl_note_set_line, to say which line you mean instead
          of replacing the whole body. You do NOT need blocks:"full" to write a
          line: zip the ids with body's lines. Ask for "full" only when you want
          each line's text repeated beside its id, and pass false to leave `blocks`
          out entirely. On a large note that is the difference between an answer
          and a result your client rejects for being too big.

          Pages. A big note comes back one page at a time, and you must check
          `next`. `body` is this page's text, `blocks` is this page's ids, `from`
          is the 0-based line the page starts at, and `line_count` is how many
          lines the whole note has. `next` is ALWAYS present: null means you have
          the whole note, and any other value is a cursor to pass back, unchanged,
          as `after` for the following page. A note that fits comes back whole
          with `next` null. Reading `body` and ignoring `next` on a large note
          gives you a PREFIX that looks like a whole note.

          Sections. `section` (markdown notes only) reads one heading's lines:
          the heading and every line before the next heading of the same or a
          higher level. A missing or ambiguous heading is rejected, listing the
          candidates and their ids. The answer adds section {heading, level,
          first, last}; `from` and `line_count` stay the whole note's, and `next`
          is null at the section's end.

          Conflicts and damage. `write_conflicts` counts the lines of this note
          already waiting on the owner's decision; a non-zero count means somebody
          is owed an answer about text in it, so say so rather than writing the
          note again. `unreadable` appears only when this note's stored version is
          damaged and cannot be read: the text is still right, but a write sending
          this hash as `base` is rejected, so say so; burl_note_append rewrites it.
          Then `guidance.own` may be true with `guidance.hash` null: the note has
          guidance of its own that cannot be read, and burl_guidance_read says it
          is blocked.

          Memo. A first page (no `after`) may carry `memo` {remarks, new_remarks,
          open_questions, new_answers}, so you can decide whether to read the
          margin or the answers. `remarks` counts what burl_annotation_list
          returns for this note by default; `new_remarks` is how many of them
          this session has not been shown by burl_annotation_list, which marks
          the remarks it returns as seen. `open_questions` counts unanswered
          questions; `new_answers` counts answered ones whose answer this session
          has not read through burl_question_answers, which marks them seen, and a
          changed answer is new again. A question closed as stale is neither open
          nor a new answer. `memo` is left out when all four are 0.
          TEXT
        "editing" => <<-'TEXT',
          Editing a note: the whole of the rules the server instructions summarize.

          The person who owns this database may have burl open on it at the
          same time; their app picks up your writes within a frame. Prefer
          small, targeted edits over rewriting a whole body, and read a note
          before replacing its text. To change one line, use
          `burl_note_set_line` with the `stable_id` that line has in
          `burl_note_read`'s `blocks`: rewriting a whole note to change a
          line of it means sending the whole note, which on a long note is
          far more text than the edit. To add lines, use
          `burl_note_insert_lines` after a line's `stable_id`; to rewrite or
          delete a run of lines, `burl_note_replace_lines` from one
          `stable_id` to another. Each carries only the lines it changes.
          To find the line in a long note without reading all of it,
          `burl_note_grep` returns the lines that match with their
          neighbours and ids (plain text unless `regex: true`); in a
          markdown note, `burl_note_read`'s `section` reads one heading's
          lines and `burl_note_insert_lines`' `under` adds to the end of
          one, by its heading.
          When you do replace a whole body,
          pass the hash `burl_note_read` gave you as `burl_note_set_body`'s
          `base`: the write is then merged with whatever landed in between
          instead of overwriting it.

          **A write that carries a `base` has to carry `lines`, not `body`,
          and `body` with a `base` is rejected.** A base-relative merge
          needs to know which line is which, and a bare body cannot say:
          identities would be assigned by position against the base, which
          is correct only when the base is the exact version that body came
          from. An older hash you are still holding is *wrong* rather than
          merely stale -- it moves every line's identity after the first
          difference, and the merge then does its correct work on the wrong
          lines.

          Pair the ids in `burl_note_read`'s `blocks` with the lines of the
          `body` it returned, in order, and send that as `lines` — one
          entry per line, `stable_id` null on a line you are adding.
          **You pair them against the note you just read, which is always
          the right pairing; the server pairing them against a `base` is
          the thing that is only right when the base is that same read.**

          That read also reports
          `write_conflicts` — how many lines of the note are already
          waiting on the owner's decision. A non-zero count means somebody
          owes an answer about text in it: say so rather than writing the
          note again.

          `force: true` is for a write that read nothing, and it is not an
          overwrite: a line that already has text keeps it. For each such
          line your forced version is filed as a "sent" proposal the owner
          picks in their gutter, `merge.conflicts` counts them and
          `merge.awaiting_resolution` is true, so stop and say so rather
          than writing again. A line that is empty takes your text, a new
          line is added, and a line you drop or blank that has text stays,
          which `merge.diverged` reports. So the note after a forced write
          is not the text you sent: read it again. `merge.base` is null, as
          there was no base. Use `base` when you can: it also merges your
          edit into a line they changed, which `force` never does.

          `burl_note_create`, `burl_note_set_body`, `burl_note_set_line`,
          `burl_note_insert_lines`, `burl_note_replace_lines` and
          `burl_note_append` answer with the note's identity, its
          `hash`, its `write_conflicts` count and the `merge` verdict —
          and deliberately not with the note's text or its lines. On a
          large note that echo is big enough for the whole answer to be
          rejected before you can read it, which is how a write that
          succeeded comes back looking like a failure. Because `hash` is
          in the answer, those six chain: you can write twice in a row
          without reading in between. When `merge.diverged` is true the
          note now spells lines your write did not, so read it again
          before writing to it a second time.

          Those six only. `burl_note_rename`, `burl_note_move` and
          `burl_note_set_format` answer with the note's fields and no
          `hash`, so a rename does not hand you a `base` for a following
          body write — read the note again for that. The task tools carry
          `merge` but no `hash`. `burl_note_delete` and
          `burl_note_restore` have their own shapes, and delete's is the
          one answer here that is deliberately large: it carries the whole
          deleted subtree because that payload is the only undo on this
          side.

          burl_note_set_body, in full:

          Replace a note's entire body text. Read the note first — this
          discards whatever was there. To add to a note, use burl_note_append.

          Pass exactly one of base or force, always. base is the hash
          burl_note_read returned for the version you edited, and the write is
          three-way merged against anything that landed in between, using the
          same merge burl's own editor uses: a line only the other writer
          changed keeps their version, a line only you changed keeps yours, and
          a genuine collision keeps the version the person at the screen has.
          The result reports merge.diverged; when that is true the note spells
          lines your body does not, so read the note again before you write to
          it a second time — the result says that the note moved, it does not
          carry the note's new text. force: true is for a write that read
          nothing, and it never replaces a line that has text: that line keeps
          its text and yours is filed as a proposal the owner picks
          (merge.conflicts, merge.awaiting_resolution true), an empty line
          takes your text, and a line you drop or blank that has text stays
          (merge.diverged). The note afterwards is not the body you sent, so
          read it again. base is what you want almost always. A base the
          database has since compacted away is rejected rather than downgraded
          to a forced write.

          merge.awaiting_resolution true means a collision was queued for a
          person: your version of those lines is not in the note, it is parked
          in this file's conflict queue with a mark in the owner's editor until
          they answer it, and merge.conflicts says how many. Stop and tell them
          rather than writing the note again — a second write is how that
          decision gets taken away from them.

          Pass exactly one of body or lines, always. body replaces the whole
          text as one string; with base, the merge still has to guess which of
          your lines is which existing line, by position, so a line inserted or
          removed partway through can mislabel every line after it. lines names
          each line explicitly instead: an array of {stable_id, text}, where
          stable_id is what burl_note_read's own blocks field returned for that
          line. Omit stable_id on a line to make it new — this is never
          inferred from matching text, so two identical lines are never
          silently treated as one; give the id when you mean "this is still
          that line" and leave it out otherwise. An id burl_note_read did not
          just show you for this note — most plausibly one copied from a
          different note's read — is rejected rather than guessed at.

          burl_note_set_line, in full:

          Replace a single line of a note, named by the stable_id
          burl_note_read gave it. Prefer this over burl_note_set_body whenever
          you are changing one line or a few: set_body makes you send the whole
          note back to change any of it, and on a long note that is far more
          text than the edit.

          Pass exactly one of base or force, always, and they mean what they
          mean on burl_note_set_body. base is the hash burl_note_read returned
          for the version you took the stable_id from, and the write is
          three-way merged against anything that landed in between. force: true
          is for a write that read nothing: if the line has text its text stays
          and yours is filed as a proposal for the owner to pick
          (merge.awaiting_resolution true), and only an empty line takes it.
          Use base unless you cannot name a version.

          merge.diverged true means the note now spells lines your edit did
          not, so read the note again before writing to it a second time; the
          result does not carry the note's text. merge.awaiting_resolution true
          means a collision was queued for a person and your version of that
          line is not in the note — stop and tell them rather than writing
          again.

          stable_id must name a line of the version you are editing. Ids are
          unique across the whole database, so one copied from another note's
          read is rejected rather than guessed at. text is one line: to add
          lines use burl_note_insert_lines, and to replace or delete several
          use burl_note_replace_lines.

          TEXT
      }
    end
  end
end
