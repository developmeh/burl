# The shared section: every def and constant that more than one of
# the other seven needs.
#
# This was `argument and row plumbing` until #518, and the rename
# is the point rather than a tidy-up. *Plumbing* names a **kind**
# of code -- a small helper. *Shared* names a **relation** -- used
# by more than one section -- and the relation is what the layering
# rule actually turns on. A def lands here because two sections
# call it, whatever size it is.
#
# The distinction was not free. `build_query` and its seven clause
# readers are a 147-line grammar; under the old name they would
# have been a 147-line grammar filed under "argument plumbing",
# which is the name-stopped-describing-its-contents defect this
# repo has already paid for once (#507's `tags` field holding tags,
# pairs and priorities). A name that matches the rule's own
# predicate cannot rot that way: nothing is surprising in `shared`
# except something only one section uses.
#
# `ui/../layering-rules.sh` is the gate, and rule 3 is the row that
# matters: **every def or constant a section names that it does not
# define is here, or in the header above.** A section needing
# another section's def is a finding to move, never a reason to add
# a require -- the eight are reopenings of one class, so a require
# would not even be needed to make it compile. That is exactly why
# the rule is phrased as reach rather than as requires: a
# "does it require a sibling" check could never fail.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 4260-5684 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/shared.cr | tail -1)
#     git log -L 4260,5684:backend/src/burl/mcp/tools.cr "$split^"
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
#
# ## Why this file is baselined over `checks.burl-shape`'s 500-line rule
#
# **The two rules are in tension by construction, and layering wins.**
# `checks.burl-layering`'s rule 3 says a tool section may reach only
# `tools.cr` and this file, and that *"the remedy is always to move the
# def into `tools/shared.cr`, never to add a require"*. So every helper
# more than one section needs lands here by architecture, and this file
# grows whenever the tool surface does.
#
# #558 took it from exactly 500 non-comment lines to 501 with one
# field. The obvious fix was tried and is wrong: moving the structured
# query grammar's readers into `tools/query_args.cr` put this file at
# 410, and `burl-layering` then reported two NEW violations --
# `reads.cr` and `writes.cr` reaching `build_query` across a section
# boundary. The extraction was reverted whole.
#
# So this is baselined rather than split, and the decision a future
# reader actually has is the one neither rule states: **whether
# "shared" should be a set of files rather than one.** That is a change
# to `layering-rules.sh`'s two hardcoded names, not a change to this
# file, and it wants a ruling rather than a lane's convenience.

module Burl
  module MCP
    class Tools
      # Who this process's remarks are written as: the writer burl-mcp set
      # at startup ("burl-mcp on <host>", or `--as`), the same name its
      # body writes record. A handle with no writer still writes as an
      # agent, never as this machine's person. Here because SLICE MEMO's
      # reader is named from it as well as the annotation family's writes.
      private def agent_author : String
        (@notes.writer || Attribution.agent(nil)).author
      end

      @seen_marks : SeenMarks? = nil

      # This process's reader (SLICE MEMO): its Claude session, or its
      # author. Fixed at first use, because the environment does not
      # change under a running burl-mcp. Shared by the annotation, question
      # and note-read sections.
      private def seen_marks : SeenMarks
        @seen_marks ||= SeenMarks.new(@db.db, SeenMarks.reader(agent_author))
      end

      # Marks `items` seen by this session. The answer is `marked_seen`:
      # false when the marks could not be written. Nothing is announced,
      # because nothing a person sees has changed.
      #
      # A mark that wrote is saved, as a write is. The marks are already
      # committed by then and the save is only a checkpoint, so any save
      # failure is left to the next save, never raised out of a read that
      # already has its answer (burl-support, F1).
      private def mark_seen!(items : Array({String, Bytes})) : Bool
        outcome = seen_marks.mark!(items)
        if outcome.wrote
          begin
            @db.save
          rescue SQLite3::Exception
          end
        end
        outcome.marked
      end

      # The seen mark each answered question gets: its heading line's id
      # and a digest of its ticked items. Read by ticks rather than by
      # state, so it agrees with plan 1303's reader, where a stale heading
      # with a tick reads Answered and one without has nothing to see.
      # `ids` must come from the same read as `questions`.
      private def answer_marks(questions : Array(BurlMd::Question), ids : Array(String)) : Array({String, Bytes})
        questions.compact_map do |question|
          next if question.answers.empty?
          id = ids[question.line]? || next
          {id, SeenMarks.answer_digest(question.answers)}
        end
      end

      private def fetch(id : Int64) : Note
        @notes.find(id) || raise ToolFailure.new("No note with id #{id}")
      end

      # `#fetch`, plus the hash of the *same* revision it returned
      # (tickets #355, #356). Two reads would be two revisions — see
      # `Notes#find_with_hash` — and the hash is what every task tool now
      # merges its rewritten line against, so a hash naming a version the
      # body does not have is exactly the base that discards a peer.
      private def fetch_with_hash(id : Int64) : {Note, String?}
        @notes.find_with_hash(id) || raise ToolFailure.new("No note with id #{id}")
      end

      # `#fetch`, plus the one thing a task address needs that a note id
      # cannot carry: that the note's format is one the task reader has
      # a grammar for — todotxt, or markdown since #273.
      #
      # Loud rather than empty for the rest. A `plain` or `code` note
      # has no tasks in the sense that matters — parsing prose as
      # todo.txt would answer with a task per sentence — and the two
      # ways to say so are an empty list and an error. An empty list
      # reads as "you are done", which is a dangerous thing to tell
      # somebody about a note that is full of work; the format is named
      # in the message so the caller can see what it actually addressed.
      # A markdown note *without* checkboxes answers an honest empty
      # list instead, because a checkbox is exactly what a markdown task
      # would look like and this one has none.
      private def task_note(id : Int64) : Note
        note = fetch(id)
        check_task_format(note)
        note
      end

      # `#task_note` for the writers, which need the version they read
      # named so they can merge against it (#356). The format check is
      # the same one, shared rather than restated: a second copy of that
      # message is a second place for it to go out of date.
      private def task_note_with_hash(id : Int64) : {Note, String?}
        pair = fetch_with_hash(id)
        check_task_format(pair[0])
        pair
      end

      private def check_task_format(note : Note) : Nil
        return if Tasks.reads?(note.format)
        raise ToolFailure.new(
          "Note #{note.id} has format #{note.format.inspect}, so it holds no tasks. Only " \
          "#{Tasks::FORMAT} notes and #{Tasks::MARKDOWN_FORMAT} notes do — " \
          "burl_note_set_format can change it.")
      end

      # `#todotxt_note` with the read's hash, `#task_note_with_hash`'s
      # reason exactly (#356).
      private def todotxt_note_with_hash(id : Int64) : {Note, String?}
        pair = fetch_with_hash(id)
        check_todotxt_format(pair[0])
        pair
      end

      private def check_todotxt_format(note : Note) : Nil
        return if note.format == Tasks::FORMAT
        raise ToolFailure.new(
          "Note #{note.id} has format #{note.format.inspect}, not #{Tasks::FORMAT.inspect}, so " \
          "burl_task_create and burl_task_edit cannot address it: both write todo.txt fields " \
          "a #{Tasks::MARKDOWN_FORMAT} item has no slot for. burl_note_set_format can change " \
          "the format; burl_task_complete ticks a markdown checkbox as it is.")
      end

      # Every task tool's write, since ticket #356.
      #
      # ## What was wrong
      #
      # `burl_task_complete`, `burl_task_create` and `burl_task_edit` all
      # read a note's body, rewrote one line of the array they split it
      # into, and handed the whole thing to `Notes#set_body` — a
      # read-modify-write with no base and no check, which is
      # `Blocks#replace_all` and therefore last-writer-wins. A peer
      # writing inside that window was overwritten with no signal to
      # either side. #297 had already answered this for
      # `burl_note_set_body` and the task tools were simply never given
      # the same discipline, which is why the failure is the same one and
      # the fix is not: these tools take no `base` from the caller, so
      # the base is the version *they* read, and `#fetch_with_hash` is
      # what makes that version nameable.
      #
      # ## Merged rather than refused
      #
      # `Notes#merge_body`'s argument, one layer up. A refusal tells a
      # caller that ticked a box to try again because somebody edited a
      # different line, which is worse than the three-way merge already
      # sitting behind `Blocks#merge_buffer` — and `Side::Theirs` puts
      # the collision where #338 decided it goes: the person at the
      # screen keeps their line and this side's version is queued for
      # them to answer. The caller learns which happened from the `merge`
      # object, the same one `burl_note_set_body` answers with.
      #
      # ## Where the base blocks come from, and its one soft edge
      #
      # `Notes#blocks_at` aligns base blocks to body lines **by index**,
      # so a tool that rewrites a line in place (`#task_complete`,
      # `#task_edit`) lines up exactly, and one that appends
      # (`#task_create` without `parent_line`) gets a `nil` id for the
      # new last line, which is right. `#task_create` *with*
      # `parent_line` inserts, so every line below the insert is one slot
      # off its base — the coarse case `#blocks_at` describes at length.
      # It is coarse and not lossy: a line that no longer aligns is a
      # collision, and a collision keeps both versions. That is strictly
      # what `burl_note_set_body` has done with an inserted line since
      # #297, so it is an accepted property of the merge rather than a
      # new one this introduces.
      #
      # ## Nil base
      #
      # A note with no hash at all — nothing has ever hashed this
      # database — falls back to the write these tools did before, which
      # is what "no base" has always meant. It is deliberately not
      # `#note_set_body`'s refusal: that one is refusing a base the
      # *caller* chose and can re-derive, and there is no caller here to
      # tell.
      private def merge_task_body(note_id : Int64, base : String?,
                                  body : String) : Blocks::BufferMerge?
        blocks = task_base_blocks(note_id, base)
        if blocks
          @notes.merge_body(note_id, body, blocks)
        else
          @notes.set_body(note_id, body)
          nil
        end
      end

      # `#merge_task_body` for the two task tools that hand over
      # `{stable_id?, text}` per line rather than a whole body:
      # `#task_delete` since #373, and `#task_move`, whose whole
      # operation is lines changing slots (#363).
      #
      # Everything `#merge_task_body`'s header argues holds here, with
      # one substitution: the write underneath is
      # `Notes#merge_body_lines` rather than `Notes#merge_body`, so the
      # identities come from the caller's own array instead of being
      # matched up by index. `#task_delete`'s header carries that
      # argument at length — a removal or a reorder moves lines between
      # slots, and `#replace_all`'s index rule re-mints every one of
      # them.
      #
      # `Side::Theirs` for the same reason `#merge_task_body` passes it:
      # this is ADR-0015's second writer, and #338 leaves a collided
      # line as the person at the screen has it.
      #
      # `base` is already resolved to blocks here rather than passed as
      # a hash, because both callers need those blocks *before* the
      # write — they are what the caller's line ids are read off.
      private def merge_task_lines(note_id : Int64, base : Array(Blocks::Block)?,
                                   lines : Array({String?, String})) : Blocks::BufferMerge?
        if base
          @notes.merge_body_lines(note_id, lines, base, Blocks::Side::Theirs, remap_spans: true)
        else
          @notes.set_body_lines(note_id, lines, remap_spans: true)
          nil
        end
      end

      # `#merge_task_lines`' arguments for a write that added one line at
      # `index` to `before` (a body read as it stood): the base blocks, and
      # each line of `after` with the id its text had -- the base's, as
      # `#task_delete` pairs them, or the note's own when there is no base
      # -- and nil for the new line. When `after` has the same number of
      # lines (an empty last line reused), every line keeps its own id.
      private def created_lines(note_id : Int64, base : String?, before : String,
                                after : Array(String), index : Int32) : {Array(Blocks::Block)?, Array({String?, String})}
        base_blocks = task_base_blocks(note_id, base)
        blocks = base_blocks || @notes.blocks.of(note_id)
        ids = Blocks.split(before).each_index.map { |i| blocks[i]?.try(&.stable_id).as(String?) }.to_a
        ids.insert(index, nil) if after.size == ids.size + 1
        {base_blocks, after.map_with_index { |text, i| {ids[i]?, text} }}
      end

      # The blocks a task tool's read named, or nil where they cannot be
      # had — a base the object store has collected, a hash that is not
      # this note's own past, or a database that has never hashed at all
      # (`#fetch_with_hash` answering nil).
      #
      # Every caller treats nil the same way and `#merge_task_body`'s
      # last section argues it: fall back to the unmerged write these
      # tools did before #356, which is what "no base" has always meant
      # on this side. It is deliberately not `#note_set_body`'s refusal,
      # which is about a base the *caller* chose and can re-derive.
      private def task_base_blocks(note_id : Int64, base : String?) : Array(Blocks::Block)?
        return nil unless base
        begin
          @notes.blocks_at(note_id, base)
        rescue Notes::BaseMismatch
          nil
        end
      end

      # One task, address first.
      #
      # The body of this, and the argument for every field in it, moved
      # to `Tasks::Task#to_json` with #308 — when `burl-backend tasks`
      # became a second front-end that has to write the *identical*
      # object. Read it there. What is left here is the name this file's
      # other methods call it by.
      #
      # The move is the point rather than tidying: two copies of "what a
      # task is" would let the protocol surface and the shell surface
      # part company over whether an unadopted markdown item has a `due`,
      # and nothing would notice until a caller of one read the other's
      # documentation.
      private def write_task(json : JSON::Builder, task : Tasks::Task) : Nil
        task.to_json(json)
      end

      private def check_format(format : String) : Nil
        return if FORMATS.includes?(format)
        raise ToolFailure.new("format must be one of #{FORMATS.join(", ")}, got #{format.inspect}")
      end

      # A merge base is a content hash and nothing else: 64 lower-case
      # hex characters, which is what `Merkle.digest` produces.
      #
      # Checked for *shape* before it is looked up, and that is the whole
      # reason this exists rather than letting the lookup miss. A
      # truncated, upper-cased or entirely invented string would find no
      # object and be reported as "that version has been collected" --
      # advice that sends the caller off to re-read a note when what it
      # actually did was mangle the string it already had.
      private def check_hash(hash : String) : Nil
        return if hash.size == 64 && hash.each_char.all? { |c| c.ascii_number? || ('a'..'f').includes?(c) }
        raise ToolFailure.new(
          "base must be a note hash: 64 lower-case hex characters, exactly as " \
          "burl_note_read returned it. Got #{hash.inspect}.")
      end

      private def check_kind(kind : String) : Nil
        return if KINDS.includes?(kind)
        raise ToolFailure.new("kind must be one of #{KINDS.join(", ")}, got #{kind.inspect}")
      end

      # The one place an `Attachment::Kind` becomes a string, so the
      # value a listing emits and the value `#attachment_delete` matches
      # against cannot drift apart. `Enum#to_s.downcase` gives exactly
      # the three spellings `Kind.from_sql` parses.
      private def kind_name(attachment : Attachment) : String
        attachment.kind.to_s.downcase
      end

      # `source_path` is the file an attach took, written only there.
      private def write_attachment(json : JSON::Builder, attachment : Attachment, source_path : String? = nil) : Nil
        json.object do
          source_path.try { |path| json.field "source_path", path }
          json.field "note_id", attachment.note_id
          json.field "filename", attachment.filename
          json.field "kind", kind_name(attachment)
          # Derived, not stored, and worth emitting beside `kind`: it is
          # the distinction that decides what deleting this row costs
          # (bytes out of the `.burl`, versus a forgotten path), and a
          # model should not have to know that two of the three kind
          # names mean "inside the file" to see it.
          json.field "embedded", attachment.embedded?
          json.field "mime", attachment.mime
          # Null for a shortcut, deliberately — `shortcuts` stores no
          # size and burl does not stat the external path on every list,
          # because it may be on a slow mount or gone. A caller that
          # wants a linked file's size asks the filesystem.
          json.field "size", attachment.size
          json.field "created_at", attachment.created_at
          json.field "external_path", attachment.external_path
          # `present` or `absent` — git-annex's and git-lfs's words for
          # exactly this state (#333, ADR-0037). Emitted always rather
          # than only when it is interesting, because a field that shows
          # up only in the unusual case teaches a model that its absence
          # means nothing rather than that it means present.
          #
          # It matters more here than anywhere else in the tool surface.
          # `burl_attachment_list` is the *only* way an assistant can see
          # that a note has attachments at all, and nothing on this side
          # can read an attachment's bytes — so without this field a
          # handle with no bytes and a whole file are the same row, and
          # the only tool that could tell them apart is
          # `burl_attachment_delete`, which has no undo.
          json.field "presence", attachment.presence.to_s.downcase
          # The handle itself, and only when it is the only thing left: a
          # SHA-256 that names the bytes this file does not carry. It is
          # what a re-hydrating client would ask a peer for and what
          # verifies the answer. Null for a present attachment, where the
          # bytes are the answer, and null for `sqlar`, which has no
          # content hash at all (#60).
          json.field "content_hash",
            attachment.absent? ? @attachments.content_hash(attachment) : nil
        end
      end

      private def note_list(notes : Array(Note)) : String
        JSON.build do |json|
          json.object do
            json.field "count", notes.size
            json.field "notes" do
              json.array { notes.each { |note| write_note(json, note, body: false) } }
            end
          end
        end
      end

      private def write_note(json : JSON::Builder, note : Note, body : Bool) : Nil
        json.object { write_note_fields(json, note, body) }
      end

      # One live note as a whole tool result: `#write_note`'s fields plus
      # the two a single-note answer carries and a *listing* must not.
      #
      # `hash` is the note's content hash (ADR-0016 part 5), and it is
      # here because #297 gives it a job on this side of the wire: it is
      # the `base` a later `burl_note_set_body` hands back to say which
      # version it edited. Emitted by the four tools that answer with one
      # note the caller is holding, and by no listing — a hash per row of
      # `burl_tree` would be a `note_hashes` lookup per row for a value
      # nothing in a listing can use.
      #
      # Deliberately *not* on `burl_note_delete`'s captured rows, which
      # go through `#write_note` directly. Those are an undo payload
      # rather than a note anybody can write to, `#note_from` reads them
      # back field by field, and a hash naming a version of a note that
      # no longer exists is a string with nothing to do.
      #
      # **The body and the hash come from one read** (ticket #355). They
      # used to be two: `body` off the `Note` the caller already had,
      # `hash` off a fresh `note_hashes` lookup taken here. A peer
      # writing between the two — the person typing in burl, which
      # ADR-0015's whole premise is that there is one — made this answer
      # a stale body carrying a hash that named the peer's newer version,
      # and handing *that* back as `burl_note_set_body`'s `base` resolved
      # to the peer's blocks, so the merge found nothing diverged and
      # wrote their edit away with `conflicts: 0`. It defeated the exact
      # mechanism #297 added. `Notes#find_with_hash` takes both inside
      # one read snapshot and argues the case; the `note` this is handed
      # is now only the *address* to re-read, and it stands in only for a
      # note a peer deleted in the meantime, where there is no newer
      # version to report and no hash to name one.
      #
      # `write_conflicts` is #365's cheaper half: how many of this note's
      # lines are already waiting on a person's decision, which is the
      # question a client has *before* it writes rather than after.
      # Counted per **line** and not per row, which is
      # `WriteConflicts.pending_count`'s rule and the reason it gives: a
      # line carrying three incoming versions is one decision, not three,
      # and one mark in the owner's gutter. A number that disagreed with
      # the marks would be describing bookkeeping. #338
      # tells a client that queued one to stop and say so rather than
      # write again, and that advice is only followable inside the
      # session that received it — every later session reads a note with
      # nothing on it that says a decision is owed. Counted after the
      # snapshot, deliberately: a row queued in that gap is reported and
      # a row *resolved* in it is not, so the number can only ever be
      # stale in the direction that makes a client stop.
      #
      # `merge` is null unless this write actually merged — see
      # `#note_set_body`. Present and null rather than absent, on
      # `extension`'s rule above: a key that comes and goes makes "this
      # write did not merge" and "this build cannot merge" the same
      # observation.
      private def note_snapshot(note : Note) : {Note, String?, Int32}
        hash = nil.as(String?)
        if snapshot = @notes.find_with_hash(note.id)
          note, hash = snapshot
        end
        conflicts = @db.write_conflicts_for_note(note.id).map(&.block_stable_id).uniq!.size
        {note, hash, conflicts}
      end

      # The read shape: the whole note, plus the lines it is made of.
      #
      # Of the tools that answer with one live note, `burl_note_read`'s
      # answer and nothing else's since #511. It is the caller that asked
      # for the text, so it is the caller that pays for the text.
      #
      # **That population is the whole sentence and it is not "every
      # tool".** `burl_note_delete` answers with `body: true` for every
      # note of the subtree it took, and with a `blocks` array beside
      # them — deliberately, because that payload is the only undo on
      # this side and `burl_note_restore`'s schema reads it back field by
      # field. It is the largest answer this server can produce and #511
      # does not touch it: an undo payload is not a note somebody is
      # reading, and shrinking it would be deleting the undo.
      # How much of a note one read answers with (#511 option D).
      #
      # ## Paging is the DEFAULT, and that is the decision
      #
      # #511's acceptance criterion is *"a fresh session reads notes 89
      # and 61 **with default arguments** without a refusal"*, and Paul
      # read "default arguments" as **no arguments at all**. An opt-in
      # cursor cannot satisfy that: a caller passing nothing still asks
      # for the whole note, and note 89 is 96,951 characters with ids —
      # past the cap, refused by the client, no answer at all.
      #
      # So a read that does not fit comes back as a **first page plus a
      # cursor**, and one that fits comes back whole with a null cursor.
      # A small note is unaffected in every observable way.
      #
      # **The cost, stated because it was chosen rather than missed:
      # there is no longer any way to ask for a whole large note in one
      # response.** An escape hatch was proposed — the argument being
      # that a default which cannot be overridden makes the tool unable
      # to answer a question it used to answer — and was deliberately
      # declined. Somebody who wants it back will find this paragraph
      # and know it was considered rather than forgotten.
      #
      # ## `next` is always present, and null when there is no more
      #
      # This is the only thing standing between the default and a caller
      # silently reading a prefix, and it is `done`'s rule from #539 for
      # the third time: **a fact a caller must branch on is a field, not
      # an absence.** A key that appeared only on a truncated read would
      # make "you have it all" and "this build does not page" one
      # observation, and the caller that suffers is the one that never
      # learns it is holding half a note.
      #
      # The cursor `next` names, and why every page of one read is one
      # version, are `tools/note_read.cr`'s header (PAGESTITCH).
      #
      # ## The budget is bytes; the argument is lines
      #
      # A refusal is about size, but `lines: n` is not a predictable
      # size: the ids' overhead runs 1.09x on note 61's long lines to
      # 1.78x on note 89's short ones. So the caller asks in lines and
      # the server may return fewer because `MAX_PAGE_CHARS` cut the
      # page shorter — which is exactly what `limit` already means
      # everywhere in this server. A `bytes:` argument would be a caller
      # tuning a number whose effect on the answer it cannot predict.
      #
      # **A line longer than the budget is still sent, alone.** A page
      # must never come back empty with `next` naming the cursor it was
      # given: that is a caller looping for ever, which is #539's own
      # hang arriving from the other side. Progress is guaranteed by
      # taking at least one line always.
      MAX_PAGE_CHARS = 40_000

      private record Page,
        lines : Array(Blocks::Block),
        from : Int32,
        total : Int32,
        next_id : String?

      # A refused base, said as a tool failure. A base that is the note's
      # own damaged object (`Notes::BaseUnreadable`, plan 280,
      # lane-unreadname) gets the way out, append first, and force with
      # what it costs, since a forced write files its lines as proposals
      # (burl-coordinator's ruling, reworded for plan 284 slice 1).
      private def base_mismatch_failure(ex : Notes::BaseMismatch) : ToolFailure
        text = ex.message.to_s
        if ex.is_a?(Notes::BaseUnreadable)
          text += "; burl_note_append, or a write with force: true (which keeps the text that is there and files yours as proposals), " \
                  "rewrites it from its rows"
        end
        ToolFailure.new(text)
      end

      private def read_result(note : Note,
                              projection : BlockProjection = BlockProjection::Ids,
                              page : Page? = nil, section : Section? = nil,
                              snapshot : {Note, String?, Int32}? = nil,
                              current_hash : String? = nil, memo : NoteMemo? = nil,
                              first_page : Bool = true) : String
        note, hash, conflicts = snapshot || note_snapshot(note)
        current_hash ||= hash

        JSON.build do |json|
          json.object do
            write_note_fields(json, note, body: true,
              body_text: page.try { |p| Blocks.join(p.lines.map(&.text)) })
            # Plan 187: the address to hand a person for this note, on the
            # first page only, beside the stable_id it is built from.
            json.field "link", NoteLink.for(note.stable_id) if first_page
            json.field "hash", hash
            json.field "write_conflicts", conflicts
            write_unreadable_field(json, note, hash)
            write_guidance_field(json, note)
            write_merge_field(json, nil, nil)
            write_blocks(json, note.id, projection, page)
            if page
              json.field "from", page.from
              json.field "line_count", page.total
              json.field "next", page.next_id.try { |id| "#{id}@#{hash}" }
              json.field "current_hash", current_hash
            end
            write_section_field(json, section) if section
            # SLICE MEMO. Absent, not zeroed, on a note with nothing to
            # report (AC 5): the ruling is that it adds nothing.
            if memo
              json.field "memo" do
                json.object do
                  json.field "remarks", memo.remarks
                  json.field "new_remarks", memo.new_remarks
                  json.field "open_questions", memo.open_questions
                  json.field "new_answers", memo.new_answers
                end
              end
            end
          end
        end
      end

      # `unreadable`: the sentence burl-ui's footer says, present only when
      # this note's live object, in a note tag this build reads, does not
      # parse (plan 280, lane-unreadname). The read still answers with the
      # body, which comes from the rows and is intact -- frame A of REVIEW
      # note 989 -- and `hash` is then the damaged object's, which a
      # base-relative write refuses with the way out. Absent otherwise,
      # so a healthy read is unchanged.
      private def write_unreadable_field(json : JSON::Builder, note : Note, hash : String?) : Nil
        return unless hash && @db.merkle.unreadable_note_reason(hash)
        json.field "unreadable", Merkle.unreadable_note_sentence(note.id, note.title)
      end

      # #525. **Whether guidance APPLIES here — own or inherited — and
      # never its text.**
      #
      # Paul's decided text is *"guidance applies here"*, not "this note
      # owns some", and the difference is the whole of this method. The
      # tree's gutter mark is own-only because he ruled that **for the
      # tree**, where a person can open the note and look. **A model
      # cannot.** An own-only field would be absent on a note governed
      # entirely by an ancestor, a model would read that as
      # unconstrained, and it would never call the cascade tool — acting
      # freely on a note that is in fact governed, with nobody in the
      # loop to notice.
      #
      # So absence means exactly one thing: **nothing governs this
      # note.** `own` says whether the lines are here or above.
      #
      # `hash` is the cache key and is a content hash rather than a
      # timestamp on purpose: every guidance write calls `Merkle#touch!`
      # and so does every body edit, so a timestamp would tell a model
      # to refetch because somebody typed a word in the note. Nil when
      # the guidance is inherited — there is no single object to name,
      # and `burl_guidance_read` is the call that resolves the chain.
      #
      # **Never the text, whatever the state.** Fetching is
      # `burl_guidance_read`, and that refuses on an unaccepted level.
      private def write_guidance_field(json : JSON::Builder, note : Note) : Nil
        # Omitted entirely when the operator denied consumption: a field
        # describing a mechanism whose tools are not offered is an
        # invitation to go looking for them. See `Guidance::Operator`.
        return if Guidance::Operator.denied?
        guidance = Guidance.new(@db.db)
        own = guidance.object_for(note.id)
        result = guidance.cascade(note.id)
        applies = !own.nil? || !result.segments.empty? || !result.blocked.nil?
        return unless applies
        json.field "guidance" do
          json.object do
            # Rows count too (plan 280, lane-unreadname; burl-support):
            # a note whose own object cannot be read has no object here,
            # and "own: false" would read to a model as "this note sets no
            # rules" while the cascade says it is blocked on that note's
            # rules. The same goes for #525's rows-with-no-object state,
            # which read "own: false" too and now reads true: its rows are
            # its own. Any other note's object exists exactly when its rows
            # do, so its answer is unchanged.
            json.field "own", !own.nil? || !guidance.of(note.id).empty?
            json.field "hash", own.try(&.hash)
            json.field "accepted", result.complete?
            # **Present-but-disabled says so HERE as well as in the UI.**
            # Paul's reason: a received file can then tell you it wanted
            # to instruct your agent, which is the information the
            # decision about enabling is made from. Reported as its own
            # field rather than left to be inferred from
            # `accepted: false` -- those are different states and an
            # agent that conflated them would ask somebody to accept
            # guidance that acceptance cannot turn on.
            json.field "enabled", guidance.guidance_enabled?
            # And whether this server is allowed to be believed at all.
            # Constant for the process, repeated per note deliberately:
            # a client reading one response must not have to have read
            # a different one to know how to treat this text.
            json.field "trusted", Guidance::Operator.trusted?
          end
        end
      end

      # The write shape: everything above except the note's text and the
      # blocks that spell it again (#511).
      #
      # ## Why a write stopped answering with the note
      #
      # These four used to answer with the full read shape — the body,
      # and then `blocks` spelling that same body a second time with a
      # 32-character id on every line. So a write's answer was the size
      # of a read of the note, on top of the arguments the caller had
      # just sent. On a large note that is the whole cost of the tool
      # surface, and #511 measured where it falls: the server finishes
      # every one of these writes in well under a tenth of a second, and
      # nothing waits on anything. The bytes were never the database's.
      #
      # **The failure that decided it is not slowness.** A response past
      # the client's per-result ceiling is *refused*, and a refused
      # result is not a smaller answer — it is no answer. So on exactly
      # the notes where this mattered most, a write that had already
      # succeeded and been made durable came back carrying nothing the
      # caller could read: not the body, not `merge`, not
      # `write_conflicts`. A slim answer that arrives tells a caller
      # strictly more than a fat one that does not.
      #
      # ## What a caller loses, stated plainly
      #
      # On a merge that diverged, the body this used to return was the
      # merged text — the answer, where the caller's own text is not.
      # That text is now one `burl_note_read` away rather than in hand,
      # and `merge.diverged` is what says to go and get it.
      #
      # What a caller does **not** lose is the ability to tell a merged
      # write from a clean one. `merge.diverged` is that signal and
      # always was: `mcp_spec.cr`'s merge example asserts the merged
      # body and then asserts `diverged` three lines below it, so the
      # property its comment says only the body carries is checked
      # beside the body in the same example. The signal survives here;
      # only the text moved.
      #
      # Chaining is untouched, and deliberately: `hash` is still here,
      # so a caller that writes twice in a row still has the `base` for
      # its second write without reading in between. Dropping that would
      # have traded bytes for a round trip and made the slim shape cost
      # more than the fat one.
      #
      # ## Why the metadata stayed
      #
      # `body: false` is `burl_note_rename`'s existing shape rather than
      # a fifth one invented here. The fields it keeps are a fixed few
      # dozen bytes whatever the note's size, and the cost this method
      # exists to remove is the two that grow with it. Dropping them
      # would have cost every caller that reads `format`, `extension` or
      # `parent_id` off a write and saved nothing measurable.
      #
      # There is no `changed` field. The obvious one — which ids this
      # write inserted, updated and deleted — is O(lines) exactly when it
      # is least informative: a whole-body `force` write changes every
      # line, so the list becomes a very long spelling of "all of them"
      # on the one write this method exists to shrink. Counts would be
      # constant-size and honest, and they would need a before-and-after
      # read of the block ids on every write path to populate, which is a
      # query added to a write to fill a field no caller has asked for.
      # `merge` already answers the question a client branches on.
      private def write_result(note : Note, base : String? = nil,
                               merge : Blocks::BufferMerge? = nil) : String
        note, hash, conflicts = note_snapshot(note)

        JSON.build do |json|
          json.object do
            write_note_fields(json, note, body: false)
            json.field "hash", hash
            json.field "write_conflicts", conflicts
            write_merge_field(json, base, merge)
          end
        end
      end

      # `body` split into its own lines, one `{stable_id, text}` per
      # line and in body order (#443) -- what a later `burl_note_set_body`
      # sends back as `lines` to say which block each line of its own
      # rewrite is. `Blocks#of` already returns exactly this shape,
      # ordinal-ordered; nothing here re-derives it from `body` the way
      # `#write_note_fields` derives nothing either.
      #
      # On `#read_result` alone since #511, and the rule that put it
      # there is unchanged -- only the set of tools it ranges over got
      # smaller. The rule is that whichever tool hands the caller a body
      # hands it the ids that body is made of, so the next write can name
      # them; one of the single-note answers carries a body now, so one
      # of them carries these. A write that returned ids for text it did
      # not return would be addressing a document the caller cannot see.
      #
      # `burl_note_delete` also answers with bodies and with blocks, and
      # is not a counter-example to that rule -- it obeys it. Its blocks
      # are built separately, from `Notes#subtree_blocks`, and carry a
      # `note_id` per row because the payload spans a subtree rather than
      # one note. Undo, not reading.
      # How much of `blocks` a read asks for (#511 option C).
      #
      # ## The measurement that chose the default
      #
      # `blocks` repeats the body a second time, split per line, with a
      # 32-character `stable_id` and its JSON scaffolding on every one.
      # Measured on this repo's own notes, 2026-09-13:
      #
      # | note | body | the read | ratio |
      # |---|---|---|---|
      # | 94 | 27,008 B | 75,214 | 2.8x |
      # | 117 | 22,761 B | 63,160 | 2.8x |
      # | 89 | 44,036 B | 139,511 | 3.2x |
      #
      # All three were **refused by the client** -- the cap sits between
      # 57.6K delivered and 63.2K refused -- so it was `blocks` that got
      # them refused and not the prose. Three readers that day fell back
      # to `sqlite3 ... select body from notes` instead, which is data
      # about the tool rather than about the notes.
      #
      # ## Why ids remain the default rather than being dropped
      #
      # The ids are what make `burl_note_set_body`'s `lines` usable: a
      # caller says which line each of its lines *is* instead of
      # replacing the whole body. Dropping them by default would push
      # every writer back onto whole-body writes, which is the habit
      # #511's own measurements call the expensive one.
      #
      # And they lose nothing without the text, because the two are the
      # same split: `body` already carries the text and
      # `Blocks.split(body)` is exactly the stored division, so ids in
      # order zip with the body's lines. That is why `"ids"` is an array
      # of bare strings rather than objects with one field -- the object
      # wrapper is ~18 characters a line for a fact the position already
      # states.
      #
      # `false` is here because ids alone are not always enough: note 89
      # is ~83K with them and only fits without. A projection that could
      # only *thin* the field would leave the largest note unreadable,
      # which is the case this option exists for.
      enum BlockProjection
        Full
        Ids
        None
      end

      # Refused rather than guessed, ADR-0039's rule at argument level: a
      # caller that sent `"text"` or `true` meant something, and picking
      # the nearest value would answer a question it did not ask.
      private def block_projection(args : JSON::Any) : BlockProjection
        raw = args.as_h?.try(&.[]?("blocks"))
        return BlockProjection::Ids unless raw
        return BlockProjection::None if raw.as_bool? == false
        # The string "false" is the one exception, and it is not a guess:
        # it can only mean false. It was all eight of the refusals
        # fleet-post counted (plan 2270); nobody sent true.
        return BlockProjection::None if raw.as_s? == "false" # rule:blocksfalse
        case raw.as_s?
        when "full" then BlockProjection::Full
        when "ids"  then BlockProjection::Ids
        else
          raise ToolFailure.new(
            "blocks must be \"full\", \"ids\" or false -- \"full\" repeats every line " \
            "with its text, \"ids\" (the default) lists the line ids in order to zip " \
            "against body, and false omits them. Got #{raw.to_json}.")
        end
      end

      private def write_blocks(json : JSON::Builder, note_id : Int64,
                               projection : BlockProjection,
                               page : Page? = nil) : Nil
        if projection.none?
          # Null rather than absent: a key that comes and goes teaches a
          # reader that its absence means something, and here it would
          # be indistinguishable from a build that has no `blocks` at
          # all.
          json.field "blocks", nil
          return
        end

        json.field "blocks" do
          json.array do
            (page.try(&.lines) || @notes.blocks.of(note_id)).each do |block|
              if projection.ids?
                json.string(block.stable_id)
              else
                json.object do
                  json.field "stable_id", block.stable_id
                  json.field "text", block.text
                end
              end
            end
          end
        end
      end

      # The `merge` object, written by every tool that merges rather than
      # overwrites: `#note_set_body` since #297, and every task-mutating
      # tool since #356. One writer rather than two copies, because the
      # fields are a contract a client branches on and a second copy is
      # how the two surfaces come to disagree about what
      # `awaiting_resolution` means.
      private def write_merge_field(json : JSON::Builder, base : String?,
                                    merge : Blocks::BufferMerge?) : Nil
        unless merge
          json.field "merge", nil
          return
        end
        json.field "merge" do
          json.object do
            json.field "base", base
            # The one field a caller has to branch on. True means the
            # note now spells lines this write's body does not — a
            # concurrent line kept, a concurrent edit adopted, or a
            # collision kept as a pair — so the body above is the answer
            # and the caller's own text is not.
            json.field "diverged", merge.diverged
            json.field "conflicts", merge.conflicts
            # #338's answer to "does the writer learn that a human owes a
            # decision?", and it is a separate field from `conflicts`
            # rather than a bigger number because it changes what a
            # well-behaved client does next: not "retry", not "this is
            # fine", but stop and say so.
            #
            # What it means concretely, and the part worth writing into a
            # response rather than only into a schema: this write's
            # version of those lines is **not** in the body. The body
            # holds what the person at the screen has, and this side's
            # text is parked in the file's `write_conflicts` queue with a
            # mark in their editor's gutter until they answer it.
            # Overwriting the note now is how that decision gets taken
            # away from them.
            json.field "awaiting_resolution", merge.conflicts > 0
          end
        end
      end

      private def write_note_fields(json : JSON::Builder, note : Note, body : Bool,
                                    body_text : String? = nil) : Nil
        json.field "id", note.id
        json.field "parent_id", note.parent_id
        # The portable half of the note's identity, beside the local
        # rowid `id` (ADR-0016 part 1). It is carried here for one
        # concrete reason: `burl_note_delete`'s payload is the only undo
        # on this side, and a restore that invented a *new* stable id
        # would hand back a note that every `[[Text::id]]` link and
        # every content hash considered a different note.
        json.field "stable_id", note.stable_id
        json.field "title", note.title
        json.field "format", note.format
        # Emitted for every note, not only a `'code'` one, and emitted
        # even when it is null. A field that vanished when unset would
        # make "this note has no extension" and "this build does not
        # report extensions" the same observation, and `#note_from`
        # below has to read it back off exactly this shape for
        # `burl_note_restore` to be lossless.
        json.field "extension", note.extension
        json.field "sort_key", note.sort_key
        json.field "created_at", note.created_at
        json.field "updated_at", note.updated_at
        # **Whether this note is archived (#538, #558), on every note
        # row rather than on the single-note answers alone.**
        #
        # An archived note is returned by every read path here -- Paul
        # ruled that traversal keeps working -- and until #558 none of
        # them said which. The consequence is the one the write guard
        # exists to prevent: an assistant read a note, decided to edit
        # it, and learned it was read-only *from the refusal*. The guard
        # is there so a well-behaved client can stop, and a client
        # cannot stop on information it was never given.
        #
        # Here rather than on `burl_note_read` alone, and `extension`'s
        # argument four lines up is the precedent rather than a fresh
        # one: a field that appears on some note rows and not others
        # makes "this note is live" and "this tool does not report
        # archiving" the same observation. The bytes are one boolean
        # per row against a row that already carries eight fields.
        json.field "archived", note.archived?
        if body
          json.field "body", body_text || note.body
          json.field "icon", note.icon
          json.field "rich_spans", note.rich_spans
        end
      end

      # The inverse of `#write_note` with `body: true`, for
      # `burl_note_restore`. Every field `Notes#restore` reads has to
      # survive the round trip — `rich_spans` included, or a richtext note
      # would come back with its text and none of its styling. And
      # `extension`, or a restored `'code'` note would come back still
      # calling itself code and having lost the one thing that says
      # which language it is in.
      private def note_from(row : JSON::Any) : Note
        Note.new(
          id: arg_i64(row, "id"),
          parent_id: arg_i64?(row, "parent_id"),
          # Both fall back rather than raising, because this is an undo
          # and a payload missing a field should still give the text back.
          # The fallbacks are the honest ones available: a fresh key from
          # this device's own generator, and a fresh identity. A note
          # restored with a new `stable_id` has genuinely lost its
          # relationships — which is why `#write_note` emits the real one
          # and this line is a floor, not a design.
          sort_key: arg_s?(row, "sort_key") || @notes.sort_key_between(nil, nil, under: arg_i64?(row, "parent_id")),
          stable_id: arg_id?(row, "stable_id") || Notes.new_stable_id,
          title: arg_s(row, "title"),
          body: arg_s?(row, "body") || "",
          icon: arg_s?(row, "icon"),
          created_at: arg_s?(row, "created_at") || "",
          updated_at: arg_s?(row, "updated_at") || "",
          format: arg_s?(row, "format") || "markdown",
          extension: arg_s?(row, "extension"),
          rich_spans: arg_s?(row, "rich_spans"),
        )
      end

      # An id a payload brings back, or nil when it has none: 32 lowercase
      # hex characters, as every id from outside is (`OutsideIds`).
      private def arg_id?(args : JSON::Any, key : String) : String?
        id = arg_s?(args, key) || return nil
        return id if OutsideIds.valid?(id) # rule:restoreids
        raise ToolFailure.new("#{key} must be 32 lowercase hex characters, as burl gave it. Nothing was restored.")
      end

      # The refusal of a line write given neither base nor force (plan 2270,
      # MCP-SHAPES-1). Its first sentence is the call to make, because
      # fleet-post counted 107 such refusals in 30 sessions, 47 of them
      # repeated within one session: the reason came first and the fix was
      # read past. `ids` says what the caller read: "this line's stable_id".
      private def base_or_force(tool : String, ids : String) : String
        "Pass base: the hash burl_note_read returned on its last read of this note (read it again to get one), " \
        "or force: true for a blind write. #{tool} needs either base or force: base merges this write with any " \
        "made since the read you took #{ids} from, and force writes without one, so a line that already has " \
        "text keeps it and yours is filed for the owner to pick."
      end

      private def arg_s(args : JSON::Any, key : String) : String
        arg_s?(args, key) || raise ToolFailure.new("Missing required argument: #{key}")
      end

      private def arg_s?(args : JSON::Any, key : String) : String?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        value.as_s? || raise ToolFailure.new("#{key} must be a string")
      end

      private def arg_i64(args : JSON::Any, key : String) : Int64
        arg_i64?(args, key) || raise ToolFailure.new("Missing required argument: #{key}")
      end

      private def arg_i64?(args : JSON::Any, key : String) : Int64?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        value.as_i64? || raise ToolFailure.new("#{key} must be an integer")
      end

      private def arg_i32?(args : JSON::Any, key : String) : Int32?
        given = arg_i64?(args, key) || return nil
        JsonWhole.of(args[key], Int32::MIN..Int32::MAX) ||
          raise ToolFailure.new("#{key} must be between #{Int32::MIN} and #{Int32::MAX}, not #{given}.")
      end

      # `false` is a value here, not an absence, and that is the whole
      # reason this is written with an explicit nil check instead of the
      # `|| raise` every reader above uses. `burl_task_list`'s
      # `done: false` means "the open ones"; an `as_bool? || raise` would
      # reject it as a missing argument, and an `as_bool? || default`
      # would silently answer the opposite question.
      private def arg_b?(args : JSON::Any, key : String) : Bool?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        parsed = value.as_bool?
        raise ToolFailure.new("#{key} must be true or false") if parsed.nil?
        parsed
      end

      # `burl_note_set_body`'s `lines` argument (#443): an array of
      # `{stable_id, text}` objects, `stable_id` optional, in the shape
      # `Blocks#reconcile`/`#merge_buffer` take directly --
      # `Array({String?, String})`, one tuple per line. `#note_restore`'s
      # `blocks` array is the precedent for reading an id-carrying array
      # this way rather than inventing a second convention.
      private def arg_lines?(args : JSON::Any, key : String) : Array({String?, String})?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        array = value.as_a? || raise ToolFailure.new("#{key} must be an array")
        array.map do |row|
          object = row.as_h? || raise ToolFailure.new("Each entry in #{key} must be an object")
          entry = JSON::Any.new(object)
          {arg_s?(entry, "stable_id"), arg_s(entry, "text")}
        end
      end

      # An array-of-strings argument, or nil when it is absent (#540).
      #
      # Absent and empty are **not** folded together here, which is the
      # whole reason this returns a nilable array rather than an empty
      # one: `burl_search_query`'s `kind` reads an empty array as a
      # caller asking for no kinds at all and refuses it, while an
      # absent `kind` means the default four. A helper that returned
      # `[] of String` for both would make those two calls
      # indistinguishable at the point that has to tell them apart.
      private def arg_strings?(args : JSON::Any, key : String) : Array(String)?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        array = value.as_a? || raise ToolFailure.new("#{key} must be an array of strings")
        array.map do |entry|
          entry.as_s? || raise ToolFailure.new("Each entry in #{key} must be a string")
        end
      end

      # An array-of-objects argument, as `JSON::Any` so that the `arg_`
      # readers above can be turned on each entry in turn -- which is
      # what keeps one object's bad field reported with that field's
      # own message rather than as "group is malformed".
      private def arg_objects?(args : JSON::Any, key : String) : Array(JSON::Any)?
        value = args[key]?
        return nil if value.nil? || value.raw.nil?
        array = value.as_a? || raise ToolFailure.new("#{key} must be an array of objects")
        array.map do |entry|
          entry.as_h? || raise ToolFailure.new("Each entry in #{key} must be an object")
          entry
        end
      end

      # A `YYYY-MM-DD` argument as a `Time`. JSON has no date type, and
      # `Todotxt.parse_date` is the codebase's single opinion on whether
      # a date token is a date — including the calendar check that makes
      # `2026-13-45` a well-formed token and not a day. Rejected here
      # rather than passed through as nil, because a filter argument that
      # silently stopped filtering would answer a different question than
      # the one asked.
      private def arg_date?(args : JSON::Any, key : String) : Time?
        value = arg_s?(args, key)
        return nil unless value
        Todotxt.parse_date(value) ||
          raise ToolFailure.new("#{key} must be a YYYY-MM-DD date, got #{value.inspect}")
      end

      private def arg_given?(args : JSON::Any, key : String) : Bool
        hash = args.as_h?
        return false unless hash
        hash.has_key?(key)
      end

      # How many changed notes or blocks one report lists, and how many
      # conflicts one listing carries.
      #
      # A cap rather than the whole array, because the transport is one
      # JSON object per line and a drain of a long-neglected copy is not
      # bounded by anything. The failure that would cause is not a
      # framing bug — the line stays a line — it is a megabyte of block
      # previews arriving in a context window because a model asked what
      # a merge would do.
      #
      # Truncation is never silent: `note_count`/`block_count` (and
      # `count`) are the *full* sizes, and `truncated` says so outright,
      # so a capped listing still answers "how big is this" honestly.
      # That is the property that makes a cap safe here — a model that
      # sees `truncated: true` knows to ask a person rather than to
      # believe it has seen everything.
      #
      # `MAX_CHANGE_LIMIT` is the ceiling for every capped listing in
      # this table, `burl_task_list` included (#298), so that one
      # explicit `limit` means the same thing everywhere and one
      # refusal message covers all of them. The *default* is per-tool,
      # because a default is a guess about a row nobody measured and the
      # rows are not the same size — see `DEFAULT_TASK_LIMIT`.
      DEFAULT_CHANGE_LIMIT =  200
      MAX_CHANGE_LIMIT     = 2000

      # The shared cap. Validated rather than clamped: a caller that
      # asked for 100000 rows has a wrong model of what it is about to
      # receive, and quietly handing back 2000 of them would leave that
      # belief intact.
      #
      # `fallback` is the only thing a caller of this may vary, and it
      # is what `limit` means when the argument is absent. The range and
      # the refusal are deliberately *not* varied: four tools spelling
      # one idea four ways is the drift this file writes comments
      # against, and a caller that has read one `limit` has read them
      # all.
      private def change_limit(args : JSON::Any, fallback : Int32 = DEFAULT_CHANGE_LIMIT) : Int32
        limit = arg_i32?(args, "limit") || fallback
        if limit < 1 || limit > MAX_CHANGE_LIMIT
          raise ToolFailure.new("limit must be between 1 and #{MAX_CHANGE_LIMIT}, got #{limit}")
        end
        limit
      end

      # A `Search::Query` out of tool arguments, in the saved view's
      # own grammar.
      #
      # **Every value here is a clause token**, read by the same
      # `SmartView` functions `.parse` uses on a `format = 'view'`
      # body: `+project`, `@context`, `key:value`, `(A)`, a leading
      # `-` to exclude, and `+<stable_id>` / `-<stable_id>` for a scope
      # entry. One grammar and one parser, so a query a model runs here
      # and a view somebody keeps are the same query -- and a token
      # this stops accepting stops being accepted in a `.burl` at the
      # same moment, rather than drifting into a second dialect.
      #
      # The key says which member a token must be, exactly as it does
      # in a body: `prio:+work` is refused rather than quietly becoming
      # a tag. ADR-0039's "refuse, do not guess", at token level.
      #
      # Nothing is clamped. `Query` clamps `context_lines` because a
      # slider cannot leave its range and a file written by a later
      # build might; an argument out of range is a caller asking for
      # something this cannot do, and the answer to that is a refusal
      # it can read rather than a silently different search.
      # One reader per clause, and the assembly here. Split that way
      # because `checks.burl-shape` asked for it -- and the split it
      # forced is the grammar's own, one method per `SmartView` key, so
      # the thing to check against a clause's rule is a method named
      # after that clause rather than a paragraph of a long one.
      private def build_query(args : JSON::Any) : Search::Query
        Search::Query.new(
          text: arg_s?(args, SmartView::FIND) || "",
          kinds: query_kinds(args),
          match: query_match(args),
          scope: query_scope(args),
          tags: query_terms(args),
          groups: query_groups(args),
          case_sensitive: query_case(args),
          context_lines: query_context_lines(args),
          include_archived: query_include_archived(args)).asking_questions
      end

      # #538's opt-in, and it is one boolean because the grammar has
      # one: `archived:include` or nothing. `SmartView::ARCHIVED` is
      # the key so this surface and a saved view's body cannot drift
      # apart on the spelling.
      #
      # Absent means excluded -- the default a person gets by saying
      # nothing, and the one Paul chose: *"able to include"*.
      private def query_include_archived(args : JSON::Any) : Bool
        arg_b?(args, SmartView::ARCHIVED) || false
      end

      # "text" is this surface's name for the default because a view
      # body spells it by *absence* -- see `MATCH_ENUM`.
      private def query_match(args : JSON::Any) : Search::Match
        case word = arg_s?(args, SmartView::MATCH)
        when nil, "text"            then Search::Match::Text
        when SmartView::MATCH_REGEX then Search::Match::Regexp
        else
          raise ToolFailure.new(
            %(match must be "text" or "#{SmartView::MATCH_REGEX}", got #{word.inspect}))
        end
      end

      # `nil` rather than a default, deliberately: `Query` welds the
      # default to `match` -- insensitive for text, sensitive for a
      # regex -- and that weld is a constraint from disk rather than a
      # preference, so choosing a value here would quietly break it.
      private def query_case(args : JSON::Any) : Bool?
        case word = arg_s?(args, SmartView::CASE)
        when nil                         then nil
        when SmartView::CASE_SENSITIVE   then true
        when SmartView::CASE_INSENSITIVE then false
        else
          raise ToolFailure.new(
            %(case must be "#{SmartView::CASE_SENSITIVE}" or ) +
            %("#{SmartView::CASE_INSENSITIVE}", got #{word.inspect}))
        end
      end

      private def query_kinds(args : JSON::Any) : Array(Search::Kind)
        words = arg_strings?(args, SmartView::KIND)
        return Search::Query::DEFAULT_KINDS unless words
        # An empty array is refused rather than read as "all four".
        # `Query` takes no kinds to mean no text hits anywhere, which is
        # a state the drawer's toggles can reach and an argument cannot
        # have been meant to ask for.
        raise ToolFailure.new("kind must name at least one kind") if words.empty?
        words.map do |token|
          SmartView.kind_of(token) ||
            raise ToolFailure.new(
              "kind must be one of #{Search::Query::ALL_KINDS.map { |k| SmartView.kind_word(k) }.join(", ")}, " \
              "got #{token.inspect}")
        end
      end

      private def query_scope(args : JSON::Any) : Array(Search::Place)
        (arg_strings?(args, SmartView::IN) || [] of String).map do |token|
          SmartView.place_of(token) ||
            raise ToolFailure.new(
              "in entries are +<stable_id> to search a subtree or -<stable_id> " \
              "to exclude one, got #{token.inspect}")
        end
      end

      # The loose `tag:`, `pair:` and `prio:` clauses. The key says
      # which member the token must be, so `prio:+work` refuses rather
      # than quietly becoming a tag -- `.parse`'s own rule, and the
      # reason this reads all three keys in one place rather than
      # three.
      private def query_terms(args : JSON::Any) : Array(Search::Term)
        terms = [] of Search::Term
        {SmartView::TAG, SmartView::PAIR, SmartView::PRIO}.each do |key|
          next unless tokens = arg_strings?(args, key)
          tokens.each do |token|
            term = SmartView.term_of(token)
            unless term && SmartView.term_key(term) == key
              raise ToolFailure.new("#{key} entries look like #{term_example(key)}, " \
                                    "optionally with a leading - to exclude; got #{token.inspect}")
            end
            terms << term
          end
        end
        terms
      end

      private def query_groups(args : JSON::Any) : Array(Search::Group)
        (arg_objects?(args, SmartView::GROUP) || [] of JSON::Any).map do |entry|
          word = arg_s(entry, "join")
          join = SmartView.join_of(word) ||
                 raise ToolFailure.new(%(group join must be "any" or "all", got #{word.inspect}))
          members = (arg_strings?(entry, "terms") || [] of String).map do |token|
            SmartView.term_of(token) ||
              raise ToolFailure.new("group terms look like +project, @context, key:value, (A), " \
                                    "or a question state ?open, ?done or ?stale, " \
                                    "optionally with a leading - to exclude; got #{token.inspect}")
          end
          Search::Group.new(join: join, terms: members)
        end
      end

      private def query_context_lines(args : JSON::Any) : Int32
        lines = arg_i32?(args, SmartView::LINES) || Search::DEFAULT_CONTEXT_LINES
        unless (Search::MIN_CONTEXT_LINES..Search::MAX_CONTEXT_LINES).includes?(lines)
          raise ToolFailure.new(
            "lines must be between #{Search::MIN_CONTEXT_LINES} and " \
            "#{Search::MAX_CONTEXT_LINES}, got #{lines}")
        end
        lines
      end

      # What a refusal shows the caller a token of this key looks like.
      # One sentence per key rather than one for all three, because the
      # sigil *is* the key here and a message naming all four sigils
      # would not say which one was wrong.
      private def term_example(key : String) : String
        case key
        when SmartView::TAG  then "+project or @context"
        when SmartView::PAIR then "key:value"
        else                      "(A)"
        end
      end

      # How many tasks one listing carries (#298).
      #
      # ## The shape is the reintegration tools'; the number cannot be
      #
      # `limit` here is `burl_merge_report`'s, `burl_conflict_list`'s and
      # `burl_links_graph`'s: same name, same 1-`MAX_CHANGE_LIMIT` range,
      # same refusal rather than a clamp, `count` staying the *full*
      # matched total and `truncated` saying whether the listing was cut.
      # A fourth spelling of one idea would cost a caller a second
      # contract to learn for nothing.
      #
      # Their **default** of 200 is the one part that does not transfer,
      # and copying it would have shipped the parameter without fixing
      # the bug. A `burl_merge_report` row is a stable id, a title and a
      # kind; a task row is `note_id`, `line`, `note_title`, `source`,
      # `raw`, `text`, `pairs` and five fields that are emitted whether
      # or not the line carries them. Measured on the note that produced
      # #298 — note 39 of this repo's own `burl.burl`, 159 tasks — that
      # is **72,018 bytes on one line, mean 452 per row, max 522**, and
      # the client refused it outright rather than putting it in front of
      # a model. 200 of those rows is ~90KB: *larger* than the payload
      # that already failed.
      #
      # 50 was that number, and it was right for the question #298
      # asked: ~23KB at note 39's measured mean, a third of what had been
      # refused, more tasks than a person acts on in one sitting.
      #
      # ## It is 25 since #539, and the evidence #298 could not have had
      #
      # #298 measured a listing. What governs is a **client's** cap on
      # the response, and the tool that made that measurable did not
      # exist yet. Measured on 2026-09-13, driving `Protocol#handle_line`
      # against a copy of this repo's own `burl.burl`, note 61 (*Open*,
      # 349 tasks, 242 open, mean line 433 characters):
      #
      # | call | at 50 | at 25 |
      # |---|---|---|
      # | default | **81,024** | **59,218** |
      # | the same with `include_done` | 139,290 | 96,282 |
      # | second page | 34,738 | 22,142 |
      # | every task, `limit: 2000` | 464,574 | 467,834 |
      #
      # And a refusal, verbatim, from a client reading this server the
      # same day: `burl_note_read` on note 94 came back as *"result
      # (75,214 characters across 1 line) exceeds maximum allowed
      # tokens"*. **75,214 was refused; the default at 50 is 81,024.**
      # So the post-#539 default at 50 is 16% smaller than the payload
      # that prompted the epic and is still over the line on that
      # client. At 25 it is 59,218, which is under it.
      #
      # (The two columns are minutes apart against a *live* file and the
      # open count moved from 242 to 243 between them, which is the
      # concurrency `fingerprint` exists for, arriving in the
      # measurement of it.)
      #
      # ## There are TWO thresholds, and 25 crosses the one that matters
      #
      # Bracketed on **2026-09-13** through a live MCP client, against
      # this same note, at three `limit` values with `done: false`:
      #
      # | limit | reported size | what the caller got | reported by |
      # |---|---|---|---|
      # | 50 | 77,688 characters | **nothing** — "exceeds maximum allowed tokens" | the refusal itself |
      # | 25 | `57.6KB`, i.e. bytes rounded to one decimal | persisted: a preview plus a file path | the persisted-output notice |
      # | 15 | **not measured** | delivered inline, complete | — |
      #
      # ## Read the provenance before the numbers
      #
      # **These were taken against the PRE-#539 tool**, whose answer is a
      # flat `{count, truncated, tasks}` with a tri-state `done` filter —
      # not the two-list envelope this file now returns. An MCP client
      # holds a `burl-mcp` binary at a store path its config named, so
      # merging #539 did not change the server that produced these; the
      # response *shape* was the only tell, and it is how the mixture was
      # caught.
      #
      # Re-measuring on the shipped tool will not reproduce either
      # figure, and the table above says why: the note is **live**, and
      # its open count moved 242 -> 243 between two runs minutes apart.
      # What was got, on 2026-09-13, at 243 open tasks, was **~59K** for
      # the default. That it is larger than the ~57.6K row is
      # **plausible and unverified** -- `open`-only rows plus the new
      # envelope would account for it, and the two figures are in
      # different units from different reporters, so nothing here can
      # carry that explanation to within ±100. It is offered so the next
      # reader does not read the difference as a regression, not as an
      # account of it.
      #
      # **The column is not one instrument.** Row 1 is a character count
      # the refusal reported. Row 2 is a *byte* figure from a different
      # reporter, rounded to one decimal and converted to characters by
      # hand. Row 3 has no number at all — it was never captured, and it
      # is left blank rather than estimated. Presenting those three as
      # one column is the normalising-filter trap this file argues
      # against elsewhere: every convenience applied on the way to a
      # measurement is a transformation of it, and the ones that feel
      # like formatting are the ones nobody subtracts back out.
      #
      # **The conclusion survives all of that, and here is exactly why.**
      # The two thresholds are properties of the *client*, not of this
      # tool, and what the table establishes is an **ordering**: at 50 the
      # answer was destroyed, at 25 it arrived degraded, at 15 it arrived
      # whole. Nothing in the argument below depends on the middle number
      # being precise, or on the three being in the same unit — only on
      # 50 being above a line that 25 is below. Do not compute anything
      # from these figures.
      #
      # Above the upper threshold the response is destroyed. Between the
      # two it is *degraded but delivered*. Below, it arrives inline.
      #
      # **25 is chosen to cross the refusal, not to reach inline
      # delivery**, and those are different claims: at 50 the answer does
      # not exist for the caller, at 25 it does. 15 would buy inline
      # delivery for one pathological note — 61's entries are enormous
      # and are not what a task list usually looks like — and charge
      # every ordinary caller a second round trip for it.
      #
      # **This is margin, not a fit.** The refusal is expressed in
      # *tokens* and reported in characters, so every figure here is in
      # the wrong unit — a dense row of 32-hex ids tokenises far worse
      # than prose. Do not compute a limit from these numbers; they
      # bracket a boundary at one shape and say nothing sharper. And a
      # row count is the wrong instrument for a byte cap at all: note
      # 61's *first* page is its fattest, because its newest entries are
      # its longest, which is the worst direction for the error since the
      # first page is the one every caller gets.
      #
      # (The 59,218 in the table above was once a coordinator's
      # arithmetic — "roughly 40K" — transcribed into this comment as
      # though it had been measured. Re-running it, rather than
      # re-reading it, is what separated the two.)
      #
      # **A default is the mitigation and `offset` is the fix.** The
      # server cannot see the cap at all — that is #539's own framing:
      # the refusal happens in the client, after this process has
      # answered, so nothing here records that the answer never arrived.
      # A smaller default makes the first call likelier to land; paging
      # is what makes a 464,574-character note reachable.
      #
      # Withholding the rest is not silent — that is the whole point of
      # keeping each list's `count` beside its `truncated`. A caller that
      # wants more says so with `limit`, walks with `offset`, or narrows
      # with `project` and `context`.
      DEFAULT_TASK_LIMIT = 25

      # Where a page starts (#539).
      #
      # `limit` on its own can only ever answer "the first N", which
      # leaves everything past the first page of a long list reachable
      # only by asking for a listing no client will accept. Measured on
      # this repo's own `burl.burl` on 2026-09-13: note 61, *Open*, 334
      # tasks of mean 433 characters, of which the default listing could
      # reach the first fifty and nothing else. `offset` is the other
      # half of that pair.
      #
      # It indexes the **matched tasks of one list**, not the lines of
      # the note and not the two lists together: `open` and `done`
      # paginate independently of one another and identically to one
      # another, so `offset: 50` is the second page of each. An index
      # into the note would be a second meaning for a number this tool
      # already publishes as `line`, and `line` is an address that has
      # to keep meaning exactly one thing — the header above is mostly
      # about why.
      #
      # Refused below zero rather than clamped, on `#change_limit`'s
      # argument: a caller that asked for -5 has a wrong model of what
      # it is about to receive, and quietly handing it page one would
      # leave that belief intact. There is deliberately **no upper
      # bound** — an offset past the end is a caller that has finished
      # paging, and it is answered with an empty page beside an honest
      # `count` rather than with a failure.
      private def task_offset(args : JSON::Any) : Int32
        offset = arg_i32?(args, "offset") || 0
        raise ToolFailure.new("offset must be 0 or greater, got #{offset}") if offset < 0
        offset
      end

      # The argument #539 replaced, refused by name.
      #
      # Dropping it from the schema is not enough: an argument no tool
      # reads is an argument silently ignored, so `done: true` would
      # come back as the *open* list with nothing anywhere saying the
      # question had changed under it. The whole of #539 is a caller
      # being able to tell what it did not get, and a filter that stops
      # filtering fails that on the first call.
      private def refuse_done_filter(args : JSON::Any) : Nil
        return unless args.as_h?.try(&.has_key?("done"))
        raise ToolFailure.new(
          "done is no longer a filter. This tool always answers with two lists, " \
          "open and done, each carrying its own count: read done.count for how many " \
          "completed tasks matched, and pass include_done true to have that list " \
          "carry rows as well as a count.")
      end

      # The two lists, paged (#539).
      #
      # Kept as a method rather than inlined because it is a **contract**
      # and not merely a shape: #540's ad hoc query answers in this same
      # envelope, and two places building it by hand is how one contract
      # becomes two for a caller to learn.
      #
      # The split is done here, over tasks `Tasks` was asked for with no
      # `done` filter at all, rather than by making two filtered calls:
      # one parse of the body, and `open.count + done.count` is then an
      # arithmetic identity over that parse rather than two numbers that
      # could disagree.
      private def write_task_lists(json : JSON::Builder, tasks : Array(Tasks::Task),
                                   offset : Int32, limit : Int32, include_done : Bool) : Nil
        open_tasks, done_tasks = tasks.partition { |task| !task.done }
        json.field "open" { write_task_page(json, open_tasks, offset, limit) }
        json.field "done" do
          write_task_page(json, done_tasks, offset, limit, requested: include_done)
        end
      end

      # One list's page, and the three numbers that make it readable.
      #
      # ## `truncated` is mechanical, including about the withheld list
      #
      # `offset + tasks.size < count`, and nothing else. At `offset: 0`
      # that is exactly what the word meant before #539, which is what
      # keeps it honest for a caller that never pages. On the `done`
      # list of a default call it is therefore **true** — completed
      # tasks matched and none were sent — and `requested` beside it is
      # what says *why*: not asked for, rather than cut by `limit`.
      # Special-casing it to `false` there would make one field mean two
      # different things depending on another field, which is worse than
      # a word that reads a little oddly in one case.
      #
      # `requested` is emitted on `done` alone. `open` is served on
      # every call, so the same field there would be a constant, and a
      # constant in a payload is one more thing a reader has to keep
      # checking is still constant.
      private def write_task_page(json : JSON::Builder, tasks : Array(Tasks::Task),
                                  offset : Int32, limit : Int32,
                                  requested : Bool? = nil) : Nil
        page =
          if requested == false
            [] of Tasks::Task
          else
            tasks[offset, limit]? || [] of Tasks::Task
          end

        json.object do
          # The full matched total, above a page that may be shorter
          # than it — the pair the other capped tools report, and the
          # only thing that makes the cut honest.
          json.field "count", tasks.size
          json.field "offset", offset
          json.field "truncated", offset + page.size < tasks.size
          json.field "requested", requested unless requested.nil?
          json.field "tasks" do
            json.array { page.each { |task| write_task(json, task) } }
          end
        end
      end

      # What makes `offset` paging honest rather than merely convenient
      # (#539).
      #
      # ## The defect offset has, stated rather than left unmeasured
      #
      # `offset` counts *positions*, so it is a partition of the matched
      # tasks only while those tasks hold still. A second writer that
      # inserts a line above the cursor between two pages pushes every
      # later task down one position, and the next page silently repeats
      # one; a deletion silently skips one. Neither shows up anywhere in
      # the answer, and both are the realistic case rather than a
      # contrived one — burl is explicitly meant to be open on this file
      # while an assistant reads it, and the note this epic was filed
      # about is edited by the person doing the reading.
      #
      # A cursor by block `stable_id` would not have that failure, and
      # it is **not available at this layer**: `Tasks::Task` carries no
      # stable id, and the single-note path — the path paging is for —
      # is `Tasks.of_body`, a pure function over a body string with no
      # database handle. Reaching the `blocks` table from there is a
      # change to `Tasks`, not to this surface. It also trades the
      # failure rather than removing it: a stable id is identity and not
      # order, so a cursor whose line was deleted between pages cannot
      # resolve at all.
      #
      # ## So the failure is made *detectable* instead
      #
      # `fingerprint` is a digest of **the population this call
      # paginated** — every matched task's note, line and raw text, in
      # the order they were listed, hashed out of the same read the page
      # came from. Unchanged across two pages, the pages partition.
      # Changed, the population moved underneath the paging and the
      # caller restarts.
      #
      # ## It is deliberately not the note's stored hash
      #
      # The obvious cheaper answer is `Merkle#hash_of` — the string
      # `burl_note_read` already publishes as `hash` and
      # `burl_note_set_body` takes as `base` — and it was written that
      # way first, on the reasoning that a caller should not have to
      # learn a fifth identifier.
      #
      # **The two answer different questions**, and the difference is
      # not academic in either direction:
      #
      # - A note hash moves when the *note* changes. `Notes#rename`,
      #   `#set_format`, `#set_icon` and `#set_rich_spans` all move it
      #   and move no task, because `Merkle.serialize_note` carries the
      #   title, the format and the icon. A caller paging *Open* would
      #   be sent back to page one because somebody renamed the note.
      # - Under a filter it is noisier still: a listing narrowed by
      #   `project` or `due_before` would restart on a change to a line
      #   the filter excluded and the caller never saw.
      # - And it is silent exactly where a guard matters most. A listing
      #   over **every** note has no one note to hash, so the field
      #   would be `null` there — and `null == null` reads as
      #   *unchanged* to a caller doing exactly the comparison this
      #   field asks for. Vacuous on the largest listing there is.
      #
      # A digest of the population is none of those things, because it
      # is taken over what was actually paged.
      #
      # **It guards the PARTITION, not the CONTENT of rows already
      # fetched.** `note_title` rides on every row (`Tasks::Task`), so a
      # rename changes what a later page says while this value correctly
      # reports that the pages still line up. That is the field doing
      # its job and it is worth stating, because it reads like a bug to
      # somebody who finds it rather than reads it. The population's
      # *order* cannot drift under a rename either: `Tasks#all` is
      # `ORDER BY id` (tasks.cr), and an id is immutable.
      private def task_fingerprint(tasks : Array(Tasks::Task)) : String
        Merkle.digest(String.build do |io|
          tasks.each do |task|
            # `\0` rather than a space: a separator a todo.txt line
            # cannot contain, so no two populations can collide by one
            # task's text ending where the next one's note id begins.
            io << task.note_id << '\0' << task.line << '\0' << task.raw << '\0'
          end
        end)
      end

      # --- markdown sections by heading (plan 409 slice 3) ------------------
      #
      # `burl_note_read`'s `section` (`tools/reads.cr`) and
      # `burl_note_insert_lines`' `under` (`tools/writes.cr`) both name a
      # section by its heading, so the one resolver lives here, where the
      # sections share what they share.

      # A markdown section: the heading's line, and the last line before
      # the next heading of the same or a higher level (or the note's
      # last line). Inclusive, 0-based.
      private record Section, heading : MarkdownHeadings::Heading, first : Int32, last : Int32

      # The section `name` names in `blocks`, or a refusal saying why
      # there is not exactly one.
      #
      # `name` is the heading's text as the parser reads it (`Slices`), the
      # same with its `#`s (`## Slices`, which also fixes the level), or
      # the heading line's stable_id -- the way out of an ambiguity, so the
      # refusal lists each candidate's id. By the PARSER's headings
      # (`MarkdownHeadings`), so a `#` comment in a fenced block is never a
      # section and a setext heading is one.
      private def resolve_section(note : Note, blocks : Array(Blocks::Block), name : String, arg : String) : Section
        unless note.format == "markdown"
          raise ToolFailure.new("#{arg} names a markdown heading, and note #{note.id} is #{note.format}, which has " \
                                "none. Use burl_note_grep to find the line, then its stable_id.")
        end
        headings = MarkdownHeadings.scan(Blocks.join(blocks.map(&.text)))
        found = headings.select { |heading| heading_named?(heading, blocks, name.strip) }
        raise ToolFailure.new(missing_heading(note, headings, blocks, name, arg)) if found.empty?
        raise ToolFailure.new(ambiguous_heading(found, blocks, name, arg)) if found.size > 1
        heading = found.first
        after = headings.find { |other| other.line > heading.line && other.level <= heading.level }
        Section.new(heading: heading, first: heading.line, last: after ? after.line - 1 : blocks.size - 1)
      end

      # `section` on a read: which heading was read, and the section's
      # whole extent, so a caller paging it knows where it ends.
      private def write_section_field(json : JSON::Builder, section : Section) : Nil
        json.field "section" do
          json.object do
            json.field "heading", section.heading.text
            json.field "level", section.heading.level
            json.field "first", section.first
            json.field "last", section.last
          end
        end
      end

      private def heading_named?(heading : MarkdownHeadings::Heading, blocks : Array(Blocks::Block), name : String) : Bool
        return true if blocks[heading.line]?.try(&.stable_id) == name
        if hashes = name.match(/\A(\#{1,6})[ \t]+(.*?)(?:[ \t]+#+)?[ \t]*\z/)
          return heading.level == hashes[1].size && heading.text == hashes[2]
        end
        heading.text == name
      end

      private def missing_heading(note : Note, headings : Array(MarkdownHeadings::Heading), blocks : Array(Blocks::Block),
                                  name : String, arg : String) : String
        listed = headings.first(30).map { |h| "#{"#" * h.level} #{h.text} (#{blocks[h.line].stable_id})" }
        more = headings.size > 30 ? " and #{headings.size - 30} more" : ""
        have = headings.empty? ? "it has no headings" : "its headings are: #{listed.join("; ")}#{more}"
        "#{arg} #{name.inspect} is not a heading of note #{note.id}, so nothing was done; #{have}. " \
        "Pass the heading's text as the note spells it, with or without its #s, or its line's stable_id."
      end

      private def ambiguous_heading(found : Array(MarkdownHeadings::Heading), blocks : Array(Blocks::Block),
                                    name : String, arg : String) : String
        listed = found.map { |h| "line #{h.line} #{"#" * h.level} #{h.text} (#{blocks[h.line].stable_id})" }
        "#{arg} #{name.inspect} names #{found.size} headings, so nothing was done: #{listed.join("; ")}. " \
        "Pass the one you mean by its line's stable_id."
      end

      # Moved here from `tools/writes.cr` with `#line_gone` (plan 1009,
      # TABLE-MCP): the table tools in `tools/tables.cr` write lines the
      # same way, and a section reaches only this file's defs.
      # `base` or `force`, the blocks the edit is made against, and the
      # write: `#note_set_line`'s steps, for the tools that change how
      # many lines a note has. The block turns the blocks the caller read
      # (or, under `force`, the note's current blocks) into the note's
      # whole new line list; its second argument says which it was given.
      # The block also names the line the edit is anchored to, or nil: it is
      # refused inside the write if that line is gone. From the block
      # because `under` finds its anchor in the blocks the block is given.
      private def edit_lines(args : JSON::Any, id : Int64, tool : String,
                             & : Array(Blocks::Block), Bool -> {Array({String?, String}), String?}) : String
        base = arg_s?(args, "base")
        force = arg_b?(args, "force") || false
        if base.nil? == !force
          raise ToolFailure.new(
            base ? "Pass exactly one of base or force, not both." : base_or_force(tool, "these lines' ids"))
        end

        merge =
          begin
            if base
              check_hash(base)
              base_blocks =
                begin
                  @notes.blocks_at(id, base)
                rescue ex : Notes::BaseMismatch
                  raise base_mismatch_failure(ex)
                end
              unless base_blocks
                raise ToolFailure.new(
                  "base #{base} is no longer in this database's object store, so the merge " \
                  "has no base to work from and this write was NOT applied. That version was " \
                  "freed by a compaction. Read the note again with burl_note_read, find the " \
                  "lines you meant in that read's blocks, and send that read's hash as base.")
              end
              lines, require_line = yield(base_blocks, false)
              @notes.merge_body_lines(id, lines, base_blocks, Blocks::Side::Theirs, require_line: require_line, remap_spans: true)
            else
              lines, require_line = yield(@notes.blocks.of(id), true)
              @notes.force_body_lines(id, lines, require_line: require_line, remap_spans: true)
            end
          rescue ex : Notes::LineGone
            raise ToolFailure.new(line_gone(ex.stable_id))
          end

        write_result(fetch(id), base, merge)
      end

      private def line_gone(stable_id : String) : String
        "#{stable_id} is not in this note now -- it was deleted or rewritten since your read, " \
        "or belongs to another note -- so nothing was written. Read the note again with " \
        "burl_note_read and take the line from that read's blocks."
      end
    end
  end
end
