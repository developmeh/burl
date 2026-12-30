require "digest/sha256"
require "db"
require "uuid"
require "./write_transaction"
require "./blocks"

module Burl
  # The content-addressed object store and the Merkle tree over the note
  # tree (ADR-0016 part 5 and its 2026-08-15 addendum, ticket #45).
  #
  # ## What this replaces
  #
  # Change tracking by content hash rather than by bookkeeping. Every note
  # is serialised to a byte string, that string is stored under the SHA-256
  # of itself, and a note's hash covers its **children's hashes** — so a
  # change anywhere below a note changes that note's hash, and the tree has
  # a single root hash that summarises everything.
  #
  # One mechanism therefore supplies change detection (differing hashes,
  # no dirty flags), the fork point (one root hash per peer), the
  # three-way merge base (the fork-point tree *is* the base), history (a
  # side effect of keeping objects), and tombstones — with a common
  # ancestor, "present in base, absent in mine" is a delete and "absent in
  # base, present in theirs" is a create. That is git's model, and it is
  # why ADR-0016's first draft's per-device counters, per-peer watermarks
  # and tombstone table are all gone.
  #
  # The safety argument is the point, not the simplification. A counter
  # fails **silently** when one write path forgets to bump it, and that
  # invariant is spread across every mutation site. A hash is derived from
  # content, so the invariant lives on the write path only — and
  # `#stale_notes`/`#consistent?` below can *prove* it holds by recomputing
  # the whole tree from the rows and comparing. `backend/spec/merkle_spec.cr`
  # asserts that after every mutation `Notes` offers, which is the same
  # treatment ADR-0015 gave `wal_autocheckpoint=0`: an invisible,
  # load-bearing invariant gets a spec that fails when it is dropped.
  #
  # ## What is in the file
  #
  # - `objects` — the store: `hash` (64 lowercase hex) -> the exact bytes
  #   that hash. Immutable and append-only; two identical notes on two
  #   devices produce one row.
  # - `object_edges` — parent hash -> child hashes, in order. A mirror of
  #   what the serialisation already says, kept in SQL so **garbage
  #   collection never has to parse an object**; see `#gc!`.
  # - `note_hashes` — the live tree's current hash per note. The working
  #   state, cascaded away with the note.
  # - `merkle_roots` — named roots, and the GC root set. `'live'` is the
  #   current tree; a sync client pins a fork point by adding a row.
  #
  # ## Cost
  #
  # `#touch!` is O(depth) up the path from the changed note, plus one read
  # of each level's sibling hashes. Measured in `backend/db/merkle_perf_bench.cr`
  # rather than asserted — per-save work that is done never today needs a
  # number.
  class Merkle
    class Error < Exception
    end

    # The refusal every parser makes when an object does not open with
    # the tag that parser reads -- **one place, five callers** (#563).
    #
    # It exists to route that refusal to the right class, and it is a
    # chokepoint rather than five edits precisely so the routing cannot
    # drift apart. A tag *later* than this build's is a file from the
    # future and gets `FromTheFuture`, which says "upgrade". Everything
    # else -- an older tag, a tag of the wrong kind, bytes that are not
    # a tag at all -- keeps the plain `Error` this has always raised,
    # because those are a file or a caller that really is wrong and
    # ADR-0016 rule 4 wants them loud.
    #
    # `hash` is `""` from `.parse_root_object`, which has never had one
    # to quote and whose message has always said so.
    private def self.refuse_tag(hash : String, expected : String, tag : String) : NoReturn
      where = hash.empty? ? "" : "#{hash} is "
      detail = "#{where}not a #{expected} object (tag #{tag.inspect})"
      raise Error.new(detail) unless tag_from_the_future?(tag)
      raise FromTheFuture.new(
        "#{detail} -- this file was written by a NEWER burl than this one. " \
        "Your notes are fine; this build is old. Upgrade burl, or restart a " \
        "long-running burl-mcp so it picks up the current build.")
    end

    # `#ingest!`'s refusal of a received body in a later version of
    # `kind`'s own tag than this build reads. Returns for any other body,
    # and the caller raises its plain `Error`.
    def self.refuse_received_from_the_future!(hash : String, kind : String, body : String) : Nil
      colon = body.index(':') || return
      comma = body.index(',') || return
      tag = body[(colon + 1)...comma]
      theirs = split_tag(tag) || return
      ours = expected_tag(kind).try { |t| split_tag(t) } || return
      return unless theirs[0] == ours[0] && tag_from_the_future?(tag)
      raise FromTheFuture.new(
        "#{hash}: a received #{kind} object is in tag #{tag.inspect}, so it was written by a NEWER burl " \
        "than this one, and nothing was stored. Your notes are fine; this build is old. Upgrade burl, " \
        "or restart a long-running burl-mcp so it picks up the current build.")
    end

    # An object written by a **newer** burl than this one (#563).
    #
    # A subclass of `Error` rather than a sibling, deliberately: every
    # existing `rescue Merkle::Error` keeps catching it, so nothing that
    # already handles a bad object starts crashing instead. What the
    # separate class buys is that a caller which *can* say something
    # useful -- the MCP server, the UI's banner -- can match on it and
    # tell a person "upgrade" rather than "your file is corrupt".
    #
    # **That distinction is the whole point.** Before this, an old build
    # meeting a new file reported `is not a burl-note-v7 object (tag
    # "burl-note-v8")`, which reads as damage and sends somebody looking
    # for a backup. It is not damage. Their file is fine and their burl
    # is old.
    class FromTheFuture < Error
    end

    # A note's live object, in a note tag this build reads, does not parse
    # (plan 280, lane-unreadactions). `#note_object` raises it in place of
    # the parse's own `Error`, which names edge counts and never the note,
    # so the conflict queue, a drain and guidance acceptance can say which
    # note it is. Its message is `Merkle.unreadable_note_sentence` with the
    # reason after it, as `Notes::BaseUnreadable`'s is; burl-ui's footer
    # says `#sentence` alone.
    #
    # A subclass of `Error`, on `FromTheFuture`'s reason: every existing
    # `rescue Merkle::Error` keeps catching it.
    class UnreadableNote < Error
      getter note_id : Int64
      getter title : String
      getter reason : String

      def initialize(@note_id : Int64, @title : String, @reason : String)
        super("#{sentence} (#{reason})")
      end

      def sentence : String
        Merkle.unreadable_note_sentence(@note_id, @title)
      end
    end

    # The `merkle_roots` row naming the current tree. Every other name in
    # that table is a pin somebody else put there (a peer's fork point, a
    # snapshot), and GC treats them all alike.
    LIVE_ROOT = "live"

    # The one write of the live root, by a save and by the migration that
    # backfills it. A restamp takes the next rowid as well as the clock,
    # so among trees named in one millisecond, rowid order is the order
    # they were last named in, which is the tie `#named_trees` breaks on.
    # Kept in place, `live` stayed rowid 1 and lost every tie to a row
    # named before it (plan 281, the drain's base choice).
    PUBLISH_LIVE_SQL = <<-SQL
      INSERT INTO merkle_roots (name, hash, kind) VALUES (:name, :hash, 'live')
      ON CONFLICT(name) DO UPDATE
        SET hash = excluded.hash,
            created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'),
            rowid = (SELECT max(rowid) FROM merkle_roots) + 1
      SQL

    # Format tags, and the reason they are *inside* the hashed bytes: a
    # note object and a root object must never be able to collide, and a
    # future serialisation must never be able to collide with this one.
    # Bumping the version here is what makes a format change a different
    # hash rather than a silent reinterpretation of old bytes.
    #
    # ## v2 (ADR-0016 part 3, ticket #40)
    #
    # A note stops hashing its raw `body` and hashes **its blocks' hashes,
    # in ordinal order** instead; a block hashes its own stable id and
    # text. That is what puts block *identity* inside the tree, which is
    # what a merge needs in order to say "this block changed" rather than
    # "the text is different somewhere".
    #
    # `icon` joined the hashed fields at the same time, closing half of
    # ticket #60 while the tag was moving anyway. Attachments stayed out
    # and #60 stays open for them: `sqlar` is keyed on the local rowid, so
    # what identifies an attachment across devices is genuinely unsettled.
    #
    # Everything already excluded stays excluded -- every rowid,
    # `created_at`, `updated_at`.
    #
    # The bump is a supported change rather than a breaking one because
    # the reader is strict and the migration rehashes: v1 objects sit in
    # the store beside the v2 ones until the collector, which has never
    # been able to parse either, frees them for being unreachable.
    #
    # ## v3 (ticket #169)
    #
    # `extension` joins the hashed fields, **immediately after `format`**,
    # and the position is the argument rather than an accident of where
    # there was room. `format` is already hashed and it is *how the body
    # is meant to be read*; for a `'code'` note `extension` is a
    # refinement of exactly that and of nothing else -- it is the only
    # thing in the file that says which language the body is in. Hashing
    # one and not the other means "markdown vs todotxt changes what this
    # note is, Crystal vs SQL does not", which is not a position anybody
    # would defend once it is written down. So the two sit adjacent and a
    # reader meets them as the one concept they are. Field order is
    # permanent -- it is inside the hash -- so this is the last chance to
    # put it anywhere.
    #
    # Ticket #160 left it out deliberately and said so; #169 is that gap
    # closed. It lands **before** reintegration (#149) rather than as part
    # of it, for a reason that only holds today: nothing syncs, so no peer
    # holds a hash anybody has to agree with, and the bump costs one local
    # rehash. The identical change after #149 costs a rehash coordinated
    # across peers that disagree about what they hold.
    #
    # **There is no `user_version` bump beside this**, and that is not an
    # omission. The serialisation version lives *in the hashed bytes* --
    # which is what the tag is for, and why it is the first field -- while
    # `PRAGMA user_version` is the schema's number, and this changes no
    # schema. `Burl::Migrate`'s rehash step reads the tag off the live
    # tree instead of trusting a number, which is the guard shape ticket
    # #160 argued for; here it costs nothing to have, because the answer
    # is already written down in the place that cannot drift from it.
    # ## What is *not* in here, and the rule (#253, ADR-0016's
    # 2026-08-25 addendum)
    #
    # Somebody will eventually arrive here asking why some table of
    # theirs moves no hash, so the answer lives beside the tags rather
    # than only in an ADR: **the tree is over notes, and everything in
    # it hangs off one.** `ROOT_TAG` is a forest root over child
    # *notes*; `NOTE_TAG` is a note's fields plus its blocks and its
    # children. A thing that is a field of a note joins by being named
    # in `#serialize_note` and bumping `NOTE_TAG` -- which is what
    # `icon` did in v2 and `extension` in v3, and what attachments
    # (#60) will do, since every attachment table is keyed on a
    # `note_id`.
    #
    # A thing that belongs to the *database* has no note to hang off,
    # and would need a second child kind under `ROOT_TAG` -- a new
    # object kind, the first this tree would have. `dictionary`
    # (ADR-0022 §3) is the only such table in the schema; every other
    # one is a note's field, an index derived from notes, this store
    # itself, or the sync bookkeeping in `published_copies`/`imports`/
    # `merge_conflicts`, which describes the relationship *between*
    # files and is deliberately local to each.
    #
    # #253 asked for the dictionary to join, and was closed won't-fix
    # rather than deferred: the reasoning is in the ADR and the short
    # version is that a hash is half the mechanism and a drain is the
    # other half, `Import.apply!` is note-shaped end to end, and the
    # gap costs squiggles where #60's costs files.
    #
    # One correction worth carrying, because the ticket has it backwards
    # and it would put the next person off: joining a *set* to this tree
    # needs no tombstone table and produces no conflicts. This class's
    # header already says why -- with a common ancestor, "present in
    # base, absent in mine" is a delete -- and a word is a boolean per
    # side, so if both sides moved it from the same base they moved it
    # to the same value. It is easier than it looks; it is still not
    # first in the queue.
    #
    # ## The second child kind exists now, and it is a field (#49, ADR-0040)
    #
    # The paragraph above was written when the population of
    # database-level facts was one. It is two: `file_settings` -- the
    # settings somebody pinned *for this file* -- joins the tree with
    # `burl-tree-v2`, as **one object of kind `settings`** whose hash the
    # root carries in a field of its own, *in front of* the note
    # children rather than among them. The distinction is what keeps
    # `#root_children`, `Diff.between_roots`, `Checkout.apply!` and
    # `Migrate.live_tree_current?` walking notes only, with no edit; the
    # hash still goes into the root blob's `children`, so `object_edges`
    # and `REACHABLE_CTE` reach it exactly as they reach a note. A file
    # with no pins has no settings object and an empty field.
    #
    # `burl-settings-v1` is the sorted `(key, value)` pairs, and nothing
    # else -- not `updated_at`, not `device`, which are last-writer-wins
    # evidence outside the hash for the reason `notes.updated_at` is
    # outside `#serialize_note`. `ROOT_TAG_V1` is kept because a fork pin,
    # a checkpoint or a history root recorded before the bump is still a
    # `burl-tree-v1` object in the store, still a valid merge base, and
    # `.parse_root` has to keep reading it; it has no settings field.
    #
    # **And the addendum's claim that a `ROOT_TAG` bump "needs no
    # `user_version` bump" is half right.** No number, yes -- but
    # `Migrate.live_tree_current?` reads a *note's* tag and never the
    # root's, so the bump fires nothing on its own. `Migrate.to_v18`
    # drops the live root (ADR-0025, rule 4), which is what makes the
    # rehash happen; see `Migrate.live_root_tag_current?`.
    # ## v5 and v3: no object hash is written inside an object (#542)
    #
    # A note object used to carry its blocks' hashes inline, as 64-char
    # hex netstrings, **and** `object_edges` carried the same list again
    # as one row per block. Measured on this repo's own notebook: a note
    # object averaged 13,477 bytes of which **319 was the note** -- the
    # hashes were 97.6% of it -- and `objects` plus `object_edges` plus
    # their indexes were 84.7% of a 117 MB file.
    #
    # So the rule, and it is one sentence: **an object hash never
    # appears in an object's body; it is an edge. A hash that names no
    # object appears as hex.** The second half is what keeps
    # `file.content_hash`/`link.content_hash` inline -- they name rows
    # in `files`/`sqlar`, not in `objects`, so there is no edge for them
    # to be.
    #
    # What the body keeps is the *structure*: `net(blocks.size)` and
    # `net(children.size)` stand exactly where the two hash lists were,
    # and `serialize_root` keeps its settings `opt` as a bare `+`/`-`
    # marker. **The body is the schema that says what each edge position
    # means** -- which is not a new convention, it is the one
    # `#root_edges` and `.parse_root_object` have followed since
    # ADR-0040, where a root's settings hash and its child notes already
    # share one flat ordered list with no kind column.
    #
    # `objects.kind` is deliberately **not** that schema. It is an index
    # and a fine one, but `Import.apply!` copies it verbatim out of a
    # received file and `.tag_for_kind` says outright that kind and tag
    # can disagree. The body is covered by the hash the object is stored
    # under; the kind column is not. A partition read off the body
    # cannot be lied about without changing the hash.
    #
    # **Removing the child-note hashes and the root's settings hash is
    # more than #542 decided** -- Paul decided "the block list stored
    # once". They are the same redundancy over the rest of the same
    # population, `object_edges` already carried them, and leaving them
    # behind would have been the rule applied to half its members.
    #
    # Two consequences, both load-bearing:
    #
    # - **The hash is no longer `SHA-256` of the stored body.** It is
    #   `SHA-256` of the *preimage*: the body, then every object hash
    #   the object names, in edge order, each framed as a hex netstring
    #   exactly as it used to be. `Blob.of` is the only place that
    #   composes it, so the invariant cannot drift. **The hash still
    #   covers every block hash and every child hash** -- a scheme where
    #   it did not would hash two notes with different blocks the same.
    # - **`objects.body` gets *better* as a recovery ladder, not worse.**
    #   The schema argues at length that `body` is TEXT on purpose so
    #   `SELECT body FROM objects` in stock `sqlite3` shows a readable
    #   note. Binary hashes *inline* would have forced it to BLOB and
    #   destroyed that; taking them out entirely leaves the body as
    #   prose. It is also what keeps `#tag_mismatches` able to read the
    #   tag with `substr`/`instr` in SQL, which a BLOB body would break
    #   silently.
    #
    # `BLOCK_TAG` and `SETTINGS_TAG` do not move: neither object names
    # another object, so neither has a byte to lose.
    #
    # ## v7: the third child kind, one level down (#525)
    #
    # `file_settings` above is the trick applied at the *root*: an
    # object of its own kind, named by a marker in front of the children
    # rather than among them, so every walker over notes keeps walking
    # notes with no edit. `burl-note-v7` applies the same trick one
    # level down -- a note says whether it carries **guidance**, and the
    # guidance object is a counted list of `BLOCK_TAG` hashes.
    #
    # **Reusing `BLOCK_TAG` rather than inventing a guidance-line tag is
    # the whole reason this shape was chosen over a scalar field** (#525
    # option D over option B). A block is what `Import`'s three-way
    # merge is written over, so guidance that is made of blocks can
    # merge line by line; a scalar could only take last-writer-wins,
    # which on prose discards one side silently.
    #
    # Its hash goes **first** in the note's `object_edges`, matching
    # `#root_edges`' settings-first ordering for the same reason: the
    # partition a reader needs is in the *body*, and the edge list is
    # flat, ordered and kind-blind. The body says `+` or `-`; it never
    # says which hash, because since v5 no body does.
    NOTE_TAG     = "burl-note-v7"
    ROOT_TAG     = "burl-tree-v3"
    BLOCK_TAG    = "burl-block-v1"
    SETTINGS_TAG = "burl-settings-v1"
    GUIDANCE_TAG = "burl-guidance-v1"

    # ## v8 is not a bump: TWO note tags are current (ADR-0052)
    #
    # A note carrying annotations serialises as `burl-note-v8`: every v7
    # field unchanged, plus one more edge -- its annotations object --
    # after the guidance edge and before the blocks. A note carrying none
    # serialises as `NOTE_TAG`, **byte for byte what v7 wrote**, so
    # annotations rehash only the notes that have them, v7 history stays
    # revertable, and an older build refuses (through #563's
    # `FromTheFuture`) only where it meets an annotated note.
    #
    # **The tag is the marker.** v7 says "no annotations edge", v8 says
    # "exactly one", so the body needs no `+`/`-` of its own -- which is
    # also what keeps an unannotated note's bytes unchanged.
    #
    # Every reader that used to compare against one note tag goes
    # through `.note_tags` instead. That list is the ruling's condition,
    # and a reader left on `NOTE_TAG` alone is wrong in a specific way:
    # it calls every annotated note superseded, which in
    # `Migrate.drop_superseded_objects!` is a DELETE.
    ANNOTATED_NOTE_TAG = "burl-note-v8"
    # ADR-0056: a note holding a large file, which also hashes each large
    # file's name. `-v9` is `-v7` and `-v10` is `-v8`, each linked entry
    # carrying `files.name_hint` after its mime. A note with no large file
    # stays in `-v7` or `-v8`, byte for byte.
    NAMED_NOTE_TAG           = "burl-note-v9"
    NAMED_ANNOTATED_NOTE_TAG = "burl-note-v10"
    ANNOTATIONS_TAG          = "burl-annotations-v1"
    ANNOTATION_TAG           = "burl-annotation-v1"
    # ADR-0052's amendment (2026-10-07): a remark that has been removed or
    # undone. One that never was stays `ANNOTATION_TAG` byte for byte --
    # decision 2's two-tag shape again, for the remark object -- so every
    # reader deciding whether an annotation object is current asks
    # `.annotation_tags`, as every note reader asks `.note_tags`. A reader
    # left on v1 alone calls every removed remark superseded, which in
    # `Migrate.drop_superseded_objects!` is a DELETE.
    ANNOTATION_TAG_V2 = "burl-annotation-v2"

    # ADR-0066: a deleted note, and the Deleted section itself, serialise
    # in the deleted twin of the tag they would otherwise have. `-v11` to
    # `-v14` are `-v7` to `-v10` byte for byte apart from the tag, which
    # is the marker: no body field says "deleted", as no body field says
    # "annotated" (ADR-0052). A note that is not deleted keeps its tag and
    # its bytes, so only Deleted rehashes.
    #
    # The section's own twin is what keeps an older build read-only: it
    # sweeps every object in a tag it does not read unless a LIVE one is
    # in a newer tag, and the section is never removed (measured with
    # 1.80.2, note 2110).
    DELETED_NOTE_TAG                 = "burl-note-v11"
    DELETED_ANNOTATED_NOTE_TAG       = "burl-note-v12"
    DELETED_NAMED_NOTE_TAG           = "burl-note-v13"
    DELETED_NAMED_ANNOTATED_NOTE_TAG = "burl-note-v14"
    DELETED_NOTE_TAGS                = {DELETED_NOTE_TAG, DELETED_ANNOTATED_NOTE_TAG,
                                        DELETED_NAMED_NOTE_TAG, DELETED_NAMED_ANNOTATED_NOTE_TAG}

    NOTE_TAGS = {NOTE_TAG, ANNOTATED_NOTE_TAG, NAMED_NOTE_TAG, NAMED_ANNOTATED_NOTE_TAG,
                 DELETED_NOTE_TAG, DELETED_ANNOTATED_NOTE_TAG, DELETED_NAMED_NOTE_TAG,
                 DELETED_NAMED_ANNOTATED_NOTE_TAG}
    ANNOTATION_TAGS = {ANNOTATION_TAG, ANNOTATION_TAG_V2}

    def self.annotation_tags : Tuple(String, String)
      ANNOTATION_TAGS
    end

    def self.note_tags : Tuple(String, String, String, String, String, String, String, String)
      NOTE_TAGS
    end

    # ## The superseded note tags are GONE, and that is a disposition
    # rather than a leftover (#542)
    #
    # `NOTE_TAG_V2`, `NOTE_TAG_V3` and `ROOT_TAG_V1` lived here so
    # `.parse_note`/`.parse_root_object` could read forward over objects
    # an older binary had written, under #387's rule that *not current*
    # is not *not understood*. **Migration 21 clears `objects` and
    # `object_edges` outright and rebuilds the live tree**, so after it
    # no v2, v3 **or v4** object survives in a migrated file -- and
    # keeping two of those arms while dropping the third would be an
    # inconsistency nobody could explain later. #542 rule 4 is exactly
    # this: no cross-version read path, and no code pretending
    # otherwise.
    #
    # **The one case that could still meet old bytes is a drain from an
    # un-migrated published copy, and it is refused before any parse
    # runs.** `Import.require_base!` asks
    # `SELECT 1 FROM objects WHERE hash = :hash` for the fork pin, and a
    # migrated file's objects are all v5-hashed, so the copy's recorded
    # base is absent and the drain stops at *"no common root to merge
    # from"* -- which is the answer #542 decided is correct and which
    # `import_spec` asserts rather than tolerates. `.parse_note` is
    # never reached. That ordering is shown, not reasoned: see the
    # example named "refuses a pre-migration copy before parsing any
    # object".
    #
    # `#tag_mismatches` keeps its job unchanged. It reads what is
    # *written* rather than what a reader accepts, so a file somebody
    # repaired by hand still reports a stale object in `burl stats`.

    # Both a `DB::Database` and a bare `DB::Connection` are accepted, and
    # the connection case is not hypothetical: `Burl::Migrate` builds the
    # whole tree inside one `BEGIN IMMEDIATE` on one connection, and
    # reaching for `@db` there would check out a *second* pooled
    # connection that is not in that transaction.
    alias Session = DB::Database | DB::Connection

    # One `notes` row, as much of it as the hash covers. `body` is not
    # here: since v2 the text arrives as blocks, and a `body` in this
    # record would be a second, redundant description of it that could
    # disagree.
    record Row,
      id : Int64,
      parent_id : Int64?,
      stable_id : String,
      sort_key : String,
      title : String,
      format : String,
      extension : String?,
      icon : String?,
      rich_spans : String?,
      archived : Bool,
      # ADR-0066: `notes.deleted`. Defaulted so a row built by hand for a
      # note outside Deleted need not spell it.
      deleted : Bool = false

    # A parsed note object: what `#note_object` gets back out of the store.
    # `blocks` are block-object hashes in ordinal order, `children` are
    # note-object hashes in `sort_key` order. Two separate arrays because
    # they mean different things -- `object_edges` flattens them into one
    # ordered list, which is all garbage collection needs, and this is
    # where the distinction comes back.

    # One tier-1 attachment, as much of it as the hash covers
    # (ADR-0042, #60).
    #
    # `filename` is the identity, and it needs no help: `sqlar` is
    # `PRIMARY KEY (name)` with
    # `CHECK (name = 'notes/' || note_id || '/' || filename)`, so the
    # schema already guarantees one filename per note. The note's own
    # `stable_id` supplies the other half, which is why no rowid
    # appears here or anywhere below.
    #
    # `mime` is caller-supplied (`Attachments#add(..., mime : String?)`),
    # so it is *told* and inside. `sz`, `mtime`, `mode` and `created_at`
    # are observed or defaulted and are out -- see ADR-0042 for the
    # measurement behind `mode` in particular.
    record FileEntry, filename : String, mime : String?, content_hash : String

    # One tier-2 attachment: a `note_files` row and the `files` row it
    # names.
    #
    # `content_hash` is read rather than recomputed -- `files` is
    # content-addressed already and `files.content_hash` is `UNIQUE`.
    # `role` is the third column of `note_files`' primary key, which is
    # what lets one file be attached to one note twice and is therefore
    # part of the identity rather than a property of it.
    #
    # `name` is the name this note shows the file under (ADR-0056):
    # `note_files.filename` since v44 (#418-b), `files.name_hint` before,
    # and the same text on every row v44 migrated. Nil when it was
    # read from a `-v7` or `-v8` object, which did not carry it.
    record LinkedEntry, content_hash : String, role : String, mime : String?, name : String? = nil

    # One tier-3 attachment: a `shortcuts` row, **by name alone**.
    #
    # Paul, 2026-09-11: *"shortcuts that are outside the burls storage
    # match in name only"*. `external_path` is told and still excluded,
    # because it is the part of a shortcut that is about the machine
    # rather than about the notebook -- `/home/me/doc.pdf` and
    # `/Users/me/doc.pdf` are one shortcut seen from two places, and a
    # format that called them different would manufacture a conflict on
    # every laptop-to-desktop sync.
    #
    # `shortcuts` has no uniqueness constraint, so two rows can share a
    # note and a filename. That is harmless here *because of the
    # ordering*: sorted by filename, two same-named shortcuts contribute
    # two identical entries and both sides see two.
    record ShortcutEntry, filename : String

    # Everything a note's attachments contribute, in one value so the
    # three lists travel together and cannot be passed in the wrong
    # order.
    #
    # **`#empty?` was deleted by #542 and that is the finding rather
    # than tidying.** It read *"what every pre-v4 note object reads back
    # as"*, and it had exactly one caller in the whole tree, ever: the
    # `merkle_spec` example asserting that a `burl-note-v2` body reads
    # back with no attachments. Rule 4 deleted that example with the
    # read-forward path it tested, which left the method reached by
    # nothing -- **`checks.burl-unreachable` found it, not a reader.**
    #
    # Deleted rather than kept-with-reason because its premise went with
    # its caller: there is no pre-v4 note object to read back. Its own
    # comment said so and would have been a stale premise sitting on a
    # live method. Established with `git log -S` rather than by
    # recognising the name -- defined in `7654f3ac` (`burl-note-v4`,
    # #60/ADR-0042), so it was never mine to begin with.
    record Attached,
      files : Array(FileEntry),
      linked : Array(LinkedEntry),
      shortcuts : Array(ShortcutEntry) do
      # Whether `other`, a side compared against this base, holds the files
      # this one does, however each is stored. A copy without attachments
      # holds a small file the large way (`Strip`): by name and contents it
      # is the same file, under the role strip mints. Its type is not
      # compared across the two ways, since the large way holds one type
      # per contents. Nor is a second name of one contents missing from
      # such a side a change: the large way holds one name per note.
      def same_files?(other : Attached, hidden : Bool = false) : Bool
        return true if self == other
        return false unless shortcuts.map(&.filename).sort! == other.shortcuts.map(&.filename).sort!
        mine, theirs = files.dup, other.files.dup
        mine.reject! { |f| theirs.index(f).try { |at| theirs.delete_at(at) } }
        large, other_large = linked.dup, other.linked.dup
        large.reject! { |l| other_large.index(l).try { |at| other_large.delete_at(at) } }
        mine.reject! { |f| Attached.take_large(other_large, f) }
        theirs.reject! { |f| Attached.take_large(large, f) }
        mine.reject! do |f|
          other.linked.any? do |l|
            l.role == STRIPPED_ROLE && l.content_hash == f.content_hash && l.name != f.filename &&
              (files.any? { |b| b.filename == l.name && b.content_hash == f.content_hash } ||
                (hidden && linked.any? { |b| b.name == l.name && b.content_hash == f.content_hash }))
          end
        end
        mine.empty? && theirs.empty? && large.empty? && other_large.empty?
      end

      # The role of the link `Strip` makes for a small file.
      STRIPPED_ROLE = "embedded"

      protected def self.take_large(large : Array(LinkedEntry), file : FileEntry) : Bool
        # Takes out of `large` the entry that is `file` held the large way.
        at = large.index do |l|
          l.role == STRIPPED_ROLE && l.name == file.filename && l.content_hash == file.content_hash
        end
        at ? !!large.delete_at(at) : false
      end

      def self.none : Attached
        new([] of FileEntry, [] of LinkedEntry, [] of ShortcutEntry)
      end
    end
    record NoteObject,
      hash : String,
      stable_id : String,
      parent_stable_id : String?,
      sort_key : String,
      title : String,
      format : String,
      extension : String?,
      icon : String?,
      rich_spans : String?,
      # Since `burl-note-v6` (#538). Not defaulted: every v6 object
      # carries the byte, and there is no older tag this parses.
      archived : Bool,
      blocks : Array(String),
      children : Array(String),
      # Empty for a v2 or v3 object, which is exact rather than a
      # default: those bytes did not cover attachments, so there is no
      # v3 note whose attachments were anything else *as far as its
      # hash was concerned*. See `NOTE_TAG_V3`.
      attached : Attached = Attached.none,
      # #525. The note's guidance object's hash -- edge 0 when the
      # body's marker is `+` -- or nil for a note carrying none.
      #
      # **Nil is a state a v7 note really is in, not an absent field.**
      # The marker is always present and always read, so this is never
      # "what an older tag reads back as"; it is the note saying it has
      # no guidance. The default is here so a caller building a note
      # object by hand need not spell it.
      guidance : String? = nil,
      # ADR-0052. The annotations object's hash -- the edge after the
      # guidance edge -- for a `burl-note-v8` note, and nil for a v7 one.
      # Nil is a state: the tag says there is no edge.
      annotations : String? = nil,
      # ADR-0066: true for a note in a deleted twin tag. The tag is the
      # marker; no body field says it.
      deleted : Bool = false

    # A parsed annotations object (ADR-0052): one note's remarks, in
    # `(at, stable_id)` order, as `ANNOTATION_TAG` hashes off its edges.
    record AnnotationsObject,
      hash : String,
      members : Array(String)

    # One remark as it travels. Everything but `retired_at`, which is
    # each file's own fact (the coordinator's ruling, 2026-10-05), and
    # the note's id, which the note naming the object already carries.
    record AnnotationObject,
      hash : String,
      stable_id : String,
      line_stable_id : String,
      author : String,
      at : String,
      line_text : String,
      text : String,
      # ADR-0052's amendment: present only in a `burl-annotation-v2`
      # object; a v1 object is a remark never acted on.
      removed : Bool = false,
      removed_seq : Int64 = 0_i64,
      removed_at : String? = nil

    # A parsed block object.
    record BlockObject,
      hash : String,
      stable_id : String,
      text : String,
      rich_spans : String?

    # A parsed settings object (ADR-0040 §5): the file's pins, in key
    # order. `pairs` rather than a `Hash` because the order is part of
    # the bytes and a reader comparing two of these wants the same order
    # both times.
    record SettingsObject,
      hash : String,
      pairs : Array({String, String})

    # A parsed root: the settings object's hash, if the file has pins,
    # and the top-level notes' hashes. `#root_children` still answers the
    # second on its own, which is what every note walker asks for.
    record RootObject,
      settings : String?,
      children : Array(String)

    # A parsed guidance object (#525): the block hashes of the guidance
    # attached to one note, in `ordinal` order.
    #
    # It is deliberately the *same* list shape a note's blocks take, and
    # its members are ordinary `BLOCK_TAG` objects, so
    # `Merkle#block_object` reads them and `Import`'s three-way block
    # merge is the same code rather than a second copy of it.
    #
    # `blocks` comes off `object_edges` rather than out of the body,
    # since v5 and for #542's reason: the body carries the count that
    # partitions the edge list, and no hash.
    record GuidanceObject,
      hash : String,
      blocks : Array(String)

    # An object ready to be written: its hash, its kind, the bytes that
    # go in `objects.body`, and the object hashes that go in
    # `object_edges`. Since v5 the third and the fourth are disjoint --
    # `text` names no object -- and the hash covers both. Build one with
    # `.of`, never with `.new`.
    record Blob,
      hash : String,
      kind : String,
      text : String,
      children : Array(String) do
      # **The only place an object's hash is composed** (#542).
      #
      # Since v5 the stored bytes and the hashed bytes are not the same
      # bytes: `text` is what goes in `objects.body` and names no object,
      # `children` is what goes in `object_edges`, and the hash covers
      # both. Two functions could drift; one constructor cannot, which is
      # why every `Blob` in this file is built through here rather than
      # by handing `Blob.new` a digest somebody took separately.
      def self.of(kind : String, text : String, children : Array(String)) : Blob
        new(Merkle.digest(Merkle.preimage(text, children)), kind, text, children)
      end
    end

    # A whole tree hashed from the rows, in memory, having written
    # nothing. `blobs` is in **child-before-parent** order, so inserting
    # it front to back never references an object that is not there yet.
    record Computed,
      note_hashes : Hash(Int64, String),
      root_hash : String,
      blobs : Array(Blob)

    # How many objects have been read out of the store through this
    # handle. Not diagnostics for their own sake: "descend only where the
    # hashes differ" is the *entire* claim of the Merkle tree, and an
    # implementation that quietly walked everything would still return
    # the right diff. `backend/spec/merkle_spec.cr` asserts a bound on
    # this across a thousand-note tree with one changed leaf, which is
    # the only way that claim is checked rather than believed.
    getter objects_read = 0_i64

    def initialize(@db : Session)
    end

    # ------------------------------------------------------------------
    # Serialisation
    # ------------------------------------------------------------------
    #
    # Netstrings (`<byte length>:<bytes>,`), fixed field order, a format
    # tag first. See the ADR-0016 addendum for the injectivity argument;
    # the short version is that every variable-length field is preceded by
    # its exact byte length, so no reader and no writer can confuse where
    # one field ends and the next begins, and the field *count* is fixed
    # by the tag.
    #
    # The `,` terminator is redundant given the length and is kept
    # deliberately (djb's own reason for it): a stream that has slipped by
    # one byte fails at a known position rather than reading a plausible
    # wrong answer.

    # `<len>:<bytes>,` for a present value.
    private def self.net(io : IO, value : String) : Nil
      io << value.bytesize << ':' << value << ','
    end

    # `-` for nil, `+` then a netstring for a value. A distinct marker
    # rather than "an empty netstring means nil", because `rich_spans`
    # can legitimately be `""` and a scheme that could not tell that from
    # `NULL` would hash two different notes the same.
    private def self.opt(io : IO, value : String?) : Nil
      if value
        io << '+'
        net(io, value)
      else
        io << '-'
      end
    end

    # The bytes a note is **stored** as. `parent_stable_id` is the
    # *parent's* stable id, never a rowid.
    #
    # Since v5 this is not the same thing as the bytes a note *hashes*
    # to: `block_count` and `child_count` stand where the two hash lists
    # used to be, and the hashes themselves are the object's edges. See
    # `.preimage`, which is what the hash is taken over, and `NOTE_TAG`
    # for the whole argument. **The order the hashes go in the edge list
    # is still the thing #44 had to land first for** -- blocks in
    # `ordinal` order, children in `sort_key` order -- because two
    # devices that disagree on sibling order would hash identical
    # content differently, and moving the list out of the body does not
    # change that by a byte.
    #
    # Deliberately absent: every rowid, `created_at`, `updated_at`. A
    # wall-clock timestamp in the hash makes two devices diverge over
    # nothing at all, which is the whole failure this excludes.
    def self.serialize_note(row : Row, parent_stable_id : String?,
                            block_count : Int32, child_count : Int32,
                            attached : Attached = Attached.none,
                            has_guidance : Bool = false,
                            has_annotations : Bool = false) : String
      String.build do |io|
        # ADR-0052: the tag is the only byte that differs. An unannotated
        # note writes exactly what v7 wrote; see `NOTE_TAGS`.
        # ADR-0056: named when every large file it holds has its name.
        # An object restated from `-v7`/`-v8` has none, and stays there.
        named = !attached.linked.empty? && attached.linked.all?(&.name)
        net(io, Merkle.note_tag_for(has_annotations, named, row.deleted))
        net(io, row.stable_id)
        opt(io, parent_stable_id)
        net(io, row.sort_key)
        net(io, row.title)
        net(io, row.format)
        # Since `burl-note-v3` (ticket #169), and here rather than at the
        # end because it refines the field above it -- see `NOTE_TAG`.
        # `opt` rather than `net` because the column is nullable, and the
        # `+`/`-` marker is what keeps "no extension" a different hash
        # from `""` the way it already does for `icon` below.
        opt(io, row.extension)
        opt(io, row.icon)
        opt(io, row.rich_spans)
        # Since `burl-note-v6` (#538). A single netstring `"0"` or `"1"`
        # rather than `opt`, because the column is NOT NULL: there is no
        # third state to distinguish, and a marker byte would encode one
        # that cannot occur.
        #
        # Here, with the note's other fields, rather than among the
        # attachment lists below: archiving is a fact about the note, and
        # the lists after it are its content. Field order is permanent
        # -- it is inside the hash -- so this is the last chance to put
        # it anywhere.
        net(io, row.archived ? "1" : "0")
        # Since `burl-note-v7` (#525). A bare `+`/`-` marker and **not
        # the hash**: since v5 no object hash appears in an object's
        # body, it is an edge. So this says only *whether* there is a
        # guidance object, exactly as `serialize_root` says whether
        # there is a settings one, and `#recompute_now!` writes that
        # hash first in the edge list.
        #
        # Here, with the note's other fields, for `archived`'s reason
        # directly above: carrying guidance is a fact about the note,
        # and the lists after it are its content.
        io << (has_guidance ? '+' : '-')
        # Since `burl-note-v4` (#60, ADR-0042). Three lists rather than
        # one because the three kinds carry different identities:
        # tier 1 is named by a filename the schema keeps unique per
        # note, tier 2 by which bytes and in what role, tier 3 by name
        # alone. Each is sorted by its own identity so two
        # serialisations of one note are one byte string -- the caller
        # is not trusted to have ordered them, because `#rebuild!` and
        # `#ensure_hash` reach them by different queries.
        #
        # Ahead of the blocks rather than after the children: these are
        # the note's own content, and blocks and children are its
        # structure.
        sorted_files = attached.files.sort_by(&.filename)
        net(io, sorted_files.size.to_s)
        sorted_files.each do |file|
          net(io, file.filename)
          opt(io, file.mime)
          net(io, file.content_hash)
        end
        sorted_linked = attached.linked.sort_by { |link| {link.content_hash, link.role} }
        net(io, sorted_linked.size.to_s)
        sorted_linked.each do |link|
          net(io, link.content_hash)
          net(io, link.role)
          opt(io, link.mime)
          net(io, link.name.not_nil!) if named
        end
        sorted_shortcuts = attached.shortcuts.map(&.filename).sort!
        net(io, sorted_shortcuts.size.to_s)
        sorted_shortcuts.each { |filename| net(io, filename) }
        # The two counts the hash lists used to precede, and now stand
        # in for. **This is the schema for the edge list** -- the first
        # `block_count` edges are blocks, the next `child_count` are
        # child notes -- and it is inside the hash, where
        # `objects.kind` is not.
        net(io, block_count.to_s)
        net(io, child_count.to_s)
      end
    end

    # The bytes an object **hashes** to: what is stored, then every
    # object hash it names, in edge order, each framed as a hex
    # netstring (#542).
    #
    # Framed hex rather than raw bytes for one reason and it is not
    # compactness -- the preimage is never stored, so its size buys
    # nothing. It is that the framing is the injectivity argument
    # ADR-0016's addendum already makes, unchanged: every
    # variable-length field is preceded by its exact byte length, and a
    # fixed-width field is fixed-width. Raw bytes here would mean a
    # `String` holding arbitrary bytes, which is a footgun in every
    # comparison, log line and error message downstream for a saving of
    # thirty microseconds of SHA-256.
    #
    # An object with no edges -- a block, a settings object -- hashes
    # its body and nothing else, which is exactly what it did before.
    def self.preimage(text : String, children : Array(String)) : String
      return text if children.empty?
      String.build do |io|
        io << text
        children.each { |child| net(io, child) }
      end
    end

    # The bytes a block hashes to: its identity and its text.
    #
    # `stable_id` is *inside* the hash rather than beside it, and that is
    # the whole reason blocks are hashed separately at all. Two blocks
    # with the same text and different ids are different blocks -- one
    # line moved is not the same event as one line retyped -- and a
    # serialisation that left the id out would collapse them and hand the
    # merge resolver a story it cannot tell apart.
    def self.serialize_block(stable_id : String, text : String,
                             rich_spans : String?) : String
      String.build do |io|
        net(io, BLOCK_TAG)
        net(io, stable_id)
        net(io, text)
        opt(io, rich_spans)
      end
    end

    def self.block_blob(block : Blocks::Block) : Blob
      Blob.of("block", serialize_block(block.stable_id, block.text, block.rich_spans),
        [] of String)
    end

    # The bytes the forest root is **stored** as. burl's notes are a
    # forest (many `parent_id IS NULL` rows), so the root is a synthetic
    # object over the top-level notes rather than any one note.
    #
    # `has_settings` says whether the file has pins, as the bare `+`/`-`
    # marker `opt` would have written (ADR-0040 §5) -- the settings
    # object's *hash* is the root's first edge, ahead of the note
    # children, which is where `#root_edges` has put it since v2. The
    # marker is what lets `.parse_root_object` tell the two apart, and
    # it is the oldest instance of the rule v5 now applies to notes:
    # **the body is the schema for the edge list.**
    def self.serialize_root(child_count : Int32, has_settings : Bool) : String
      String.build do |io|
        net(io, ROOT_TAG)
        io << (has_settings ? '+' : '-')
        net(io, child_count.to_s)
      end
    end

    # The bytes a note's guidance hashes to (#525): the count of the
    # `BLOCK_TAG` hashes it names, and nothing else. The hashes
    # themselves are its `object_edges`, since v5 and for #542's reason
    # -- an object hash never appears in an object's body.
    #
    # **No note id and no stable id of its own**, deliberately. A
    # guidance object is named by exactly one note, so its identity is
    # already carried by the thing that points at it; putting the note's
    # id inside would mean two notes with identical guidance hash
    # differently, which costs deduplication and buys nothing a reader
    # can use. This is the same reasoning `serialize_settings` applies
    # to a file's pins one level up.
    #
    # The consequence to know rather than discover: **two notes whose
    # guidance reads the same share one object.** That is correct for a
    # content-addressed store and it means a guidance object's hash
    # cannot be used to work out which note it belongs to.
    def self.serialize_guidance(block_count : Int32) : String
      String.build do |io|
        net(io, GUIDANCE_TAG)
        net(io, block_count.to_s)
      end
    end

    # ADR-0052: a note's annotations object, a count over its member
    # edges, in `(at, stable_id)` order -- the callers sort. No note id,
    # for `serialize_guidance`'s reason.
    def self.serialize_annotations(count : Int32) : String
      String.build do |io|
        net(io, ANNOTATIONS_TAG)
        net(io, count.to_s)
      end
    end

    # One remark. **`at` and `line_text` are inside** (the coordinator's
    # ruling): both are minted once and carried, so they are content.
    # **`retired_at` is not**, so two copies never conflict over when each
    # noticed its line had gone. `line_stable_id` is inside because the
    # anchor is what a receiver needs to place the remark at all.
    #
    # **The removal state is inside, once there is one** (ADR-0052's
    # amendment, decision 9): a remark whose `removed_seq` is 0 writes the
    # v1 bytes it always wrote, and one that has been acted on writes v2 --
    # the v1 fields, then `removed`, `removed_seq` and `removed_at` (empty
    # for none, which an act never leaves). Undo stays v2: it restores
    # the state, not the bytes.
    def self.serialize_annotation(stable_id : String, line_stable_id : String,
                                  author : String, at : String,
                                  line_text : String, text : String,
                                  removed : Bool = false, removed_seq : Int64 = 0_i64,
                                  removed_at : String? = nil) : String
      String.build do |io|
        net(io, removed_seq.zero? ? ANNOTATION_TAG : ANNOTATION_TAG_V2)
        net(io, stable_id)
        net(io, line_stable_id)
        net(io, author)
        net(io, at)
        net(io, line_text)
        net(io, text)
        unless removed_seq.zero?
          net(io, removed ? "1" : "0")
          net(io, removed_seq.to_s)
          net(io, removed_at || "")
        end
      end
    end

    def self.annotation_blob(row : Annotations::Annotation) : Blob
      Blob.of("annotation", serialize_annotation(row.stable_id, row.line_stable_id,
        row.author, row.at, row.line_text, row.text,
        row.removed?, row.removed_seq, row.removed_at), [] of String)
    end

    # The annotations blob over `rows` and its leaves, or nil for none --
    # nil rather than an empty object, for `#guidance_blob`'s reason: a
    # note with no remark must serialise as the v7 note it was.
    def self.annotations_blob(rows : Array(Annotations::Annotation)) : {Blob, Array(Blob)}?
      return nil if rows.empty?
      leaves = rows.sort_by { |row| {row.at, row.stable_id} }.map { |row| annotation_blob(row) }
      hashes = leaves.map(&.hash)
      {Blob.of("annotations", serialize_annotations(hashes.size), hashes), leaves}
    end

    # The bytes the file's pins hash to: every `(key, value)` in key
    # order, and nothing that is not a pin. Callers sort; this writes
    # what it is given, so a reader can prove the order from the bytes.
    def self.serialize_settings(pairs : Array({String, String})) : String
      String.build do |io|
        net(io, SETTINGS_TAG)
        net(io, pairs.size.to_s)
        pairs.each do |(key, value)|
          net(io, key)
          net(io, value)
        end
      end
    end

    def self.digest(text : String) : String
      Digest::SHA256.hexdigest(text)
    end

    # ------------------------------------------------------------------
    # The SQL boundary for a hash (#542)
    # ------------------------------------------------------------------
    #
    # **Crystal side: 64 hex characters, everywhere, unchanged. SQLite
    # side: 32 raw bytes, everywhere.** Every hash column in the seven
    # tables decision 1 names is `BLOB` now, and these two functions are
    # the only place the two representations meet.
    #
    # Hex stays the in-process type deliberately. It is the wire
    # contract (`INSTRUCTIONS`, every MCP result, ADR-0015), it is what
    # a log line, an error message and a `Hash(String, _)` key want, and
    # a `Bytes`-typed refactor would have rippled through 349 lines of
    # `backend/src` and every `"#{hash}"` in them to buy nothing the
    # column type does not already buy.
    #
    # **Which way this fails, because it does not fail one way.** A
    # missed conversion on a *write* raises -- the tables are `STRICT`,
    # so SQLite refuses a TEXT value in a BLOB column. A missed
    # conversion on a *read* raises -- crystal-sqlite3 hands a BLOB back
    # as `Bytes` and `read(String)` is a `TypeCastError`. A missed
    # conversion in a **comparison** does neither: `WHERE hash = :hex`
    # against a BLOB column simply matches nothing, and reads as *not
    # found*. That third case is the one to look for first when
    # something goes quietly empty, and it is why `#hashes_are_binary`
    # in `merkle_spec` asserts over the columns rather than over a list
    # somebody maintains.
    def self.bin(hash : String) : Bytes
      hash.hexbytes
    end

    def self.bin?(hash : String?) : Bytes?
      hash.try { |h| h.hexbytes }
    end

    # `hashes` as their 32 bytes each, end to end in one buffer: what
    # `.bin` gives one at a time, for a caller that binds hundreds of them
    # (`#guidance_intact?`), where a buffer apiece was the larger part of
    # the work (1.5 us a hash of 3.5, measured 2026-12-24). Lower-case hex
    # only, which is what every hash in the process is.
    def self.raw_keys(hashes : Array(String)) : Bytes
      raw = Bytes.new(hashes.size * 32)
      hashes.each_with_index do |hash, at|
        hex = hash.to_slice
        raise Error.new("not a hash: #{hash}") unless hex.size == 64
        32.times { |i| raw[at * 32 + i] = (nibble(hex[2 * i]) << 4) | nibble(hex[2 * i + 1]) }
      end
      raw
    end

    private def self.nibble(char : UInt8) : UInt8
      case char
      when 48_u8..57_u8  then char - 48_u8
      when 97_u8..102_u8 then char - 87_u8
      else                    raise Error.new("not a hex digit: #{char.chr}")
      end
    end

    def self.hex(bytes : Bytes) : String
      bytes.hexstring
    end

    def self.hex?(bytes : Bytes?) : String?
      bytes.try(&.hexstring)
    end

    # Reads back what the two writers above produce. Strict on purpose:
    # a length with a leading zero, a missing terminator or trailing bytes
    # all raise, so the encoding is a bijection onto its own image rather
    # than merely injective. A store that has been corrupted says so here
    # instead of returning a note with a plausible wrong title.
    private class Reader
      def initialize(text : String)
        @bytes = text.to_slice
        @pos = 0
      end

      def net : String
        length = 0
        digits = 0
        loop do
          byte = take
          break if byte === ':'
          unless '0'.ord <= byte <= '9'.ord
            raise Error.new("expected a netstring length digit at #{@pos - 1}")
          end
          raise Error.new("netstring length has a leading zero") if digits == 1 && length == 0
          length = length * 10 + (byte - '0'.ord)
          digits += 1
        end
        raise Error.new("netstring length is empty") if digits == 0
        raise Error.new("netstring runs past the end of the object") if @pos + length > @bytes.size
        value = String.new(@bytes[@pos, length])
        @pos += length
        raise Error.new("netstring is not terminated") unless take === ','
        value
      end

      def opt : String?
        case marker = take
        when '+'.ord then net
        when '-'.ord then nil
        else              raise Error.new("expected '+' or '-', got #{marker}")
        end
      end

      # `opt`'s marker with no payload behind it (#542). A root says
      # whether it has a settings object this way; the hash itself is
      # the root's first edge rather than a field.
      def flag : Bool
        case marker = take
        when '+'.ord then true
        when '-'.ord then false
        else              raise Error.new("expected '+' or '-', got #{marker}")
        end
      end

      # The shortest netstring, `0:,`. Entry sizes below are counted in
      # these, plus one byte for each `opt` marker.
      NET_MIN = 3

      # A count of entries that follow it in this body, each at least
      # `entry_bytes` long (#432). The bound is the bytes left: a count
      # the rest of the body cannot hold is corruption, and refusing it
      # keeps an allocation sized by the count proportional to the body.
      # `.parse_settings` sizes an array by it, and without the bound a
      # 37-byte settings object counting 2,000,000,000 pairs (which fits
      # an `Int32`) took the process past 4 GB (measured 2026-10-31,
      # `import_validation_spec.cr`).
      def count(what : String, entry_bytes : Int32) : Int32
        value = net
        count = value.to_i? || raise Error.new("#{what} count #{value.inspect} is not a number")
        left = @bytes.size - @pos
        room = left // entry_bytes
        if count < 0 || count > room
          raise Error.new("#{what} count #{value} is more than the #{left} bytes after it can hold")
        end
        count
      end

      # A count of edges rather than of bytes: the body says how many of
      # the object's edges are of one kind, so the bound is the edges it
      # has. Refusing a negative count or one above `edges` here is what
      # keeps the callers' sums and slices from raising something other
      # than `Error` on a forged body (burl-support, #432 break pass).
      def edge_count(what : String, edges : Int32) : Int32
        value = net
        count = value.to_i? || raise Error.new("#{what} count #{value.inspect} is not a number")
        unless 0 <= count <= edges
          raise Error.new("#{what} count #{value} is not between 0 and the #{edges} edge(s) there are")
        end
        count
      end

      def done! : Nil
        raise Error.new("#{@bytes.size - @pos} bytes left over") unless @pos == @bytes.size
      end

      private def take : Int32
        raise Error.new("object ended early") if @pos >= @bytes.size
        byte = @bytes[@pos].to_i
        @pos += 1
        byte
      end
    end

    # `edges` is the object's `object_edges` row set, `child_hash` in
    # `seq` order -- what `Merkle#note_object` reads beside the body
    # (#542). This stopped being a pure function of the bytes when the
    # hash lists left the body, and the failure mode of getting it wrong
    # is the safe one: the body's two counts must consume `edges`
    # exactly, so a missing or extra edge **raises** rather than
    # returning a plausible wrong note.
    def self.parse_note(hash : String, text : String,
                        edges : Array(String)) : NoteObject
      reader = Reader.new(text)
      tag = reader.net
      # Exactly the two current tags (ADR-0052), and still exact: v6, v9
      # and a block tag in a note's slot all refuse as before.
      unless NOTE_TAGS.includes?(tag)
        refuse_tag(hash, NOTE_TAG, tag)
      end
      deleted = DELETED_NOTE_TAGS.includes?(tag)
      has_annotations = {ANNOTATED_NOTE_TAG, NAMED_ANNOTATED_NOTE_TAG,
                         DELETED_ANNOTATED_NOTE_TAG, DELETED_NAMED_ANNOTATED_NOTE_TAG}.includes?(tag)
      named = {NAMED_NOTE_TAG, NAMED_ANNOTATED_NOTE_TAG,
               DELETED_NAMED_NOTE_TAG, DELETED_NAMED_ANNOTATED_NOTE_TAG}.includes?(tag)
      stable_id = reader.net
      parent_stable_id = reader.opt
      sort_key = reader.net
      title = reader.net
      format = reader.net
      # Read positionally rather than by probing the reader: `opt`
      # cannot tell a missing field from a present nil one, so a body
      # one version out parsed as this one would silently take `icon`'s
      # marker for `extension` and shift every remaining field by one --
      # which parses, and is wrong. The same argument covers the
      # attachment lists below, where a count read out of the wrong
      # field would be catastrophic rather than merely wrong. It is why
      # the tag check above is exact, and why v5 is the only tag this
      # reads.
      extension = reader.opt
      icon = reader.opt
      rich_spans = reader.opt
      # Since `burl-note-v6` (#538). `net` rather than `opt` for the
      # reason the serialiser gives: the column is NOT NULL, so there is
      # no absent case to mark. Read positionally like everything above
      # it, and the exact tag check is what makes that safe.
      archived = reader.net == "1"
      # Since `burl-note-v7` (#525). A bare marker with no payload, read
      # with `flag` for the reason `serialize_root`'s settings marker
      # has one: since v5 no object hash appears in a body, so this says
      # only *whether* there is a guidance object and the hash itself is
      # edge 0.
      has_guidance = reader.flag
      files = Array(FileEntry).new
      reader.count("file", 2 * Reader::NET_MIN + 1).times do
        files << FileEntry.new(reader.net, reader.opt, reader.net)
      end
      linked = Array(LinkedEntry).new
      reader.count("linked file", (named ? 3 : 2) * Reader::NET_MIN + 1).times do
        content_hash, role, mime = reader.net, reader.net, reader.opt
        linked << LinkedEntry.new(content_hash, role, mime, named ? reader.net : nil)
      end
      shortcuts = Array(ShortcutEntry).new
      reader.count("shortcut", Reader::NET_MIN).times { shortcuts << ShortcutEntry.new(reader.net) }
      attached = Attached.new(files, linked, shortcuts)
      block_count = reader.edge_count("block", edges.size)
      child_count = reader.edge_count("child", edges.size)
      reader.done!
      # The guidance edge is counted by a marker rather than by a
      # number, which is its one difference from the two counts above:
      # there is at most one, so a count would admit a state the marker
      # cannot spell.
      guidance_count = has_guidance ? 1 : 0
      # ADR-0052: counted by the tag, for the guidance edge's reason --
      # there is at most one.
      annotations_count = has_annotations ? 1 : 0
      head = guidance_count + annotations_count
      unless edges.size == head + block_count + child_count
        raise Error.new(
          "#{hash} names #{guidance_count} guidance object(s), #{annotations_count} " \
          "annotations object(s), #{block_count} block(s) " \
          "and #{child_count} child note(s) but has #{edges.size} edge(s)")
      end
      NoteObject.new(hash, stable_id, parent_stable_id, sort_key, title,
        format, extension, icon, rich_spans, archived,
        edges[head, block_count],
        edges[head + block_count, child_count],
        attached, has_guidance ? edges[0] : nil,
        has_annotations ? edges[guidance_count] : nil, deleted)
    end

    # ADR-0052. Strict for `.parse_guidance`'s reason, with its failure
    # mode: the count must consume the edges exactly.
    def self.parse_annotations(hash : String, text : String,
                               edges : Array(String)) : AnnotationsObject
      reader = Reader.new(text)
      tag = reader.net
      refuse_tag(hash, ANNOTATIONS_TAG, tag) unless tag == ANNOTATIONS_TAG
      count = reader.edge_count("annotation", edges.size)
      reader.done!
      unless edges.size == count
        raise Error.new("#{hash} names #{count} annotation(s) but has #{edges.size} edge(s)")
      end
      AnnotationsObject.new(hash, edges)
    end

    def self.parse_annotation(hash : String, text : String) : AnnotationObject
      reader = Reader.new(text)
      tag = reader.net
      refuse_tag(hash, ANNOTATION_TAG_V2, tag) unless ANNOTATION_TAGS.includes?(tag)
      object = AnnotationObject.new(hash, reader.net, reader.net, reader.net,
        reader.net, reader.net, reader.net)
      if tag == ANNOTATION_TAG_V2
        # Strict, for `.parse_note`'s reason: a v2 remark always carries
        # the three, and a count of 0 is a v1 remark spelled wrongly.
        removed = case reader.net
                  when "1" then true
                  when "0" then false
                  else          raise Error.new("#{hash}: removed is neither 0 nor 1")
                  end
        seq = reader.net.to_i64? || raise Error.new("#{hash}: removed_seq is not a number")
        raise Error.new("#{hash}: a burl-annotation-v2 object with removed_seq #{seq}") unless seq > 0
        removed_at = reader.net.presence
        object = object.copy_with(removed: removed, removed_seq: seq, removed_at: removed_at)
      end
      reader.done!
      object
    end

    # #525. Strict for `.parse_note`'s reason: a guidance object that
    # does not open with its own tag is not a guidance object, and
    # saying so here beats returning an empty list that reads as "this
    # note has no guidance".
    #
    # `edges` is its `object_edges` row set, for `.parse_note`'s reason
    # and with its failure mode: the body's count must consume `edges`
    # exactly, so a missing or extra edge raises rather than handing
    # back a plausible wrong list.
    def self.parse_guidance(hash : String, text : String,
                            edges : Array(String)) : GuidanceObject
      reader = Reader.new(text)
      tag = reader.net
      unless tag == GUIDANCE_TAG
        refuse_tag(hash, GUIDANCE_TAG, tag)
      end
      block_count = reader.edge_count("block", edges.size)
      reader.done!
      unless edges.size == block_count
        raise Error.new("#{hash} names #{block_count} block(s) but has #{edges.size} edge(s)")
      end
      GuidanceObject.new(hash, edges)
    end

    def self.parse_block(hash : String, text : String) : BlockObject
      reader = Reader.new(text)
      tag = reader.net
      refuse_tag(hash, BLOCK_TAG, tag) unless tag == BLOCK_TAG
      stable_id = reader.net
      block_text = reader.net
      rich_spans = reader.opt
      reader.done!
      BlockObject.new(hash, stable_id, block_text, rich_spans)
    end

    # One tag only, and the older ones are gone with the objects they
    # described -- see `NOTE_TAG`'s disposition. `edges` is `child_hash`
    # in `seq` order: the settings object's hash first when the marker
    # says there is one, then the note children, which is the order
    # `#root_edges` writes and `RootObject` has always separated.
    def self.parse_root_object(text : String, edges : Array(String)) : RootObject
      reader = Reader.new(text)
      tag = reader.net
      refuse_tag("", ROOT_TAG, tag) unless tag == ROOT_TAG
      has_settings = reader.flag
      child_count = reader.edge_count("child", edges.size)
      reader.done!
      expected = child_count + (has_settings ? 1 : 0)
      unless edges.size == expected
        raise Error.new("a root naming #{child_count} child note(s) and " \
                        "#{has_settings ? 1 : 0} settings object has #{edges.size} edge(s)")
      end
      settings = has_settings ? edges.first : nil
      RootObject.new(settings, has_settings ? edges[1..] : edges)
    end

    def self.parse_settings(hash : String, text : String) : SettingsObject
      reader = Reader.new(text)
      tag = reader.net
      refuse_tag(hash, SETTINGS_TAG, tag) unless tag == SETTINGS_TAG
      count = reader.count("pair", 2 * Reader::NET_MIN)
      pairs = Array({String, String}).new(count) do
        key = reader.net
        {key, reader.net}
      end
      reader.done!
      SettingsObject.new(hash, pairs)
    end

    # Whether an object read out of somebody else's file is what its row
    # says it is (#432): its hash is the digest of its body and edges,
    # its size is its body's, and the parser for its kind reads it whole
    # with exactly those edges, and each edge names an object of the kind
    # its position holds. Raises `Error` naming the first thing that is
    # not so. `edges` must be in `seq` order, and `edge_kinds` holds the
    # kind of the object each one names (nil for one neither file holds).
    #
    # The parse is what checks kind against tag, framing, and that the
    # body's counts consume the edges. The digest is what nothing else
    # checks: every reader trusts the key it looked an object up by.
    #
    # The edge kinds are what the hashes cannot vouch for. A note whose
    # block slot names a note object hashes honestly, drains, and is kept
    # by the import that adopted it, and `#block_object` then refuses it
    # on every later read (measured 2026-10-31, `import_validation_spec.cr`).
    def self.check_object!(hash : String, kind : String, size : Int64,
                           text : String, edges : Array(String),
                           edge_kinds : Array(String?)) : Nil
      unless size == text.bytesize
        raise Error.new("object #{hash} says it is #{size} bytes and its body is #{text.bytesize}")
      end
      unless digest(preimage(text, edges)) == hash
        raise Error.new("object #{hash} is not the digest of its body and edges")
      end
      if {"block", "settings", "annotation"}.includes?(kind) && !edges.empty?
        raise Error.new("#{hash} is a #{kind} object and has #{edges.size} edge(s)")
      end
      # The kind each edge position holds, in edge order: `.note_edges`'
      # order for a note, `#root_edges`' for a root.
      expected =
        case kind
        when "note"
          note = parse_note(hash, text, edges)
          (note.guidance ? ["guidance"] : [] of String) +
            (note.annotations ? ["annotations"] : [] of String) +
            Array.new(note.blocks.size, "block") + Array.new(note.children.size, "note")
        when "root"
          root = parse_root_object(text, edges)
          (root.settings ? ["settings"] : [] of String) + Array.new(root.children.size, "note")
        when "guidance"
          Array.new(parse_guidance(hash, text, edges).blocks.size, "block")
        when "annotations"
          Array.new(parse_annotations(hash, text, edges).members.size, "annotation")
        when "block"      then parse_block(hash, text); [] of String
        when "settings"   then parse_settings(hash, text); [] of String
        when "annotation" then parse_annotation(hash, text); [] of String
        else                   raise Error.new("object #{hash} is of kind #{kind.inspect}, which this build does not know")
        end
      expected.each_with_index do |want, i|
        got = edge_kinds[i]?
        next if got == want
        raise Error.new("object #{hash}'s edge #{i} names #{got ? "a #{got}" : "no"} object " \
                        "where a #{want} object belongs")
      end
      nil
    end

    # ------------------------------------------------------------------
    # Reading the store
    # ------------------------------------------------------------------

    # The bytes stored under `hash`, or nil.
    def object(hash : String) : String?
      @objects_read += 1
      @db.query_one?("SELECT body FROM objects WHERE hash = :hash",
        Merkle.bin(hash), as: String)
    end

    # An object's edges, `child_hash` in `seq` order (#542). Since v5
    # this is the other half of an object: the body says how many edges
    # of each kind there are, these are the hashes.
    #
    # It does **not** touch `objects_read`. That counter exists to check
    # the Merkle tree's one claim -- *descend only where the hashes
    # differ* -- and `merkle_spec` bounds it across a thousand-note tree
    # with one changed leaf. An edge read accompanies an object read
    # rather than replacing or multiplying it, so counting it here would
    # change the number without changing the claim.
    #
    # The list is the one the object hashes over, whether it is stored in
    # full or as a delta (ADR-0063, `EdgeLists.resolve`). A delta that
    # breaks a writer's rule raises `EdgeLists::Damaged`, a `Merkle::Error`.
    def edges_of(hash : String) : Array(String)
      EdgeLists.resolve_kept_hex(@db, hash)
    end

    # Stores one object that arrived from another machine, as itself: the
    # diff sync's only write to the object store (plan 247 slice B, note
    # 1930's storage seam). `children` is the object's full child list,
    # the one its hash covers, whatever the wire sent. The hash is checked
    # before anything is written, so an object that does not match the
    # body and list it came with raises and leaves the store unchanged.
    #
    # It stores objects, not a tree: no `notes` row, no root and no
    # checkpoint moves, and a child need not be stored yet. The sync
    # stores every object a root reaches before it names the root. An
    # object the store already holds is left alone, as `#store` leaves it.
    #
    # `base` names the object the wire's list delta was taken against, when
    # there was one. The list is stored as a delta against it when the
    # writer's rules allow (`#store`); the sync sends a note's versions
    # oldest first, so it is usually held. Returns whether the object was
    # new to the store.
    #
    # The declared `kind` must be one the body's tag belongs to. The hash
    # covers the body and the children, not the kind, so without this an
    # object could be catalogued under any kind its sender named, and the
    # first writer's kind would stand (burl-syncdiff2's H2, 2026-11-28).
    # The tag is the body's first netstring, so it is covered by the hash.
    # Every caller is held to it, the phone's down path included; checking
    # the body's structure and its children's kinds stays the job of a
    # caller taking untrusted input (`/sync/up`, `Import.check_adopted!`).
    #
    # A body in a later version of the declared kind's own tag than this
    # build reads raises `FromTheFuture`, not `Error` (plan 285
    # DELETEGUARD F1): the sender is a newer burl, not a damaged one.
    # Measured on 1.80.2 against a v39 home, the plain `Error` crashed
    # `pull` with a backtrace and gave the phone "which is not a note tag",
    # both of which read as damage. A tag of another kind stays an `Error`.
    def ingest!(hash : String, kind : String, body : String, children : Array(String),
                base : String? = nil) : Bool
      unless Merkle.tag_prefixes(kind).any? { |prefix| body.starts_with?(prefix) }
        opens = body[0, (body.index(',') || 40) + 1].inspect
        Merkle.refuse_received_from_the_future!(hash, kind, body)
        raise Error.new("#{hash}: a received object declared #{kind} opens with #{opens}, which is not a #{kind} tag")
      end
      blob = Blob.of(kind, body, children)
      unless blob.hash == hash
        raise Error.new("#{hash}: a received #{kind} object hashes to #{blob.hash} with the body and #{children.size} children it came with")
      end
      held = @db.query_one?("SELECT 1 FROM objects WHERE hash = :hash", Merkle.bin(hash), as: Int64)
      return false if held
      store(blob, base)
      true
    end

    # What the store has catalogued `hash` as -- `"note"`, `"root"` or
    # `"block"` -- or nil when the store does not hold it at all.
    #
    # Deliberately not `#object` plus a tag read, and the difference is
    # the whole reason this exists (#377). The tag is the first netstring
    # *inside* the body, so asking for it through `#object` costs the
    # entire object: for a block that is the whole block, for a note the
    # whole list of hashes under it. `objects.kind` is a
    # `CHECK (kind IN ('note', 'root', 'block'))` column sitting beside
    # the primary key, so this is one index lookup returning five bytes.
    # A caller that only needs to know *what a hash is* -- and
    # `Import.assert_conflict_kinds!` is that caller, on every hash of
    # every row a drain queues -- must not pay for bytes it will not
    # parse.
    #
    # `kind` is written from the same `Blob` whose `text` carries the tag
    # (`#block_blob` and `#recompute_now!` mint both together), so for
    # anything this store writes *now* the two agree. **They can disagree
    # for an object already on disk, and one does (#387).** This repo's
    # own `burl.burl` holds `f7c4e393...` with `kind = 'note'` and a body
    # tagged `burl-note-v2`, which `.parse_note` refuses with the same
    # message #358 produced from an entirely different cause. It is
    # unreachable from `live`, so ordinary editing never meets it, and
    # reachable from 646 `checkpoint:` roots -- which is what revert,
    # checkout and merge-base resolution walk.
    #
    # So this guard passes that object, and the exact-tag check in
    # `.parse_note` / `.parse_block` is what catches it. That is the
    # reason the exact check stays where it is rather than being folded
    # in here.
    #
    # This comment used to say the two could not disagree. That was an
    # argument from how migration is supposed to work rather than a
    # measurement, and one query disproved it.
    #
    # `@objects_read` is deliberately **not** bumped. That counter backs
    # the "descend only where the hashes differ" claim `merkle_spec` and
    # `merkle_diff_spec` bound, and this reads the catalogue rather than
    # an object -- counting it would move a number that is measuring
    # something else.
    def object_kind(hash : String) : String?
      @db.query_one?("SELECT kind FROM objects WHERE hash = :hash", Merkle.bin(hash), as: String)
    end

    # Is `tag` a note tag of a version this build does not write --
    # `burl-note-v6` or `burl-note-v8` against `burl-note-v7`?
    #
    # **Either direction, and it used to be earlier-only.** The narrow
    # version was right about what it said and wrong about what its one
    # caller needed: `Guidance#object_for` runs on the selected note
    # *every frame*, so leaving the later case to raise meant burl-ui
    # could not open a file from the future at all -- it died on the
    # first frame with `FromTheFuture`, which is #563's crash again with
    # a better message. Measured by driving a v8 fixture through the
    # real binary, which is the only thing that could have shown it: the
    # specs exercise the SQL path and never reach a draw.
    #
    # Still narrower than "not the current tag" in the way that matters,
    # and a spec caught that one too: a tag of another **kind**
    # (`burl-block-v1` in a note's slot) is not a note of any version.
    # It is a wrong hash, and it keeps raising.
    def self.other_note_tag?(tag : String) : Bool
      theirs = split_tag(tag) || return false
      mine = split_tag(NOTE_TAG).not_nil!
      # ADR-0052: "a version this build does not write" is now "neither
      # of `NOTE_TAGS`". Comparing against `NOTE_TAG` alone would call
      # every unannotated note OTHER under a build that writes v8, and
      # `Guidance#object_for` would then hand back no guidance for any
      # of them.
      theirs[0] == mine[0] && !NOTE_TAGS.includes?(tag)
    end

    # The bare tag the object at `hash` opens with -- `burl-note-v6` --
    # or nil for a hash naming nothing.
    #
    # **A question, deliberately, rather than a rescue** (#563). The
    # caller that needs it -- `Guidance#object_for` -- has to survive a
    # note object a stale writer left in an older `NOTE_TAG`, and the
    # obvious way to do that is to catch `Merkle::Error` around the
    # parse. That would be wrong: `Error` is also how a missing object,
    # a truncated body, a wrong-kind hash and a miscounted edge list
    # report themselves, and swallowing the tag case swallows those with
    # it. ADR-0016 rule 4's whole value is that a tag mismatch is
    # **loud**, and returning the tag keeps it loud everywhere nobody
    # has explicitly asked about it.
    #
    # It hands back the tag rather than a verdict because the two kinds
    # of mismatch want opposite treatment. An **older** tag is residue:
    # the object is unreadable, the file is fine, and a reader that can
    # go without it should -- `.other_note_tag?` is that test. A
    # **newer** tag means the whole file was written by a build ahead of
    # this one, and the right answer is to say so rather than to quietly
    # degrade, which is what `.refuse_tag` raising `FromTheFuture` does.
    #
    # An earlier draft returned a `superseded?` boolean instead, and it
    # could not express that split: it answered true for a `burl-block-v1`
    # in a note's slot, which is a wrong hash rather than an old note and
    # has to keep raising. A spec caught it, and the fix was to stop
    # collapsing the answer.
    def object_tag(hash : String) : String?
      body_head = @db.query_one?("SELECT substr(body, 1, instr(body, ',')) FROM objects WHERE hash = :hash",
        Merkle.bin(hash), as: String)
      return nil unless body_head
      index = body_head.index(':') || return nil
      body_head[(index + 1)..].rchop(",")
    end

    # The tag `#serialize_*` writes first inside an object of this
    # `objects.kind`, or nil for a kind this file does not know.
    #
    # One place, because the whole point of #387 is that `kind` and the
    # tag are two records of one fact and can disagree. A second mapping
    # spelled out somewhere else would be a third.
    def self.expected_tag(kind : String) : String?
      case kind
      when "note"        then NOTE_TAG
      when "root"        then ROOT_TAG
      when "block"       then BLOCK_TAG
      when "settings"    then SETTINGS_TAG
      when "guidance"    then GUIDANCE_TAG
      when "annotations" then ANNOTATIONS_TAG
      when "annotation"  then ANNOTATION_TAG
      end
    end

    # Every tag this build writes, for a reader that has a tag in hand
    # and no kind to look it up by.
    #
    # Both note tags (ADR-0052): `.tag_from_the_future?` takes the highest
    # version per stem from this list, so without v8 here a build that
    # writes v8 would call its own annotated notes "from the future".
    ALL_TAGS = {NOTE_TAG, ANNOTATED_NOTE_TAG, NAMED_NOTE_TAG, NAMED_ANNOTATED_NOTE_TAG, ROOT_TAG, BLOCK_TAG, SETTINGS_TAG, GUIDANCE_TAG,
                ANNOTATIONS_TAG, ANNOTATION_TAG, ANNOTATION_TAG_V2, DELETED_NOTE_TAG, DELETED_ANNOTATED_NOTE_TAG,
                DELETED_NAMED_NOTE_TAG, DELETED_NAMED_ANNOTATED_NOTE_TAG}

    # A tag split into its stem and its version -- `burl-note-v7` into
    # `{"burl-note", 7}` -- or nil for anything not of that shape.
    #
    # The stem rather than the `objects.kind` because **the two do not
    # agree**: a root object's kind is `'root'` and its tag is
    # `burl-tree-v3`. Any mapping from one to the other would be a sixth
    # place the kind/tag correspondence is written down, and
    # `.expected_tag` is already the fifth.
    # The note tag a note serialises under (ADR-0052, ADR-0056, ADR-0066).
    def self.note_tag_for(annotated : Bool, named : Bool, deleted : Bool = false) : String
      if deleted
        if annotated
          named ? DELETED_NAMED_ANNOTATED_NOTE_TAG : DELETED_ANNOTATED_NOTE_TAG
        else
          named ? DELETED_NAMED_NOTE_TAG : DELETED_NOTE_TAG
        end
      elsif annotated
        named ? NAMED_ANNOTATED_NOTE_TAG : ANNOTATED_NOTE_TAG
      else
        named ? NAMED_NOTE_TAG : NOTE_TAG
      end
    end

    def self.split_tag(tag : String) : {String, Int32}?
      index = tag.rindex("-v") || return nil
      version = tag[(index + 2)..].to_i? || return nil
      {tag[0...index], version}
    end

    # Was `tag` written by a build **newer** than this one?
    #
    # The question `Migrate` has to ask before it rehashes, and the
    # distinction one predicate could not make (#563). `live_tree_current?`
    # answers "is the live tree in my tag" and returns false in two
    # opposite situations: a tree older than this build, which must be
    # rehashed forward, and a tree **newer**, which must not be touched
    # at all. Rebuilding the second is how a 1.53.0 `burl-mcp` rewrote a
    # v7 notebook down to `burl-note-v6` -- 93 objects, on open, with no
    # tool call and nothing on stderr.
    #
    # **Fails closed in every direction it cannot read.** An unparseable
    # tag, a stem this build has no tag for, and a version it cannot
    # compare all answer `true`, because the cost of a false `true` is a
    # refusal somebody can read and act on, while the cost of a false
    # `false` is a notebook silently rewritten backwards. Those are not
    # symmetric and this is not the place to be even-handed about them.
    #
    # `known` is the tag set of the build asking, and defaults to this
    # one's. It is a parameter so a spec can BE an older build -- one
    # whose list stops at `burl-note-v7` -- and watch it meet a v8 note
    # (ADR-0052, the coordinator's condition 5). Nothing in `src` passes
    # it.
    def self.tag_from_the_future?(tag : String, known : Enumerable(String) = ALL_TAGS) : Bool
      theirs = split_tag(tag) || return true
      # The HIGHEST version of the stem this build knows, not the first:
      # since ADR-0052 `ALL_TAGS` holds two note tags, and `.find` took
      # v7 and called this build's own v8 notes "from the future" -- which
      # opened every annotated file read-only. A spec caught it.
      versions = known.each.compact_map { |t| split_tag(t) }.select { |s| s[0] == theirs[0] }.map(&.[1]).to_a
      return true if versions.empty?
      theirs[1] > versions.max
    end

    # Was this file's *live* tree written by a build newer than this one?
    #
    # **The question `#live_tree_current?` cannot answer** (#563). That
    # method asks "is the live tree in my tag" and returns false in two
    # opposite situations -- a tree older than this build, which
    # `Migrate` must rehash forward, and a tree newer, which it must not
    # touch at all. Rebuilding the second is how a 1.53.0 `burl-mcp`
    # rewrote a v7 notebook down to `burl-note-v6`: 93 objects, on open,
    # with no tool call and nothing on stderr.
    #
    # Read off `note_hashes` and the live root object rather than by
    # walking the tree, which is what the coordinator's rule asks for and
    # is also the cheap answer: `note_hashes` is one row per note with a
    # direct join, where the walk is recursive and runs on every open.
    # The two together cover a pure tag bump in either a note tag or the
    # root tag, which is the case a schema check misses entirely --
    # a tag bump deliberately carries no schema change.
    #
    # False for a file older than the object store, with none of the three
    # tables the query reads: no build wrote a tree into it.
    # `Database.open_or_hold` asks this before any migration, and burl-ui
    # opens every notebook that way, so on a pre-merkle (v0) file the
    # query raised "no such table: merkle_roots" and the launch died
    # (plan 285, V0OPEN; `v0_open_or_hold_spec.cr`). True for a file with
    # one or two of them: `Migrate.to_v3` creates all three together, so
    # that shape is damaged or from a schema this build does not know,
    # and this is the only guard that refuses writes to a newer file.
    # Asked rather than rescued, for `#retirable_checkpoints`' reason.
    def live_tree_from_the_future?(known : Enumerable(String) = ALL_TAGS) : Bool
      present = @db.scalar(
        "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' " \
        "AND name IN ('objects', 'note_hashes', 'merkle_roots')"
      ).as(Int64)
      return false if present.zero?
      return true if present < 3
      tags = [] of String
      @db.query(<<-SQL) do |rs|
        SELECT DISTINCT substr(o.body, instr(o.body, ':') + 1,
                               instr(o.body, ',') - instr(o.body, ':') - 1)
          FROM note_hashes nh JOIN objects o ON o.hash = nh.hash
         UNION
        SELECT DISTINCT substr(o.body, instr(o.body, ':') + 1,
                               instr(o.body, ',') - instr(o.body, ':') - 1)
          FROM merkle_roots r JOIN objects o ON o.hash = r.hash
         WHERE r.name = '#{LIVE_ROOT}'
        SQL
        rs.each { tags << rs.read(String) }
      end
      tags.any? { |tag| Merkle.tag_from_the_future?(tag, known) }
    end

    # Every tag a reader of `kind` accepts: the current one, plus any
    # older serialisation the parser still reads. `TagMismatch#status`
    # is decided against this list, and the distinction it draws is the
    # whole of what `burl stats`' two numbers mean.
    #
    # ## THE LIST IS ONE TAG PER KIND NOW, AND `Status::Stale` HAS AN
    # EMPTY POPULATION (#542)
    #
    # It used to hold the superseded tags a reader still accepted --
    # `burl-tree-v1` for every fork pin and history root older than #49,
    # `burl-note-v2` and `burl-note-v3` for the objects #387 found. That
    # was the *stale* category: the store says `root`, the bytes say a
    # root, and a reader gets a root, so reporting it under the same
    # number as a defect would make `burl stats` print the size of a
    # file's retained history as one, and a detector whose normal
    # reading is a large number has stopped detecting.
    #
    # Migration 21 empties the object store and rebuilds the live tree,
    # and `.parse_note`/`.parse_root_object` read exactly one tag each.
    # **So every mismatch a migrated file can hold is `Unreadable`, and
    # `Stale` cannot be produced.**
    #
    # `Status` keeps both members rather than collapsing to one, and
    # that is a decision rather than an oversight. The two numbers exist
    # because a tag bump *without* a rebuild-and-drop makes the stale
    # population large overnight -- which is exactly the shape of the
    # next bump if it does not carry a migration -- and `#tag_mismatches`
    # is the instrument that would then be reporting a file's whole
    # history as defects. **What is not written is an example asserting
    # `Stale`**: it could only be built by admitting a tag no parser
    # reads, which is the opposite of the sentence below.
    #
    # Adding a tag here is a claim that a parser reads it, and
    # `merkle_spec` holds the two together.
    def self.accepted_tags(kind : String) : Array(String)
      return NOTE_TAGS.to_a if kind == "note"
      return ANNOTATION_TAGS.to_a if kind == "annotation"
      expected_tag(kind).try { |tag| [tag] } || [] of String
    end

    # The exact bytes an object of `kind` opens with -- the tag as the
    # netstring `#serialize_note` and its siblings write first. Built
    # from the constants rather than spelled out, so the day a tag moves
    # this moves with it.
    def self.tag_prefix(kind : String) : String?
      Merkle.expected_tag(kind).try { |tag| "#{tag.bytesize}:#{tag}," }
    end

    # Every prefix a CURRENT object of `kind` may open with: two for a
    # note (ADR-0052), one for everything else. `.tag_prefix` stays the
    # writer-side answer; anything deciding whether an object is current
    # asks this.
    def self.tag_prefixes(kind : String) : Array(String)
      accepted_tags(kind).map { |tag| "#{tag.bytesize}:#{tag}," }
    end

    # The exact bytes every object of one note opens with: the note tag
    # and the note's identity, both as the netstrings
    # `#serialize_note` writes first (#538).
    #
    # `.tag_prefix` one field further along, and built from the same
    # constant for the same reason -- the day `NOTE_TAG` moves, every
    # reader of this moves with it rather than silently matching
    # nothing. A prefix that matches nothing is the failure mode worth
    # naming here, because the caller picks what a compaction rewrites: it
    # would quietly keep every old version.
    #
    # **Plural since ADR-0052**: one note's versions may be in either
    # note tag -- it was v7 until it was annotated -- and a compaction that
    # matched only one would silently keep every version in the other.
    # `(substr(body, 1, ?) = ? OR ...)` over `prefixes`, with its bound
    # values. Exact prefixes rather than `LIKE`, for `#note_object_hashes`'
    # reason: a netstring prefix cannot be forged further along a body.
    #
    # A caller builds the clause where it runs it, one `PREFIX_TEST` per
    # prefix: `"(#{Array.new(prefixes.size, PREFIX_TEST).join(" OR ")})"`.
    PREFIX_TEST = "substr(body, 1, ?) = ?"

    # The values `PREFIX_TEST` binds, two per prefix in order: its length
    # in bytes, then the prefix.
    def self.prefix_args(prefixes : Array(String)) : Array(DB::Any)
      args = [] of DB::Any
      prefixes.each do |prefix|
        args << prefix.bytesize.to_i64
        args << prefix
      end
      args
    end

    def self.note_prefixes(stable_id : String) : Array(String)
      tag_prefixes("note").map do |prefix|
        String.build do |io|
          io << prefix
          net(io, stable_id)
        end
      end
    end

    # One object whose `objects.kind` disagrees with the tag written
    # inside its body: what is stored, and what a reader would accept.
    record TagMismatch, hash : String, kind : String, tag : String do
      # Two categories out of one query (#49, and the disagreement it
      # forced between two rules). **Unreadable**: no reader of `kind`
      # accepts the tag -- a genuine defect, expected to be 0, the
      # number #387 exists for. **Stale**: a reader accepts it but it is
      # not the current tag -- a rehash-pending count, expected to be
      # large right after any serialisation bump and to decay as roots
      # are retired. Both stay *reported*, so the measurement is of what
      # is written; the status is what stops a file's whole retained
      # history printing as defects the day a tag moves.
      enum Status
        Unreadable
        Stale
      end

      def status : Status
        Merkle.accepted_tags(kind).includes?(tag) ? Status::Stale : Status::Unreadable
      end

      def unreadable? : Bool
        status.unreadable?
      end

      def stale? : Bool
        status.stale?
      end
    end

    # Every object in the store whose `kind` column and body tag
    # disagree (#387).
    #
    # ## This measures; it does not refuse
    #
    # That split is deliberate and is the whole design of this method.
    # The invariant "`objects.kind` agrees with the body tag" was an
    # assumption for months -- `#object_kind`'s comment asserted it, and
    # `Migrate`'s rehash rested on it -- and one query disproved it.
    # Replacing an assumption with a *refusal* would take the one
    # database known to violate it, this repo's own `burl.burl`, and
    # make burl decline to open it: a latent defect nobody can currently
    # reach converted into an immediate outage for the person who has
    # it.
    #
    # So this returns rows. `Stats` reports them, which puts the number
    # in front of a person and in front of CI without closing a door,
    # and the specs are where a *fixture* that grows one fails the
    # build. If a caller ever does want to refuse, it refuses on this
    # answer at its own call site, where the consequence is visible.
    #
    # ## Why the prefix and not the parser
    #
    # `.parse_note` raises on a tag it does not know -- `burl-note-v4`,
    # say -- rather than answering, which is right for a reader and
    # useless for a probe; the same argument `Migrate.live_tree_current?`
    # makes. That example used to be `burl-note-v2`, and **#387's own
    # item 2 retired it**: this build reads that tag forward now, so a
    # reader *answers* exactly where this must still report. The
    # substitution sharpens the point rather than blunting it -- a reader
    # coping and a probe reporting are different jobs, and the distance
    # between them is the whole reason this method is not the parser.
    # This compares the
    # leading netstring in SQL, so it costs one scan and no parsing, and
    # it reports what is **written** rather than what a reader would
    # accept, which is the distinction the whole ticket is about.
    #
    # An unknown `kind` is reported rather than skipped. `schema.sql`'s
    # `CHECK (kind IN ('note', 'root', 'block'))` should make it
    # impossible, and "should make it impossible" is the sentence this
    # method exists because of.

    # What a note's attachments contribute to its hash, read from the
    # rows (#60, ADR-0042).
    #
    # Three queries rather than one union: the three tables share no
    # shape, and a union would need padding columns that mean nothing
    # for two thirds of the rows. Ordering is left to
    # `.serialize_note`, which sorts each list by its own identity --
    # this is the reader, and a reader that also ordered would be a
    # second place for the rule to live.
    def attached_of(note_id : Int64) : Attached
      files = [] of FileEntry
      @db.query("SELECT filename, mime_type, content_hash FROM sqlar WHERE note_id = :id", note_id) do |rs|
        rs.each { files << FileEntry.new(rs.read(String), rs.read(String?), rs.read(String)) }
      end
      linked = [] of LinkedEntry
      @db.query(<<-SQL, note_id) do |rs|
        SELECT f.content_hash, nf.role, f.mime, nf.filename
          FROM note_files nf JOIN files f ON f.id = nf.file_id
         WHERE nf.note_id = :id
        SQL
        rs.each { linked << LinkedEntry.new(rs.read(String), rs.read(String), rs.read(String?), rs.read(String)) }
      end
      shortcuts = [] of ShortcutEntry
      @db.query("SELECT filename FROM shortcuts WHERE note_id = :id", note_id) do |rs|
        rs.each { shortcuts << ShortcutEntry.new(rs.read(String)) }
      end
      Attached.new(files, linked, shortcuts)
    end

    # :ditto:, for every note at once -- what `#rebuild!` needs, and
    # three queries rather than three per note.
    def attached_by_note : Hash(Int64, Attached)
      files = Hash(Int64, Array(FileEntry)).new { |h, k| h[k] = [] of FileEntry }
      @db.query("SELECT note_id, filename, mime_type, content_hash FROM sqlar") do |rs|
        rs.each { files[rs.read(Int64)] << FileEntry.new(rs.read(String), rs.read(String?), rs.read(String)) }
      end
      linked = Hash(Int64, Array(LinkedEntry)).new { |h, k| h[k] = [] of LinkedEntry }
      @db.query(<<-SQL) do |rs|
        SELECT nf.note_id, f.content_hash, nf.role, f.mime, nf.filename
          FROM note_files nf JOIN files f ON f.id = nf.file_id
        SQL
        rs.each { linked[rs.read(Int64)] << LinkedEntry.new(rs.read(String), rs.read(String), rs.read(String?), rs.read(String)) }
      end
      shortcuts = Hash(Int64, Array(ShortcutEntry)).new { |h, k| h[k] = [] of ShortcutEntry }
      @db.query("SELECT note_id, filename FROM shortcuts") do |rs|
        rs.each { shortcuts[rs.read(Int64)] << ShortcutEntry.new(rs.read(String)) }
      end
      ids = (files.keys + linked.keys + shortcuts.keys).uniq
      ids.to_h do |id|
        {id, Attached.new(files[id]? || [] of FileEntry,
          linked[id]? || [] of LinkedEntry,
          shortcuts[id]? || [] of ShortcutEntry)}
      end
    end

    def tag_mismatches : Array(TagMismatch)
      rows = [] of TagMismatch
      # Everything not written in the *current* tag for its kind comes
      # back, and `TagMismatch#status` says which of the two things that
      # means; the query does not know about `.accepted_tags` on purpose,
      # so that the count of what is written stays one scan and one
      # answer whatever the reader learns to accept later.
      #
      # **`ELSE ''` is not decoration, and it is a defect fix that rode
      # in with #542 rather than part of the encoding change.** Found by
      # `burl-a1` while adding a fifth `objects.kind` on its own branch:
      # without an `ELSE`, a kind none of the arms names yields NULL,
      # `x <> NULL` is NULL rather than true, and **an object of that
      # kind can never be reported here however it is written**. Its
      # mutation is the evidence -- making an arm never match left all
      # three pre-existing `tag_mismatches` examples green, three
      # examples that could not see the hole they were written beside.
      #
      # That fifth kind is `'guidance'` and it is now here (#525), which
      # is the case the paragraph above was written in anticipation of:
      # the arm was added and the `ELSE` is what made adding it safe to
      # get wrong. The `CHECK` on `objects.kind` admits **five** values
      # today, so burl cannot write a sixth -- but a file repaired by
      # something that did not enforce it can hold one, which is the
      # same route `BodyMismatch::Reason::Missing` documents for a
      # foreign key. `''` is never a body prefix, so an unknown kind is
      # always reported; the `instr(body, ',') = 0` arm below still
      # covers a body with no netstring at all.
      # The second CASE is the other current note tag (ADR-0052), and
      # its `ELSE ''` is load-bearing: a NULL there would make `NOT IN`
      # NULL for every other kind and report nothing at all.
      tags = {NOTE_TAG, ROOT_TAG, BLOCK_TAG, SETTINGS_TAG, GUIDANCE_TAG, ANNOTATIONS_TAG, ANNOTATION_TAG, ANNOTATED_NOTE_TAG,
              ANNOTATION_TAG_V2, NAMED_NOTE_TAG, NAMED_ANNOTATED_NOTE_TAG, DELETED_NOTE_TAG,
              DELETED_ANNOTATED_NOTE_TAG, DELETED_NAMED_NOTE_TAG, DELETED_NAMED_ANNOTATED_NOTE_TAG}
      @db.query(<<-SQL, *tags) do |rs|
        SELECT hash, kind, substr(body, 1, instr(body, ',')) AS head
        FROM objects
        WHERE substr(body, 1, instr(body, ',') - 1) NOT IN (
          CASE kind
            WHEN 'note'        THEN length(:note)        || ':' || :note
            WHEN 'root'        THEN length(:root)        || ':' || :root
            WHEN 'block'       THEN length(:block)       || ':' || :block
            WHEN 'settings'    THEN length(:settings)    || ':' || :settings
            WHEN 'guidance'    THEN length(:guidance)    || ':' || :guidance
            WHEN 'annotations' THEN length(:annotations) || ':' || :annotations
            WHEN 'annotation'  THEN length(:annotation)  || ':' || :annotation
            ELSE ''
          END,
          CASE kind
            WHEN 'note' THEN length(:note8) || ':' || :note8
            WHEN 'annotation' THEN length(:annotation2) || ':' || :annotation2
            ELSE ''
          END,
          -- ADR-0056's two named note tags, one CASE each: a CASE yields one
          -- value per kind, so a third and a fourth note tag need their own.
          CASE kind WHEN 'note' THEN length(:note9) || ':' || :note9 ELSE '' END,
          CASE kind WHEN 'note' THEN length(:note10) || ':' || :note10 ELSE '' END,
          -- ADR-0066's four deleted twins, one CASE each for the same reason.
          CASE kind WHEN 'note' THEN length(:note11) || ':' || :note11 ELSE '' END,
          CASE kind WHEN 'note' THEN length(:note12) || ':' || :note12 ELSE '' END,
          CASE kind WHEN 'note' THEN length(:note13) || ':' || :note13 ELSE '' END,
          CASE kind WHEN 'note' THEN length(:note14) || ':' || :note14 ELSE '' END)
          OR instr(body, ',') = 0
        SQL
        rs.each do
          hash = Merkle.hex(rs.read(Bytes))
          kind = rs.read(String)
          head = rs.read(String)
          # The netstring back to a bare tag, for a person reading the
          # report. A body with no comma at all has no netstring to
          # quote, and says so rather than quoting an empty string.
          tag = head.empty? ? "(no netstring)" : head.lchop(head.split(':', 2).first + ":").rchop(",")
          rows << TagMismatch.new(hash, kind, tag)
        end
      end
      rows
    end

    # A note whose rows and whose hashed object disagree (#445).
    #
    # `#reason` says which of four things happened, because they are not
    # one defect: an unhashed note and a note whose text moved are very
    # different questions, and collapsing them would make the count
    # unreadable the moment either is non-zero.
    record BodyMismatch, note_id : Int64, stable_id : String, hash : String?, reason : Reason do
      enum Reason
        # `note_hashes` has no row for this note, so nothing was
        # compared. Reported rather than skipped: a note nobody hashed
        # is exactly the case that would otherwise make "checked, none"
        # a claim about a note this never looked at.
        Unhashed
        # The hash names an object that is not in the store.
        # `note_hashes.hash REFERENCES objects(hash)` and every
        # connection burl opens sets `foreign_keys=1`, so burl cannot
        # produce this -- and it is still reachable by the route this
        # whole instrument exists for, a file written or repaired by
        # something that did not enforce them.
        Missing
        # The note object is there and names a block object that is not.
        Incomplete
        # Both readable, and the body the rows spell is not the body the
        # object spells. The state #412 closed the window on.
        Differs
        # The note object is there and this build cannot read it: in a
        # note tag it reads, it does not parse (plan 280, lane-unreadname),
        # or it is in an older or a newer note tag (lane-unreadactions).
        # `#unreadable_note_form` says which. Nothing was compared, and
        # the report goes on rather than raising.
        Unreadable
      end

      def unhashed? : Bool
        reason.unhashed?
      end

      def unreadable? : Bool
        reason.unreadable?
      end

      def differs? : Bool
        reason.differs?
      end
    end

    # Every note whose body rows disagree with the object its hash names
    # (#445).
    #
    # ## What this is for
    #
    # #412 closed the window that produced this state: every body
    # mutator now publishes its rows and the hash over them in one
    # `WriteTransaction` (`Notes#publishing`), so a reader can no longer
    # be handed a body and a hash describing different revisions.
    # **Closing a window does not repair a file that went through it
    # while it was open.** The rows and the hash used to be two
    # transactions, so a process that died between them left a note
    # whose body is a revision ahead of the object its hash names,
    # permanently, and nothing repairs it on open -- `Migrate`'s only
    # rehash is #169's one-time pass, which is a schema step rather than
    # a consistency check.
    #
    # So the class is closed going forward and unmeasured backwards.
    # This is the instrument for the backwards half.
    #
    # ## This measures; it does not repair and does not refuse
    #
    # `#tag_mismatches`' rule, for its reason: a refusal wired into the
    # open path converts a latent defect nobody can currently reach into
    # an outage for the person who has one. And it is deliberately not
    # in the reader either -- putting it in `MCP::Tools#read_result`
    # would make every read reconstruct the body from the object, which
    # is defence that hides the measurement it is defending against.
    #
    # ## Cost, measured rather than argued (#445 asked for this)
    #
    # On this repo's own `burl.burl` -- 80 notes, 14,370 block objects
    # read:
    #
    #     Stats.of, before this was in it   320.7 ms
    #     #tag_mismatches                    11.0 ms
    #     this                               55.1 ms
    #     Stats.of, with it                 377.0 ms
    #
    # So it is about a sixth of a report that was already affordable,
    # and roughly five times `#tag_mismatches` -- which is the right
    # ratio to expect, because that one is a single scan with no parsing
    # and this reconstructs an object per note and parses every block it
    # names. `Stats.of` documents itself as affordable because a person
    # or a CI job runs it once against a file; that argument now covers
    # this with a number behind it rather than by inheritance.
    #
    # A `LEFT JOIN`, so a note with no `note_hashes` row is *reported*
    # rather than quietly not compared. "Checked, none" has to be a
    # statement about every note or it is not the statement it looks
    # like.
    def body_mismatches : Array(BodyMismatch)
      rows = [] of {Int64, String, String, String?}
      @db.query(<<-SQL) do |rs|
        SELECT n.id, n.stable_id, n.body, nh.hash
          FROM notes n
          LEFT JOIN note_hashes nh ON nh.note_id = n.id
         ORDER BY n.id
        SQL
        rs.each do
          rows << {rs.read(Int64), rs.read(String), rs.read(String), Merkle.hex?(rs.read(Bytes?))}
        end
      end

      found = [] of BodyMismatch
      rows.each do |(id, stable_id, body, hash)|
        unless hash
          found << BodyMismatch.new(id, stable_id, nil, BodyMismatch::Reason::Unhashed)
          next
        end
        object =
          begin
            note_object?(hash)
          rescue ex : Error
            # Asked only on a failure, so a healthy file parses each note
            # once. Anything other than a note object this build cannot
            # read -- a block in a note's slot, say -- still raises.
            raise ex unless unreadable_note_form(hash)
            found << BodyMismatch.new(id, stable_id, hash, BodyMismatch::Reason::Unreadable)
            next
          end
        unless object
          found << BodyMismatch.new(id, stable_id, hash, BodyMismatch::Reason::Missing)
          next
        end
        blocks = block_objects?(object)
        unless blocks
          found << BodyMismatch.new(id, stable_id, hash, BodyMismatch::Reason::Incomplete)
          next
        end
        if Blocks.join(blocks.map(&.text)) != body
          found << BodyMismatch.new(id, stable_id, hash, BodyMismatch::Reason::Differs)
        end
      end
      found
    end

    def note_object(hash : String) : NoteObject
      text = object(hash) || raise Error.new("no object #{hash}")
      parse_naming_note(hash, text)
    end

    # `.parse_note`, except that a note's live object that does not parse
    # raises `UnreadableNote`, naming the note (plan 280,
    # lane-unreadactions). Measured on master eaf0d3c7, the conflict
    # queue, every drain and `burl_merge_report` reached a damaged note
    # through `#note_object` and said only "block count 3 is not between 0
    # and the 0 edge(s) there are". Naming it here covers all of them,
    # including callers written later.
    #
    # Only a note's **live** object can be named. Any other object that
    # does not parse (a merge base, say) keeps the plain `Error`, for
    # `Notes::BaseUnreadable`'s reason: an unparseable object cannot say
    # whose version it was. The extra lookups run only after a parse has
    # failed, so a healthy read costs what it did.
    private def parse_naming_note(hash : String, text : String) : NoteObject
      Merkle.parse_note(hash, text, edges_of(hash))
    rescue ex : Error
      raise unreadable_note(hash) || ex
    end

    # The `UnreadableNote` for `hash` when it is a note's live object and
    # `#unreadable_note_reason` answers for it; nil otherwise. Public for
    # `Guidance#accept!`, whose read tolerates the damage on purpose.
    def unreadable_note(hash : String) : UnreadableNote?
      reason = unreadable_note_reason(hash) || return nil
      note = @db.query_one?(<<-SQL, Merkle.bin(hash), as: {Int64, String}) || return nil
        SELECT n.id, n.title FROM note_hashes nh JOIN notes n ON n.id = nh.note_id
         WHERE nh.hash = :hash
        SQL
      UnreadableNote.new(note[0], note[1], reason)
    end

    # A note's text, back out of the store: what history and the merge
    # base are *for*, and the reason block objects are stored rather than
    # merely hashed. The note object names its blocks and nothing more, so
    # without these rows a fork-point tree would hold no words at all.
    def block_object(hash : String) : BlockObject
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_block(hash, text)
    end

    # Writes a block object no note holds yet and returns it as
    # `#block_object` reads it. For an import that queues a conflict over
    # a line it rewrote before merging (plan 1009, TABLE-REMAP): a queued
    # row's three hashes must already be in the store (`Import`'s
    # `.assert_conflict_kinds!`), and the queue keeps them reachable once
    # they are.
    def store_block!(stable_id : String, text : String, rich_spans : String?) : BlockObject
      hash = store(Blob.of("block", Merkle.serialize_block(stable_id, text, rich_spans), [] of String))
      BlockObject.new(hash, stable_id, text, rich_spans)
    end

    def body_of(note : NoteObject) : String
      Blocks.join(note.blocks.map { |hash| block_object(hash).text })
    end

    # `#note_object` for a caller that has to tell **"that version is
    # gone"** from every other way this can fail -- ticket #297, where a
    # merge base arrives from outside as 64 hex characters and the
    # answer to a missing one has to be a refusal a client can act on
    # rather than an exception.
    #
    # Nil means only one thing: `#gc!` collected it, because nothing
    # pinned the root it hung under and `Database#compact!` ran. Bytes
    # that are present but are a *block* or a *root* object still raise,
    # and that distinction is the point of the method: a hash naming the
    # wrong kind of object is a caller sending the wrong string, not a
    # version that expired, and telling somebody to re-read and retry
    # would be the wrong advice.
    def note_object?(hash : String) : NoteObject?
      text = object(hash) || return nil
      Merkle.parse_note(hash, text, edges_of(hash))
    end

    # `note`'s blocks, in ordinal order, or nil when any one of them has
    # been collected.
    #
    # All-or-nothing rather than "the ones still there", and that is the
    # whole contract: a partial base is a base that silently spells a
    # different note, and a merge computed against one would drop the
    # lines it could not see. #297's refusal is built on this returning
    # nil rather than a short list.
    #
    # A note object and its blocks are stored together and freed
    # together -- `object_edges` names the parent-child link and `#gc!`
    # deletes by reachability in one statement -- so in practice this is
    # nil only alongside `#note_object?` being nil. It is checked anyway,
    # because "in practice" is not a guarantee a merge base can rest on.
    def block_objects?(note : NoteObject) : Array(BlockObject)?
      objects = Array(BlockObject).new(note.blocks.size)
      note.blocks.each do |hash|
        text = object(hash) || return nil
        objects << Merkle.parse_block(hash, text)
      end
      objects
    end

    def root_children(hash : String) : Array(String)
      root_object(hash).children
    end

    def root_object(hash : String) : RootObject
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_root_object(text, edges_of(hash))
    end

    # The settings object a root names, or nil for a root with no pins
    # -- which is every `burl-tree-v1` root, and every v2 root over a
    # file nobody pinned anything in.
    def root_settings(hash : String) : SettingsObject?
      settings_hash = root_object(hash).settings || return nil
      settings_object(settings_hash)
    end

    def settings_object(hash : String) : SettingsObject
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_settings(hash, text)
    end

    # Why the note object `hash` does not parse, when the store holds it in
    # a note tag this build reads; nil otherwise (plan 280, lane-openbad).
    #
    # **Present, in our own tag, and unparseable -- nothing wider.** That
    # is the case Paul ruled on (2026-10-31, "Open it; refuse the note"):
    # the notebook opens and that note is refused. The rest stay with
    # their callers, on ADR-0016 rule 4: a missing object, and an object
    # of another kind in a note's slot (a block, say), still raise from
    # `#note_object`, and an older or a future note tag has
    # `Guidance#object_for`'s own answer.
    def unreadable_note_reason(hash : String) : String?
      tag = object_tag(hash) || return nil
      return nil unless NOTE_TAGS.includes?(tag)
      text = object(hash) || return nil
      Merkle.parse_note(hash, text, edges_of(hash))
      nil
    rescue ex : Error
      ex.message.to_s
    end

    # `note 1 "Welcome" is stored in a form this burl cannot read`: the one
    # sentence for a note `#unreadable_note_reason` answers for. Paul kept
    # it on 2026-10-31 and it is frame A of REVIEW note 989. burl-ui's
    # footer, `burl-backend stats` and burl-mcp all say it, so it lives
    # here, below all three (plan 280, lane-unreadname). The title is
    # spelled as `inspect` spells it, so a quote or a newline in it cannot
    # break a one-line footer or a JSON reader's line.
    #
    # `form` says which of three things is wrong. `Damaged` is the object
    # above. `Older` and `Newer` are an object in a note tag this build
    # does not read, an older or a newer one, which `burl-backend stats`
    # names too (Paul, 2026-10-31, by question prompt: "Name older/newer";
    # plan 280, lane-unreadactions).
    def self.unreadable_note_sentence(id : Int64, title : String,
                                      form : NoteForm = NoteForm::Damaged) : String
      %(note #{id} #{title.inspect} is stored in #{form.phrase} this burl cannot read)
    end

    # How a note's live object is unreadable: see `.unreadable_note_sentence`.
    enum NoteForm
      Damaged
      Older
      Newer

      def phrase : String
        case self
        in Damaged then "a form"
        in Older   then "an older form"
        in Newer   then "a newer form"
        end
      end

      # `stats`' JSON `form`.
      def to_json_value : String
        to_s.downcase
      end
    end

    # The form and the reason, when `hash`'s note object is unreadable in
    # one of `NoteForm`'s three ways; nil for one this build reads, and for
    # anything that is not a note object at all (a missing hash, a block
    # in a note's slot), which keep raising from `#note_object`.
    def unreadable_note_form(hash : String) : {NoteForm, String}?
      tag = object_tag(hash) || return nil
      if Merkle.other_note_tag?(tag)
        form = Merkle.tag_from_the_future?(tag) ? NoteForm::Newer : NoteForm::Older
        return {form, other_tag_reason(hash)}
      end
      reason = unreadable_note_reason(hash) || return nil
      {NoteForm::Damaged, reason}
    end

    # The parse's own refusal of an object in another note tag: it names
    # the tag, and for a newer one says to upgrade. `.parse_note` refuses
    # every tag outside `NOTE_TAGS` before reading a field, so it always
    # raises here; the second line is a plain `Exception`, which this
    # rescue lets through, because reaching it is a bug.
    private def other_tag_reason(hash : String) : String
      Merkle.parse_note(hash, object(hash).not_nil!, edges_of(hash))
      raise "BUG: .parse_note read #{hash}, an object in another note tag"
    rescue ex : Error
      ex.message.to_s
    end

    # #525: the guidance object a note names, or nil for a note carrying
    # none. `#root_settings`' shape one level down.
    def note_guidance(hash : String) : GuidanceObject?
      guidance_hash = note_object(hash).guidance || return nil
      guidance_object(guidance_hash)
    end

    def guidance_object(hash : String) : GuidanceObject
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_guidance(hash, text, edges_of(hash))
    end

    # A guidance object as this file holds it: its lines, read once, and
    # the hash those bodies have.
    record GuidanceRead, hash : String, blocks : Array(BlockObject)

    # `guidance` as read: the hash is the digest of its own body over the
    # digest of each line's body, which is how `Blob.of` named them when
    # they were written, and the lines are parsed from those same bodies.
    # The hash is `guidance.hash` for every object this build stored. A
    # file is only rows, so a body can differ from the one its key names;
    # a reader that acts on a guidance hash (a press, a signature) asks
    # here, and so acts on the text it hands out. One read of the bodies
    # serves both, a statement for every `BATCH_ROWS` lines. The window
    # asks for every note that carries guidance each time the file or the
    # selection changes (`App#refresh_guidance_marks!`), not every frame.
    def guidance_as_read(guidance : GuidanceObject) : GuidanceRead
      text = object(guidance.hash) || raise Error.new("no object #{guidance.hash}")
      bodies = {} of String => String
      guidance.blocks.uniq.each_slice(BATCH_ROWS) do |chunk|
        args = chunk.map { |hash| Merkle.bin(hash).as(DB::Any) }
        @db.query("SELECT hash, body FROM objects WHERE hash IN (" + Array.new(chunk.size, "?").join(", ") + ")",
          args: args) do |rs|
          rs.each do
            key = Merkle.hex(rs.read(Bytes))
            body = rs.read(String)
            bodies[key] ||= body
          end
        end
      end
      digests = [] of String
      blocks = [] of BlockObject
      guidance.blocks.each do |hash|
        body = bodies[hash]? || raise Error.new("no object #{hash}")
        digests << Merkle.digest(body)
        blocks << Merkle.parse_block(hash, body)
      end
      GuidanceRead.new(Merkle.digest(Merkle.preimage(text, digests)), blocks)
    end

    # Whether `guidance`'s stored bodies are the text its hash names: the
    # same verdict as `guidance_as_read(guidance).hash == guidance.hash`,
    # for a caller that needs the verdict and no line. The object's own
    # body and line list must digest to its hash, and every line's body
    # to that line's key. When both hold, the hash as read is the digest
    # of the same bytes, so it is the object's hash.
    #
    # It is the cheap form on purpose: the window asks it for each note
    # above the selected one after every write. The bodies are digested
    # as the bytes SQLite holds, with one digest object and no string or
    # parsed line made for any of them. A line with no row is false, not
    # an error: the caller then takes the full read, which says what is
    # wrong the way it always did.
    #
    # The rule a later edit must keep: every way this read can differ
    # from the full one answers false. A missing row, a row that does not
    # digest to its key, a key that is not 64 hex digits (`.raw_keys`
    # raises, and `Guidance#hash_for` takes that as false) all do.
    def guidance_intact?(guidance : GuidanceObject) : Bool
      text = object(guidance.hash) || raise Error.new("no object #{guidance.hash}")
      return false unless Merkle.digest(Merkle.preimage(text, guidance.blocks)) == guidance.hash
      keys = guidance.blocks.uniq
      digest = Digest::SHA256.new
      sum = Bytes.new(32)
      found = 0
      raw = Merkle.raw_keys(keys)
      0.step(to: keys.size - 1, by: BATCH_ROWS) do |start|
        count = Math.min(BATCH_ROWS, keys.size - start)
        args = Array(DB::Any).new(count) { |i| raw[(start + i) * 32, 32].as(DB::Any) }
        sql = "SELECT hash, CAST(body AS BLOB) FROM objects WHERE hash IN (" + Array.new(count, "?").join(", ") + ")"
        @db.query(sql, args: args) do |rs|
          rs.each do
            key = rs.read(Bytes)
            body = rs.read(Bytes)
            digest.reset
            digest.update(body)
            digest.final(sum)
            return false unless sum == key
            found += 1
          end
        end
      end
      found == keys.size
    end

    def annotations_object(hash : String) : AnnotationsObject
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_annotations(hash, text, edges_of(hash))
    end

    def annotation_object(hash : String) : AnnotationObject
      text = object(hash) || raise Error.new("no object #{hash}")
      Merkle.parse_annotation(hash, text)
    end

    # A note object's remarks as stored in the tree, in `(at, stable_id)`
    # order, or empty for a v7 note. What `Import` and `Checkout` read.
    def annotations_of(note : NoteObject) : Array(AnnotationObject)
      hash = note.annotations || return [] of AnnotationObject
      annotations_object(hash).members.map { |member| annotation_object(member) }
    end

    # The hash the tree at `hash` takes when **restated in the
    # serialisation this build writes** -- the same tree, the same words,
    # the same order, spelled with today's tags (ticket #479).
    #
    # ## The question it exists to answer
    #
    # `Checkout.revert!` rebuilds the live tree after applying a target
    # and refuses to commit unless the result reproduces that target. It
    # compared against the target's **stored** hash, which asserts that
    # re-serialising a historical tree yields its historical bytes -- and
    # **that is an equality no serialisation bump can survive.**
    # `#rebuild!` composes its objects from rows through
    # `.serialize_note` and `.serialize_root`, which always write the
    # current tags, so a target recorded under an older one rebuilds to a
    # different hash however faithfully it was applied. It is not
    # hypothetical and not only about the future: this repository's own
    # `burl.burl` holds one `burl-note-v2` note (#387) that nine
    # `history:` roots name, and every one of those reverts fails on the
    # comparison rather than on anything being wrong.
    #
    # So the honest question is not "are these bytes the bytes we
    # stored" but "does the tree we just built mean what the target
    # means", and this is the second question asked in the only currency
    # a Merkle tree has.
    #
    # ## Why this is not a relaxation
    #
    # For a tree whose objects are already current, restating them is the
    # identity: the same fields through the same serialiser produce the
    # same bytes and therefore the same hash. So `#restated(target)`
    # **equals** `target` for every tree that is not stale, and the
    # comparison in `revert!` is byte-for-byte the check it has always
    # been on every file that has not lived through a bump. A genuine
    # mis-apply -- a dropped note, a reordered sibling, a lost line --
    # changes what the rebuild spells and still fails, because this
    # restates the *target*, never the rebuild. `checkout_spec` asserts
    # both halves rather than resting on this paragraph.
    #
    # This is #387's distinction one level up: the check conflated "not
    # the bytes we stored" with "not the tree we stored", and only the
    # first is being let go.
    #
    # ## ITS NON-IDENTITY POPULATION IS EMPTY TODAY, AND THAT IS
    # LEDGERED RATHER THAN ASSERTED (#542)
    #
    # Everything above describes a *stale* target -- a tree holding an
    # object written in a superseded tag. **#542 removed that
    # population.** Migration 21 clears the store and rebuilds the live
    # tree, so a migrated file holds no v2, v3 or v4 object and no root
    # older than the migration; and `.parse_note` reads exactly one tag
    # again, so an object this build cannot write is one `#restated`
    # cannot read. **For every tree that exists, `#restated(h) == h`.**
    #
    # ## THAT LEDGER EXPIRED, AND IT EXPIRED BEFORE THIS BRANCH (#525,
    # measured 2026-09-21)
    #
    # The paragraph above is kept because it is the argument, and it is
    # **false as a statement about today's files**. It was true of one
    # moment: migration 21 had just cleared the store, so the newest
    # bump was also the only tag anything was written in. Every bump
    # since has widened the population it says is empty, because none
    # of them clears the store -- the rehash at the end of
    # `Migrate.run` rewrites the **live** tree and leaves every object
    # reachable only from a checkpoint, a retained history root or a
    # fork pin exactly where it was, in the tag it was written in.
    #
    # **#538 shipped that, not #525.** Measured on real bytes with both
    # arms, and with a positive control so the failure is a fact about
    # the tag and not about the fixture:
    #
    #   - a file written by a `burl-note-v5` build, carrying a history
    #     root, opened by a `burl-note-v6` build: `Checkout.revert!` to
    #     that root raises *"is not a burl-note-v6 object (tag
    #     burl-note-v5)"*. That is master today, v1.53.0.
    #   - the same file opened by the build that wrote it: the revert
    #     succeeds and restores the old title. The control.
    #   - a `burl-note-v6` file under this branch's v7: raises the same
    #     way, one tag along.
    #
    # So `#restated` cannot read the objects it exists to restate, and
    # has not been able to since the first bump after #542. **The
    # method is not broken; rule 4 took its subject away** -- it can
    # only restate what a parser will read, and the parser reads one
    # tag.
    #
    # **How reachable it is, corrected -- the first answer here was
    # wrong and is stated rather than quietly replaced.** This
    # paragraph said "nothing calls it: not the UI, not the CLI, not
    # the MCP", and concluded a correctness debt with no reachable
    # surface. **`play.cr:100` calls `db.revert_to!`**, which is the
    # by-hand playground verb and is run by people here. The claim was
    # false when typed, and it was false for a reason worth copying
    # down: the grep behind it was scoped to `backend/src` and
    # `ui/src`, and `play.cr` sits at the repo root, so the instrument
    # could not have found it however many times it was run. A
    # universal claim is only as wide as the paths it searched.
    #
    # What stands: this is not on a release note because no shipped
    # surface reaches it -- the UI and the CLI genuinely have no revert
    # verb, checked again -- and it is a defect on the day #153's verb
    # gets one. What does not stand is "nothing calls it".
    #
    # It is filed rather than fixed here, because the ways out -- clear
    # the store on every bump, re-admit older tags to `.parse_note`,
    # accept that a pre-upgrade target is unrevertable, or dispatch a
    # reader on the tag actually found -- are a decision about rule 4
    # rather than about guidance.
    #
    # **Filed as #565 and INITIALLY ruled, 2026-09-21 -- then REOPENED
    # the same day. The reopening is three paragraphs down and it is
    # the live state; this paragraph is the answer that was superseded.**
    # The ruling as it stood that morning: Paul
    # chose to accept that a pre-upgrade target stays unrevertable and
    # to say so where #153's verb will be written. Rejected: clearing
    # the object store on every bump (his history dropped a second time
    # in a week, for a problem with no reachable surface); re-admitting
    # older tags to `.parse_note` (the exact failure rule 4 exists to
    # prevent); and a version-dispatched parser choosing a reader by
    # the tag found -- rejected on its failure mode rather than its
    # cost, since a reader per retired tag **rots silently**: nothing
    # here exercises a v5 reader once no v5 file exists.
    #
    # **AND REOPENED THE SAME DAY.** That ruling rested on "no reachable
    # surface", which is the claim corrected above -- `play.cr:100` was
    # always a caller. With a real caller in view the version-dispatched
    # parser became the live candidate, and #565 is open again rather
    # than closed as documentation. **Read the ticket, not this
    # paragraph, for what was finally decided**: this file's job is to
    # say that the invariant three paragraphs up is false and why, and
    # that is true under every option on the table.
    #
    # One phrasing to avoid, because it circulated and reads as a fix:
    # clearing the object store does make the invariant true again, and
    # it does so **by emptiness**. It does not repair a revert to a
    # pre-bump root; it deletes the root being reverted to.
    #
    # So whoever wires `Database#revert_to!` to a surface inherits this
    # constraint rather than discovers it. That is what #565 is for.
    #
    # It is kept rather than deleted, and the reason is not sentiment:
    # `revert!`'s equality is the thing that cannot survive a tag bump
    # and this is the repair for it. The paragraph here used to say the
    # next bump "may not come with a rebuild-and-drop"; two of them now
    # have not, so that is no longer a forecast. Deleting the method
    # would mean rediscovering #479 the hard way on the day rule 4 is
    # revisited.
    #
    # **What is NOT written is an example asserting the non-identity
    # arm.** One could only be built by planting bytes no reader
    # accepts, so it would be asserting the refusal -- which
    # `merkle_spec`'s "refuses every superseded note tag, v6 included"
    # does directly. An assertion that cannot fail is not written here;
    # it is ledgered, with its reason, in this paragraph.
    # `history_spec` carries the same note where #479's example stood.
    #
    # ## Cost
    #
    # One pass over the target tree's objects, parsing each. That is the
    # same order of work `#rebuild!` already does, so `revert!` calls it
    # **only after** the cheap `rebuilt == target` comparison has already
    # failed -- an ordinary revert pays nothing, and the one that pays
    # was about to raise anyway.
    def restated(hash : String) : String
      case kind = object_kind(hash)
      when "root"
        # The settings field rides along (ADR-0040 §5): a `burl-tree-v2`
        # root names its pins, and restating it without them would spell
        # a *different* forest -- one with no pins -- so a stale v2 target
        # with pins would fail here on a comparison, exactly the shape
        # this method exists to remove. A v1 root has no field and reads
        # as nil, which is what `#rebuild!` spells after
        # `Checkout.restore_settings` cleared the table for it.
        root = root_object(hash)
        settings = root.settings.try { |s| restated(s) }
        kids = root.children.map { |child| restated(child) }
        Blob.of("root", Merkle.serialize_root(kids.size, !settings.nil?),
          Burl::Merkle.root_edges(settings, kids)).hash
      when "settings"
        Blob.of("settings", Merkle.serialize_settings(settings_object(hash).pairs),
          [] of String).hash
      when "note"
        note = note_object(hash)
        row = Row.new(id: 0_i64, parent_id: nil, stable_id: note.stable_id,
          sort_key: note.sort_key, title: note.title, format: note.format,
          extension: note.extension, icon: note.icon, rich_spans: note.rich_spans,
          archived: note.archived, deleted: note.deleted)
        # `id` and `parent_id` are placeholders and cannot leak into the
        # answer: `.serialize_note` excludes every rowid by design, and
        # takes the parent's *stable* id as its own argument. See its
        # header for why.
        # The attachments come from the *parsed object* rather than
        # from the rows, because this restates what an object says
        # rather than what the file now holds -- see the method header.
        blocks = note.blocks.map { |block| restated(block) }
        kids = note.children.map { |child| restated(child) }
        # #525. Restated rather than passed through for the settings
        # field's reason one level up: a stale guidance object under a
        # stale note would otherwise make the note restate to bytes
        # naming an object nobody would rebuild.
        guidance = note.guidance.try { |hash_of| restated(hash_of) }
        annotations = note.annotations.try { |hash_of| restated(hash_of) }
        Blob.of("note",
          Merkle.serialize_note(row, note.parent_stable_id, blocks.size, kids.size,
            note.attached, !guidance.nil?, !annotations.nil?),
          Merkle.note_edges(guidance, annotations, blocks, kids)).hash
      when "guidance"
        restated_blocks = guidance_object(hash).blocks.map { |block| restated(block) }
        Blob.of("guidance",
          Merkle.serialize_guidance(restated_blocks.size),
          restated_blocks).hash
      when "annotations"
        members = annotations_object(hash).members.map { |member| restated(member) }
        Blob.of("annotations", Merkle.serialize_annotations(members.size), members).hash
      when "annotation"
        a = annotation_object(hash)
        Blob.of("annotation",
          Merkle.serialize_annotation(a.stable_id, a.line_stable_id, a.author, a.at,
            a.line_text, a.text, a.removed, a.removed_seq, a.removed_at), [] of String).hash
      when "block"
        block = block_object(hash)
        Blob.of("block",
          Merkle.serialize_block(block.stable_id, block.text, block.rich_spans),
          [] of String).hash
      when Nil
        raise Error.new("no object #{hash}")
      else
        raise Error.new("#{hash} is a #{kind} object, which has no tree to restate")
      end
    end

    # The live tree's root hash, computed and stored if it has never been.
    def root_hash : String
      stored_root_hash || update_root!
    end

    # The live root as recorded, without computing one. Nil for a database
    # nothing has hashed yet.
    def stored_root_hash : String?
      root_hash_named(LIVE_ROOT)
    end

    def root_hash_named(name : String) : String?
      Burl::Merkle.settle(@db) if name == LIVE_ROOT
      Merkle.hex?(@db.query_one?("SELECT hash FROM merkle_roots WHERE name = :name", name, as: Bytes?))
    end

    # `on` so a caller can ask this *inside* a read it has already
    # opened, rather than against whatever the pool hands out next
    # (ticket #355). `burl-mcp`'s `#note_snapshot` pairs a note with this
    # hash and `#read_result` is where that pair reaches a caller as a
    # body beside a hash, and two reads on two connections are two
    # revisions: a peer landing between them hands back a hash naming a
    # version the body does not have, which a later merge then takes as
    # its base and so treats that peer's lines as already known.
    # Defaulting to `@db` leaves every existing caller exactly as it was.
    def hash_of(note_id : Int64, on : Session = @db) : String?
      Burl::Merkle.settle(on, note_id)
      stored_note_hash(note_id, on)
    end

    def object_count : Int64
      @db.scalar("SELECT COUNT(*) FROM objects").as(Int64)
    end

    # ------------------------------------------------------------------
    # One tree update a write (BATCH-TREE)
    # ------------------------------------------------------------------

    # What one write window has changed and not yet hashed. It belongs to
    # the window's **connection**, not to a `Merkle`: other writers make
    # their own over the same connection, and one that could not see the
    # marks would publish a tree that never stood.
    #
    # A savepoint inside the window would break this: rolling back to it
    # takes a hash back and leaves its mark settled. So no savepoint may
    # be opened while marks are open on this connection: layering rule 10
    # names every place that opens one.
    private class Deferred
      # Notes whose stored hash may be behind, each with every note above
      # it at the time it was marked.
      getter stale = Set(Int64).new
      # Every note that was ever in `#stale`, which settling does not empty.
      getter changed = Set(Int64).new
      getter moved = Set(Int64).new
      property? root_stale = false
      # A root was published for a read, and the checkpoint is still owed.
      property? checkpoint_owed = false
      # The live root as the window found it.
      getter before : String?

      def initialize(@before : String?)
      end
    end

    @@deferred = {} of UInt64 => Deferred
    @@deferred_lock = Mutex.new

    protected def self.deferred_on(session) : Deferred?
      return unless session.is_a?(DB::Connection)
      @@deferred_lock.synchronize { @@deferred[session.object_id]? }
    end

    # Runs the block, a write on `conn`, with `#touch!` only marking what
    # it is told of. The marked notes are hashed once each, deepest first,
    # and one root and one checkpoint follow, before the caller commits. A
    # block that raises leaves the marks to be dropped with its rows. Joins
    # a scope already open on `conn`.
    def deferring(conn : DB::Connection, &)
      return yield if Burl::Merkle.deferred_on(conn)
      work = Deferred.new(on_connection(conn) { stored_root_hash })
      @@deferred_lock.synchronize { @@deferred[conn.object_id] = work }
      begin
        result = yield
        on_connection(conn) { settle_tree(work, checkpoint: true) }
        result
      ensure
        @@deferred_lock.synchronize { @@deferred.delete(conn.object_id) }
      end
    end

    # **Every read of a stored hash asks this first**, on the session it
    # reads with. It does nothing outside a `#deferring` window. With a
    # note, that note and whatever is marked under it are hashed; without,
    # the whole tree.
    def self.settle(session, note_id : Int64? = nil) : Nil
      work = deferred_on(session) || return
      new(session.as(DB::Connection)).bring_up_to_date(work, note_id)
    end

    # `.settle` for each of `note_ids` and every note above it, and not for
    # the root: a reader of one chain does not pay for the whole tree.
    def self.settle_up(session, note_ids : Array(Int64)) : Nil
      work = deferred_on(session) || return
      new(session.as(DB::Connection)).bring_chains_up_to_date(work, note_ids)
    end

    protected def bring_chains_up_to_date(work : Deferred, note_ids : Array(Int64)) : Nil
      note_ids.each do |note_id|
        top = note_id
        while above = parent_id_of(top)
          top = above
        end
        settle_note(work, top)
      end
    end

    protected def bring_up_to_date(work : Deferred, note_id : Int64?) : Nil
      note_id ? settle_note(work, note_id) : settle_tree(work, checkpoint: false)
    end

    # A note's object names its children's stored hashes, so theirs come
    # first. Its own ancestors stay marked.
    private def settle_note(work : Deferred, note_id : Int64) : Nil
      return unless work.stale.delete(note_id)
      return unless note_row(note_id)
      child_ids(note_id).each { |child_id| settle_note(work, child_id) }
      recompute_now!(note_id)
    end

    private def settle_tree(work : Deferred, checkpoint : Bool) : Nil
      unless work.stale.empty?
        # Depths as the tree stands now, not as it stood at the mark.
        depths = {} of Int64 => Int32
        work.stale.each { |note_id| depth_of(note_id, depths) }
        work.stale.clear
        standing = depths.to_a.reject { |(_, depth)| depth < 0 }
        standing.sort_by! { |(_, depth)| -depth }
        standing.each { |(note_id, _)| recompute_now!(note_id) }
      end
      if work.root_stale?
        # Cleared first: publishing reads the root it has just written.
        work.root_stale = false
        publish_root!(checkpoint)
        work.checkpoint_owed = !checkpoint
      elsif checkpoint && work.checkpoint_owed?
        stored_root_hash.try { |hash| checkpoint!(hash) }
        work.checkpoint_owed = false
      end
    end

    # -1 for a note that is gone. Records every note on the way up.
    private def depth_of(note_id : Int64, depths : Hash(Int64, Int32)) : Int32
      depths[note_id]? || begin
        parents = @db.query_all("SELECT parent_id FROM notes WHERE id = ?", note_id, as: Int64?)
        depth = if parents.empty?
                  -1
                elsif parent_id = parents.first
                  depth_of(parent_id, depths) + 1
                else
                  0
                end
        depths[note_id] = depth
      end
    end

    private def mark(work : Deferred, note_id : Int64?) : Nil
      current = note_id
      while current
        work.stale << current
        work.changed << current
        current = parent_id_of(current)
      end
      work.root_stale = true
    end

    # Says that `note_id` changed its place, for `#retain_delete!`.
    def moved!(note_id : Int64) : Nil
      Burl::Merkle.deferred_on(@db).try(&.moved.add(note_id))
    end

    # The history point a delete of `note_id` leaves. In a `#deferring`
    # window it names the tree from before the write, unless the write has
    # already changed the note or what is under it, or moved it or a note
    # above it: then it names the tree as it stands, so that a restore
    # gives back what stood there.
    def retain_delete!(note_id : Int64, reason : String) : String
      work = Burl::Merkle.deferred_on(@db)
      return retain!(reason) unless work
      before = work.before
      return retain!(reason) if before.nil? || work.changed.includes?(note_id)
      current = note_id.as(Int64?)
      while current
        return retain!(reason) if work.moved.includes?(current)
        current = parent_id_of(current)
      end
      retain!(reason, before)
    end

    # ------------------------------------------------------------------
    # Maintaining the tree
    # ------------------------------------------------------------------

    # Rehash `note_id` and every ancestor of it, then the root. **This is
    # the whole write-path invariant**: every mutation in `Burl::Notes`
    # ends in one of these, and nothing else has to remember anything.
    #
    # `nil` means "only the root moved", which is what a deleted or moved
    # *root* note leaves behind — `Notes#delete` touches the deleted
    # note's parent, and for a root note there is not one.
    #
    # O(depth) rehashes, each reading its own children's stored hashes,
    # and **one commit** for all of them -- see `#transactional`, which is
    # not tidiness but the difference between 2 ms and 120 ms per edit on
    # a deep note (`backend/db/merkle_perf_bench.cr` measures both).
    def touch!(note_id : Int64?) : Nil
      if work = Burl::Merkle.deferred_on(@db)
        return mark(work, note_id)
      end

      transactional do
        current = note_id
        while current
          recompute_now!(current)
          current = parent_id_of(current)
        end
        publish_root!
        nil
      end
    end

    # One transaction around a whole path rehash, on **one** connection.
    #
    # Two separate reasons, and each alone would be enough. The first is
    # cost: every level of the ascent writes an object, and each `#exec`
    # outside a transaction is its own commit, which in WAL mode is its
    # own fsync. Measured before this existed, a `set_body` on a note 32
    # deep took 123 ms, against 19 ms at depth 1 -- a per-fsync cost
    # masquerading as an algorithmic one. The second is atomicity: a
    # half-ascended path is a tree whose upper nodes describe a subtree
    # they no longer contain, and a crash in the middle of one would leave
    # exactly that.
    #
    # Everything inside runs through `tx.connection`, not `@db`, for the
    # reason `Notes#sync_links!` documents: `@db` would check out a
    # *second* pooled connection, which is not in this transaction and,
    # for a `Database.in_memory` (pool pinned to one connection), would
    # not succeed at all.
    #
    # When `@db` is already a bare connection the caller owns the
    # transaction -- `Burl::Migrate` runs the whole rebuild inside its own
    # `BEGIN IMMEDIATE` -- and this steps aside rather than nesting a
    # savepoint inside it for nothing.
    # `Burl::WriteTransaction` rather than `session.transaction` since
    # #315, and this is the site that proved why. A rehash *reads* -- the
    # note row, its blocks, its children's stored hashes -- and only then
    # writes, which under crystal-db's `DEFERRED` `BEGIN` is the exact
    # shape SQLite refuses with `SQLITE_BUSY_SNAPSHOT`: immediately, and
    # without consulting `busy_timeout`, because the snapshot those reads
    # established is already behind. Driving four `burl-mcp` peers at one
    # note, every single `database is locked` the run produced came out
    # of this method -- hundreds of them inside a few seconds, rather
    # than anybody waiting the five they were configured to wait.
    # `BEGIN IMMEDIATE` takes the write lock before the first read, and
    # the busy handler *does* apply to taking it.
    #
    # Generic in its return type since #322, which put the rest of this
    # class's writers through it: `#pin!` and `#unpin!` answer `Nil`,
    # `#gc!` and the two prune methods answer `Int64`, and only the
    # rehash answers a hash. Nothing else about it changed.
    #
    # **It is reentrant, and that is what makes it usable per-method.**
    # The first line is the same "a bare connection means somebody else
    # owns the transaction" step `WriteTransaction.open` takes, so
    # `#recompute!` opening a window of its own costs nothing when
    # `#touch!` has already opened the one it is running in.
    private def transactional(&block : -> T) : T forall T
      session = @db
      return block.call unless session.is_a?(DB::Database)
      WriteTransaction.open(session) do |conn|
        @db = conn
        begin
          block.call
        ensure
          @db = session
        end
      end
    end

    # Run `block` with this handle's writes going to `conn`, so a caller
    # that already holds a window can put a `merkle_roots` change inside
    # it (ticket #347).
    #
    # `#transactional` above is reentrant *within this class*: it swaps
    # `@db` for the connection, so anything it calls is already inside
    # the window. It has no way to be reentrant across classes, because
    # `Database` holds its own `DB::Database` and `@merkle` holds a
    # second reference to the same one -- so `Database#forget_copy!`
    # calling `#unpin!` from inside a window means `#transactional` sees
    # a `DB::Database`, decides nobody owns a transaction, and asks the
    # pool for a connection.
    #
    # **That is not merely wasteful, it cannot succeed** -- and the way
    # it fails is worth knowing, because it was measured after a first
    # guess at it turned out to be wrong. The pool hands over a *second*
    # connection quite happily (`Database.open`'s connection string sets
    # no `max_pool_size`; the one that does is `.in_memory`, where this
    # would instead be a `DB::PoolTimeout` after `checkout_timeout=0.5`).
    # The nested `BEGIN IMMEDIATE` then asks for the write lock the outer
    # window is holding, on the same file, in the same process. Nothing
    # can release it, because the fiber that holds it is the one waiting.
    #
    # So it blocks for the full `busy_timeout` -- five seconds
    # (`Database::BUSY_TIMEOUT_MS`) -- and raises `Burl::WriteRefused`
    # with `database is locked`. A message that names another program,
    # when the other program is you. Through burl-ui's footer that
    # surfaces as `could not <verb> - another program is writing`, which
    # is a sentence nobody would ever debug back to a nested window.
    # `backend/spec/write_audit_spec.cr` drives it, so the shape is
    # asserted rather than described.
    #
    # This is the narrow way out: not another transaction, just the same
    # `@db` swap `#transactional` does, with the connection supplied from
    # outside instead of checked out here. It opens nothing, so it can
    # only ever be called by somebody who already has a window -- which
    # is why it takes a `DB::Connection` and not a `Session`.
    def on_connection(conn : DB::Connection, &)
      session = @db
      @db = conn
      begin
        yield
      ensure
        @db = session
      end
    end

    # Rehash exactly one note from its row plus its children's *stored*
    # hashes, and record the result. Does not walk up — `#touch!` is what
    # does that, and keeping the two apart is what makes the ascent
    # obviously O(depth).
    #
    # Public, so it is also an entry point somebody can reach with no
    # window open -- `Checkout` and the specs both do. Hence the split
    # since #322: the wrapper opens one, `#recompute_now!` is the body
    # every in-window caller (`#touch!`, `#ensure_hash`) uses directly.
    # `#transactional` is reentrant, so the split is for legibility
    # rather than for correctness.
    def recompute!(note_id : Int64) : String
      Burl::Merkle.settle(@db, note_id)
      transactional { recompute_now!(note_id) }
    end

    private def recompute_now!(note_id : Int64) : String
      row = note_row(note_id) || raise Error.new("no note #{note_id} to hash")
      # Every child id is read into an array before anything is written.
      # `Database.in_memory` pins its pool to one connection, so a write
      # issued while a result set from the same session is still open
      # would deadlock rather than misbehave visibly.
      block_blobs = blocks_of(note_id).map { |block| Merkle.block_blob(block) }
      children = child_ids(note_id).map { |child_id| ensure_hash(child_id) }
      block_hashes = block_blobs.map(&.hash)
      # Stored before the note that names them, so the store never holds a
      # note object whose blocks are not there yet -- the same
      # child-before-parent discipline `#compute` builds its `blobs` array
      # in, for the same reason.
      store_leaves(block_blobs)
      # #525. Its own leaves first, then the object naming them, then
      # the note naming that -- the same child-before-parent discipline
      # one level deeper.
      guidance = guidance_blob(note_id)
      if guidance
        store_leaves(guidance[1])
        store(guidance[0])
        keep_true!(guidance[0], guidance[1])
      end
      guidance_hash = guidance.try(&.[0].hash)
      # ADR-0052, the same discipline again: leaves, then the object.
      annotations = Merkle.annotations_blob(annotation_rows_of(row.stable_id))
      if annotations
        store_leaves(annotations[1])
        store(annotations[0])
      end
      annotations_hash = annotations.try(&.[0].hash)
      text = Merkle.serialize_note(row, parent_stable_id_of(row.parent_id),
        block_hashes.size, children.size, attached_of(note_id), !guidance_hash.nil?,
        !annotations_hash.nil?)
      # `object_edges` gets one flat ordered list: the guidance object
      # if there is one, then blocks, then child notes. GC only asks
      # what is reachable, and a block object that no edge named would
      # be collected out from under the note that hashes it -- and since
      # v5 that list is the ONLY copy, which is why the body above
      # carries the marker and the two counts that partition it.
      #
      # **Guidance first, matching `#root_edges`.** The list is flat and
      # carries no kind of its own, so the partition a reader needs is
      # the body's -- a `+` guidance marker means edge 0 is the guidance
      # object, and the counted block and child lists say where the rest
      # divide. That is the rule `.parse_root_object` has followed since
      # ADR-0040, one level up.
      edges = Merkle.note_edges(guidance_hash, annotations_hash, block_hashes, children)
      # The version this one replaces, still in `note_hashes` until the
      # statement below: the base a delta is written against (ADR-0063).
      replaced = @db.query_one?("SELECT hash FROM note_hashes WHERE note_id = ?", note_id, as: Bytes)
      hash = store(Blob.of("note", text, edges), replaced.try { |b| Merkle.hex(b) })
      @db.exec(<<-SQL, note_id, Merkle.bin(hash))
        INSERT INTO note_hashes (note_id, hash) VALUES (:note_id, :hash)
        ON CONFLICT(note_id) DO UPDATE SET hash = excluded.hash
        SQL
      hash
    end

    # Recompute the forest root from the top-level notes' stored hashes
    # and publish it as `'live'`.
    def update_root! : String
      if work = Burl::Merkle.deferred_on(@db)
        work.root_stale = true
        settle_tree(work, checkpoint: false)
        return stored_root_hash.not_nil!
      end
      transactional { publish_root! }
    end

    private def publish_root!(checkpoint : Bool = true) : String
      children = child_ids(nil).map { |child_id| ensure_hash(child_id) }
      settings = settings_blob
      store(settings) if settings
      text = Burl::Merkle.serialize_root(children.size, !settings.nil?)
      hash = store(Blob.of("root", text, Burl::Merkle.root_edges(settings.try(&.hash), children)))
      @db.exec(PUBLISH_LIVE_SQL, LIVE_ROOT, Burl::Merkle.bin(hash))
      # ADR-0026's proposed fourth kind (ticket #195): every save that
      # moves the live root also names a `'checkpoint'` for it, so a
      # `cp`'d file that only ever gets edited afterward -- never deleted
      # from, never copied out again -- still has something new for
      # `Import.discover_base` to find on both sides. Both call sites of
      # `#publish_root!` (`#touch!`, on every note edit, and
      # `#update_root!`) get this for free: there is exactly one place
      # the live root is written, and this is it.
      checkpoint!(hash) if checkpoint
      hash
    end

    # A new checkpoint's name: `checkpoint:`, 16 hex digits of the
    # wall-clock time in nanoseconds, then 16 random hex digits, 32 in all
    # as the random names before it were. Every reader that orders
    # checkpoints says `created_at DESC, name DESC`, and `created_at` has
    # millisecond precision, so within one millisecond the name decides;
    # a random name made that a coin toss (seen_spec's dense pass, 13 of
    # 40 with the tie forced). A time-ordered name makes the newest win,
    # and because the name travels with the row, two copies holding the
    # same rows still keep the same survivor, which a rowid would not
    # give: each copy's rowids follow its own import order. Paul,
    # 2026-11-19: "Time-ordered names" (plan 281). Not UUIDv7: Crystal's
    # v7 is random below the millisecond, the very tie this is for.
    #
    # The stamp only goes up within a process, so two names made in one
    # nanosecond, or across a clock step back, still order as made. Rows
    # written before this keep their random names; they only meet a new
    # one in a tie if an older burl and this one wrote the same file in
    # the same millisecond.
    @@checkpoint_stamp = 0_i64
    @@checkpoint_stamp_lock = Mutex.new

    def self.checkpoint_name(now : Time = Time.utc) : String
      ns = now.to_unix * 1_000_000_000_i64 + now.nanosecond
      stamp = @@checkpoint_stamp_lock.synchronize do
        @@checkpoint_stamp = {ns, @@checkpoint_stamp + 1}.max
      end
      "checkpoint:#{stamp.to_s(16).rjust(16, '0')}#{Random::Secure.hex(8)}"
    end

    # Name `hash` as a checkpoint, unless it is identical to the most
    # recently named checkpoint's hash -- a run of no-op saves, or
    # autosave ticks with nothing changed, must not grow this table.
    # `#publish_root!` is the only caller, immediately after it writes
    # `hash` as `'live'`.
    #
    # Opaque name, `created_at` the human-readable half, for the same
    # reason `#retain!`'s comment gives. The name is `Merkle.checkpoint_name`,
    # which orders by when it was made.
    private def checkpoint!(hash : String) : Nil
      latest = Merkle.hex?(@db.query_one?(<<-SQL, as: Bytes?))
        SELECT hash FROM merkle_roots WHERE kind = 'checkpoint'
        ORDER BY created_at DESC, name DESC LIMIT 1
        SQL
      return if latest == hash
      name = Merkle.checkpoint_name
      @db.exec(<<-SQL, name, Merkle.bin(hash))
        INSERT INTO merkle_roots (name, hash, kind) VALUES (:name, :hash, 'checkpoint')
        SQL
    end

    # Pin the current tree under `name`, so garbage collection keeps every
    # object it reaches. This is how a sync peer records a fork point and
    # how history is kept at all: an object nothing names is garbage by
    # definition.
    #
    # `kind = 'pin'` (ADR-0026): a fork point somebody will *retire* when
    # the apply that uses it advances -- as against `#retain!` below,
    # whose rows are pruned by policy instead. GC treats both identically.
    #
    # `reason`, when given, is written to the row's `reason` column: why
    # this root is held. Only a fork made for a serve request sets one
    # today (`Fork::SERVED_REASON`, plan 1507 DROID-PULL), and that is how
    # `Fork.retire!` tells such a fork from one a person made. No list a
    # person sees shows `reason` for a pin: Serve's /roots and the CLI's
    # `roots` print name, hash, kind and time.
    # A later pin of the same name with no reason keeps the one already
    # there, so no re-pin can turn a served fork into one `retire!`
    # refuses. (A checkout moves `fork:<copy_id>` with an UPDATE of `hash`
    # alone, checkout.cr, so it keeps the reason by itself.)
    def pin!(name : String, hash : String = root_hash, reason : String? = nil) : Nil
      raise Error.new("cannot pin over the live root") if name == LIVE_ROOT
      transactional do
        @db.exec(<<-SQL, name, Merkle.bin(hash), reason)
          INSERT INTO merkle_roots (name, hash, kind, reason) VALUES (:name, :hash, 'pin', :reason)
          ON CONFLICT(name) DO UPDATE
            SET hash = excluded.hash,
                reason = coalesce(excluded.reason, merkle_roots.reason),
                created_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now'),
                -- the next rowid too: see PUBLISH_LIVE_SQL
                rowid = (SELECT max(rowid) FROM merkle_roots) + 1
          SQL
      end
    end

    # `#pin!`, dated after every other root here, whatever the clock says: a
    # clock put back must not make the newest pin look older than those before
    # it (`Meetings`, plan 2622).
    def pin_newest!(name : String, hash : String, reason : String? = nil) : Nil
      transactional do
        pin!(name, hash, reason)
        @db.exec(<<-SQL, name, name) # rule:pinnewest
          UPDATE merkle_roots SET created_at = max(created_at,
            coalesce((SELECT strftime('%Y-%m-%dT%H:%M:%fZ', max(created_at), '+0.001 seconds') FROM merkle_roots WHERE name <> ?), ''))
          WHERE name = ?
          SQL
      end
    end

    def unpin!(name : String) : Nil
      raise Error.new("cannot unpin the live root") if name == LIVE_ROOT
      transactional { @db.exec("DELETE FROM merkle_roots WHERE name = :name", name) }
    end

    # Name the tree at `hash` (the live tree, by default) as a retention
    # snapshot, and return the name (ticket #153, ADR-0026).
    #
    # This is the whole of history capture: the objects are already in
    # the store -- every `#touch!` wrote them -- and what a destructive
    # operation is about to orphan stays reachable exactly as long as a
    # row here names it. Callers are the destructive operations
    # themselves (`Notes#delete`, `Checkout.revert!`, and eventually
    # #149's import apply), each *before* it writes anything.
    #
    # The name is opaque on purpose; `created_at` is the human-readable
    # half and lives outside the hash for the same reason
    # `serialize_note` excludes wall clocks. `reason` is annotation for a
    # future browse surface, never an identifier.
    #
    # ## Why this one has a write window and its neighbours here do not
    #
    # `Notes#delete` (ticket #317). #317's fix is that every mutator on
    # `Blocks` and `Notes` raises `Burl::WriteRefused` under contention
    # rather than a bare `SQLite3::Exception`, and this is the *first*
    # write a delete performs -- so a delete the other writer turned away
    # was turned away here, two classes below the one the caller was
    # talking to, as an untyped SQLite error that left a statement active
    # on the pooled connection (#316, #319). Measured: the delete row of
    # `concurrency_spec.cr`'s mutator table was the only one that failed,
    # with `Merkle#retain!` at the top of the trace.
    #
    # It is also the write in this class that most resembles #317's own
    # description of the bug: the default `hash` is a *read* of the live
    # root, and the row minted from it names a tree. A peer touching a
    # note in between moves that root, so the snapshot names the tree as
    # of an instant just before this call rather than at it -- which is
    # still an honest answer to "what was here before the delete". So the
    # window is for the refusal's sake, not a correctness fix.
    #
    # The other bare `@db.exec` writes in this file are unchanged and are
    # their own piece of work, filed alongside #317.
    def retain!(reason : String? = nil, hash : String = root_hash) : String
      name = "history:#{UUID.random.hexstring}"
      WriteTransaction.open(@db) do |conn|
        conn.exec(<<-SQL, name, Merkle.bin(hash), reason)
          INSERT INTO merkle_roots (name, hash, kind, reason)
          VALUES (:name, :hash, 'history', :reason)
          SQL
      end
      name
    end

    # Drop retention snapshots past policy: keep the newest `keep`, and
    # nothing older than `max_age_days`. Returns how many rows went.
    #
    # It also thins the note log in the same window (ADR-0067, HV1:
    # `NoteLog.thin!`), clearing versions rather than dropping rows, so
    # the `#gc!` after it frees what only those versions kept. `now` and
    # `location` are the thinning's clock and calendar, for a spec;
    # production leaves them as this instant and the zone the machine is
    # in now, read again on every run (`Time::Location.local` is read once
    # per process).
    #
    # Of `merkle_roots`, only `kind = 'history'` is ever touched -- the
    # live root and sync pins have owners with their own retirement
    # rules. Dropping a row frees nothing by itself; it makes objects
    # *collectable*, and `Database#compact!` calls this immediately
    # before `#gc!` so the two compose the same way `gc!` and `VACUUM` do.
    def prune_history!(keep : Int32, max_age_days : Int32, now : Time = Time.utc,
                       location : Time::Location = Time::Location.load_local) : Int64
      transactional do
        NoteLog.thin!(@db, now, location)
        @db.exec(<<-SQL, max_age_days, keep).rows_affected
        DELETE FROM merkle_roots
        WHERE kind = 'history'
          AND (created_at < strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-' || :days || ' days')
               OR name NOT IN (SELECT name FROM merkle_roots
                               WHERE kind = 'history'
                               ORDER BY created_at DESC, name DESC
                               LIMIT :keep))
        SQL
      end
    end

    # Thin `kind = 'checkpoint'` rows into three tiers instead of
    # expiring them outright (ADR-0026's proposed fourth kind, ticket
    # #195): every checkpoint younger than `dense_hours`, unthinned; past
    # that, one survivor per calendar day for `daily_keep_days`; past
    # that, one survivor per calendar month for `monthly_keep_days`;
    # anything older than all three is dropped outright. Returns how
    # many rows went in total, matching `#prune_history!`'s convention.
    #
    # **Collapse, not drop, for the first two tiers** -- the property
    # that makes this different from `#prune_history!`. A checkpoint's
    # rows are fungible within a closed bucket (any one of a day's saves
    # is as good a merge base as any other), so each pass keeps the
    # *newest* survivor in every bucket that has fully closed rather than
    # deleting by count or age alone. Two independently-thinning
    # databases that inherited byte-identical rows for a bucket before
    # they diverged pick the identical survivor for it, with no
    # coordination -- the whole argument the ADR amendment measures
    # against a real multi-month fixture.
    #
    # **Order is load-bearing.** The daily pass has no upper age bound
    # beyond its own cutoff, so it also thins whatever the monthly pass
    # is about to look at; the monthly pass then collapses those
    # already-daily rows further, one per month; the ceiling drop runs
    # last and only ever removes rows the other two already left
    # standing. Three separate statements rather than one, because each
    # tier's bucket expression (`date(...)` vs. `strftime('%Y-%m', ...)`)
    # and cutoff differ, and folding them into one query would mean
    # partitioning by a bucket that does not describe every row it
    # covers.
    #
    # `now` is the instant every cutoff counts back from, as an SQLite
    # time value; production leaves it as SQLite's own `'now'`. Each
    # cutoff is inclusive (`<=`), so 0 hours means every checkpoint up to
    # this instant, one written in the prune's own millisecond included.
    # It was strict until Paul ruled #381 (plan 281, 2026-11-07: "Fix the
    # rule: < becomes <="). A strict bound kept that checkpoint, and every
    # spec asking for "keep none" passed on a slow disk and failed on a
    # fast one. `#retirable_checkpoints` counts with the same bound.
    #
    # ## The first pass: one per 10 minutes, past an hour (plan 247)
    #
    # Before the dense pass, every checkpoint older than
    # `thin_after_seconds` collapses to the newest in its wall-clock
    # `bucket_seconds` bucket (CHECKPOINTRATE). Every write still names
    # a checkpoint (`#checkpoint!`), so for the first hour every tree is
    # a base a drain can find. On 2026-11-26 the fleet's MCP writes named
    # 588 checkpoints, the 48 h dense window kept them all, and each one
    # kept its whole tree reachable.
    #
    # Why a tier and not a limit at write time (burl-coordinator's
    # ruling, 2026-11-27, after both write-time designs were measured):
    # a file copied with `cp` carries no pin, so a drain of it merges on
    # the newest checkpoint both files hold. Replacing the bucket's row
    # at write time deleted that row, and the drain was refused with
    # `NoCommonRoot`. Keeping the bucket's first write gave the drain an
    # older base, and the drain then put back, with no conflict, a line
    # home had replaced. `checkpoint_rate_spec.cr` shows both. A tier
    # gives a copy drained within the hour the exact base it has today.
    # Past the hour a copy can get an older base, which is what the daily
    # tier already does to a copy older than 48 h.
    #
    # Once a whole day is past the dense window, it keeps what it kept
    # before: the day's newest checkpoint is also the newest of its
    # 10-minute bucket, so it survives this pass, and the dense pass
    # keeps exactly that one either way. Only on the day the dense cutoff
    # is crossing can a different row stand for a while, because this pass
    # may have thinned the day's newest row on the old side of the
    # cutoff. That row was due to go once the rest of the day crossed.
    def prune_checkpoints!(dense_hours : Int32, daily_keep_days : Int32,
                           monthly_keep_days : Int32, now : String = "now",
                           thin_after_seconds : Int32 = CHECKPOINT_THIN_AFTER_SECONDS,
                           bucket_seconds : Int32 = CHECKPOINT_BUCKET_SECONDS) : Int64
      # One window over all four passes, not four: the order below is
      # load-bearing (see above), and a peer landing a checkpoint
      # between the daily and monthly passes would be thinned by
      # neither.
      transactional do
        prune_checkpoints_now!(dense_hours, daily_keep_days, monthly_keep_days, now,
          thin_after_seconds, bucket_seconds)
      end
    end

    # How old a checkpoint gets before the first pass of
    # `#prune_checkpoints!` thins it, and the bucket it is thinned to.
    # One hour is burl-coordinator's starting value, put to Paul on
    # 2026-11-27; if he picks another, only this constant changes.
    CHECKPOINT_THIN_AFTER_SECONDS = 3600
    CHECKPOINT_BUCKET_SECONDS     =  600

    private def prune_checkpoints_now!(dense_hours : Int32, daily_keep_days : Int32,
                                       monthly_keep_days : Int32, now : String,
                                       thin_after_seconds : Int32, bucket_seconds : Int32) : Int64
      dropped = @db.exec(<<-SQL, now, thin_after_seconds, bucket_seconds).rows_affected
        DELETE FROM merkle_roots
        WHERE kind = 'checkpoint'
          AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :thin || ' seconds')
          AND name NOT IN (
            SELECT name FROM (
              SELECT name, ROW_NUMBER() OVER (
                       PARTITION BY CAST(strftime('%s', created_at) AS INTEGER) / :bucket
                       ORDER BY created_at DESC, name DESC) rn
              FROM merkle_roots
              WHERE kind = 'checkpoint'
                AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :thin || ' seconds')
            ) WHERE rn = 1
          )
        SQL
      dropped += @db.exec(<<-SQL, now, dense_hours).rows_affected
        DELETE FROM merkle_roots
        WHERE kind = 'checkpoint'
          AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :hours || ' hours')
          AND name NOT IN (
            SELECT name FROM (
              SELECT name, ROW_NUMBER() OVER (
                       PARTITION BY date(created_at) ORDER BY created_at DESC, name DESC) rn
              FROM merkle_roots
              WHERE kind = 'checkpoint'
                AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :hours || ' hours')
            ) WHERE rn = 1
          )
        SQL
      dropped += @db.exec(<<-SQL, now, daily_keep_days).rows_affected
        DELETE FROM merkle_roots
        WHERE kind = 'checkpoint'
          AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :days || ' days')
          AND name NOT IN (
            SELECT name FROM (
              SELECT name, ROW_NUMBER() OVER (
                       PARTITION BY strftime('%Y-%m', created_at) ORDER BY created_at DESC, name DESC) rn
              FROM merkle_roots
              WHERE kind = 'checkpoint'
                AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :days || ' days')
            ) WHERE rn = 1
          )
        SQL
      dropped += @db.exec(<<-SQL, now, monthly_keep_days).rows_affected
        DELETE FROM merkle_roots
        WHERE kind = 'checkpoint'
          AND created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :days || ' days')
        SQL
      dropped
    end

    # How many `kind = 'checkpoint'` rows `#prune_checkpoints!` would
    # retire if it ran right now -- the gate that makes the tiering
    # actually execute (ticket #446), and a read rather than a write.
    #
    # ## Why a gate of its own, rather than the one that already existed
    #
    # `Database#needs_compaction?` was the only thing standing between a
    # `.burl` and this cascade, and it could never open. It sums the
    # freelist and `#garbage_bytes`; retained checkpoint roots are
    # exactly what keeps their objects *reachable*; so there is no
    # garbage to measure until the pruning that gate guards has already
    # run. Measured on this repo's own 66.6 MB `burl.burl`:
    # `garbage_bytes` 0, reclaimable share 0.0038 against a 0.25
    # threshold -- while a forced `compact!` freed 37.1 MB, 56% of the
    # file. **The gate was measuring the output of an action only it
    # could start**, and the fingerprint was days past the dense window
    # carrying 100-190 roots where policy says one.
    #
    # So this asks the opposite question -- *is there work* rather than
    # *is there already a result* -- and it asks it only about the cheap
    # half. Dropping a name is three small `DELETE`s over a table policy
    # keeps at a few hundred rows; it is `#gc!` and the `VACUUM` after it
    # that are worth a byte threshold, and those keep the one they have.
    # Pruning first is what makes that threshold *honest*: the objects
    # the retired roots were holding become garbage, `#garbage_bytes`
    # finally counts them, and `#needs_compaction?` opens on its own
    # terms and for its own reasons.
    #
    # ## Why this is exact
    #
    # It runs the four passes of `#prune_checkpoints_now!` as a chain of
    # `WITH` steps, with the same predicates and orders, each over what
    # the step before it left, and counts what the last step left. Until
    # plan 247 it was one count per pass, which was exact because each
    # pass saw whole buckets of the one before it. The 10-minute pass
    # broke that: one of its buckets can straddle the dense cutoff, and
    # its survivor can then sit on the other side of that cutoff from the
    # rows it replaced. Simulating does not need the argument. It reads a
    # table the policy keeps at a few hundred rows, about one per write
    # inside the hour.
    #
    # `now` is the instant the cutoffs count back from, as it is for
    # `#prune_checkpoints!`, with the same inclusive bound; production
    # leaves it as SQLite's own `'now'`. A spec pins it to put a checkpoint
    # exactly on a cutoff.
    def retirable_checkpoints(dense_hours : Int32, daily_keep_days : Int32,
                              monthly_keep_days : Int32, now : String = "now",
                              thin_after_seconds : Int32 = CHECKPOINT_THIN_AFTER_SECONDS,
                              bucket_seconds : Int32 = CHECKPOINT_BUCKET_SECONDS) : Int64
      # A `.burl` older than the schema that introduced `merkle_roots`
      # has no checkpoints to tier, and `Database#save` is one of the
      # things that runs *before* `Migrate.run` has given it the table --
      # `merkle_spec.cr`'s "gives a v1 .burl its first tree" is that
      # sequence exactly. Asked rather than rescued, because the only
      # error worth swallowing here is this one and a `rescue` could not
      # tell it from a broken query.
      return 0_i64 if @db.scalar(
                        "SELECT COUNT(*) FROM sqlite_master " \
                        "WHERE type = 'table' AND name = 'merkle_roots'"
                      ).as(Int64).zero?
      # Bound in order of first use: SQLite numbers a named parameter
      # where it first appears, and the arguments bind by that number.
      args = {now, thin_after_seconds, bucket_seconds, dense_hours, daily_keep_days, monthly_keep_days}
      @db.query_one(<<-SQL, *args, as: Int64)
        WITH
          c AS (SELECT name, created_at FROM merkle_roots WHERE kind = 'checkpoint'),
          s1 AS (
            SELECT name, created_at FROM c
            WHERE created_at > strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :thin || ' seconds')
               OR name IN (SELECT name FROM (
                    SELECT name, ROW_NUMBER() OVER (
                             PARTITION BY CAST(strftime('%s', created_at) AS INTEGER) / :bucket
                             ORDER BY created_at DESC, name DESC) rn
                    FROM c
                    WHERE created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :thin || ' seconds')
                  ) WHERE rn = 1)),
          s2 AS (
            SELECT name, created_at FROM s1
            WHERE created_at > strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :hours || ' hours')
               OR name IN (SELECT name FROM (
                    SELECT name, ROW_NUMBER() OVER (
                             PARTITION BY date(created_at) ORDER BY created_at DESC, name DESC) rn
                    FROM s1
                    WHERE created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :hours || ' hours')
                  ) WHERE rn = 1)),
          s3 AS (
            SELECT name, created_at FROM s2
            WHERE created_at > strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :days || ' days')
               OR name IN (SELECT name FROM (
                    SELECT name, ROW_NUMBER() OVER (
                             PARTITION BY strftime('%Y-%m', created_at) ORDER BY created_at DESC, name DESC) rn
                    FROM s2
                    WHERE created_at <= strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :days || ' days')
                  ) WHERE rn = 1)),
          s4 AS (
            SELECT name FROM s3
            WHERE created_at > strftime('%Y-%m-%dT%H:%M:%fZ', :now, '-' || :ceiling || ' days'))
        SELECT (SELECT COUNT(*) FROM c) - (SELECT COUNT(*) FROM s4)
        SQL
    end

    # A discovered source's consumed record, aged out (ticket #392, and
    # Paul's decision of 2026-09-08 -- "advance where the source is
    # identifiable, age out where it is not").
    #
    # `Import.apply!` handles the identifiable population: a source's
    # next drain supersedes its previous consumed record, so a file
    # drained daily keeps one retained tree rather than accreting one a
    # day. What that rule cannot reach is a source that **never comes
    # back**. Its record is the only thing that would ever have
    # superseded itself, so it stands forever, and a pinned root is a
    # GC root -- one whole retained tree per stranger, permanently.
    #
    # ## Why the age is `CHECKPOINT_DAILY_KEEP_DAYS` and not a number
    #
    # A record states "these bytes were drained, up to this tree". It is
    # worth keeping exactly as long as the alternative is worse than
    # re-merging, and the alternative is a drain from whatever base
    # `.discover_base` finds instead -- which is a *checkpoint*. Past
    # the daily window those are being collapsed to one a month by
    # `#prune_checkpoints!`, so a consumed record older than that is
    # outliving the granularity of the history it would have been
    # drained against anyway. Matching the two makes the bound
    # principled rather than tuned, which is the property a person has
    # to be able to predict.
    #
    # The cost, stated because it is real and was accepted: a copy that
    # returns after longer than this re-drains from the fork point and
    # re-asks a conflict it once answered. Bounded re-asking is the
    # price of bounded garbage, and it can only ever bite the population
    # that had no identity to advance -- an advancing source's record is
    # restamped by `#pin!` on every drain, so its clock is "when this
    # source was last seen" and the window never starts running.
    #
    # `LIKE` rather than a `kind` of its own, for `Merkle.merge_base_pin?`'s
    # reason: the name is where the fact lives, built by interpolation in
    # `Import.apply!`, and a fourth `kind` would be a schema migration
    # for a distinction only these two methods ask about.
    def retirable_consumed_records(max_age_days : Int32) : Int64
      return 0_i64 if @db.scalar(
                        "SELECT COUNT(*) FROM sqlite_master " \
                        "WHERE type = 'table' AND name = 'merkle_roots'"
                      ).as(Int64).zero?
      @db.scalar(<<-SQL, max_age_days).as(Int64)
        SELECT COUNT(*) FROM merkle_roots
        WHERE (name LIKE 'import:%:consumed' OR name LIKE 'met:%')
          AND created_at < strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-' || :days || ' days')
        SQL
    end

    # Drop the records `#retirable_consumed_records` counted. Returns how
    # many went, matching `#prune_history!`'s convention.
    #
    # Dropping a name frees nothing by itself, exactly as the two passes
    # above it free nothing: it makes objects *collectable*, and the
    # `gc!`/`VACUUM` that `Database#compact!` composes after it are what
    # turn that into bytes. Three steps, each useless without the next
    # (ADR-0014, ADR-0026).
    def prune_consumed_records!(max_age_days : Int32) : Int64
      transactional do
        @db.exec(<<-SQL, max_age_days).rows_affected
          DELETE FROM merkle_roots
          WHERE (name LIKE 'import:%:consumed' OR name LIKE 'met:%')
            AND created_at < strftime('%Y-%m-%dT%H:%M:%fZ', 'now', '-' || :days || ' days')
          SQL
      end
    end

    record Root,
      name : String,
      hash : String,
      kind : String,
      reason : String?,
      created_at : String

    # Every named root, newest first, optionally filtered by kind --
    # what a history browser lists, and what the specs read back.
    def roots(kind : String? = nil) : Array(Root)
      rows = [] of Root
      sql = String.build do |io|
        io << "SELECT name, hash, kind, reason, created_at FROM merkle_roots"
        io << " WHERE kind = :kind" if kind
        io << " ORDER BY created_at DESC, name DESC"
      end
      if kind
        @db.query(sql, kind) { |rs| rs.each { rows << read_root(rs) } }
      else
        @db.query(sql) { |rs| rs.each { rows << read_root(rs) } }
      end
      rows
    end

    # A merge-base pin's name -- the one row in `merkle_roots` whose
    # clock is a claim about the *past* rather than about what this
    # database held when it wrote (#430).
    #
    # `Import.apply!` writes `import:<id>:base` over the tree a
    # conflicted drain merged **from**, so its `created_at` is the
    # import's clock over an older tree, and `#pin!` restamps that
    # column on every write. Every other writer in the file names the
    # tree that was current for it: `publish_root!` the tree just
    # saved, `#checkpoint!` the same, `#retain!` the live tree about to
    # be orphaned, and the drain's `fork:`/`:consumed`/`:theirs` pins
    # the tree the two sides just agreed on.
    #
    # Matched on the name because that is where the fact lives: the
    # name is built by interpolation in `Import.apply!`,
    # `Checkout.unwind_imports` and `Conflicts.retire_pins_if_drained`,
    # and a `kind` of its own would be a schema migration for a
    # distinction only this method asks about. `import_spec.cr`'s
    # "430:" example asserts that the pin a real conflicted drain
    # leaves is the one this recognises, and that it is the only such
    # row, so the coupling is guarded rather than assumed.
    def self.merge_base_pin?(name : String) : Bool
      name.starts_with?("import:") && name.ends_with?(":base")
    end

    # Every *tree* this database names, one row per hash, newest first
    # -- and the answer to "which tree did these two files last agree
    # on", which is `Import.discover_base` and `Import.shared_base`
    # (#430).
    #
    # `#roots` above lists rows and this lists trees, and the difference
    # is not tidiness. One hash sits under several names: a `checkpoint`
    # from the save that made it, a `fork:` pin from a copy-out over it,
    # an `import:<id>:base` pin from a drain that merged *from* it.
    # "How recently did home hold this tree" gets a different answer per
    # row, and the answer a merge base needs is a property of the tree.
    #
    # ## The rule: the newest row naming a hash, with base pins not
    # voting
    #
    # `#merge_base_pin?` above is the whole of the correction. Ordering
    # here used to be `#roots`' plain `created_at DESC`, and #430 is
    # what came of it: a conflicted drain pins `import:<id>:base` over
    # an older tree with the import's clock, that row outranks the newer
    # tree the two files still share, and the next discovered drain
    # merges from the older one. Deletion-loses-to-edit is decided
    # against the base at both tiers, so every note home touched in
    # between reads as "mine changed since base" and a deletion the
    # other side made of one of them is discarded -- no conflict queued,
    # nothing said. The comment on `discover_base` called that a quality
    # choice and named this pin as the way to pick badly in the same
    # breath; it was a correctness bug, and `import_spec.cr`'s "430:"
    # example is the sequence.
    #
    # ## What was tried first, and why the newest and not the earliest
    #
    # "Rank a hash by the *earliest* row naming it" is the obvious
    # restamp-proof key, and it is wrong, measured -- it broke two
    # unrelated examples in `import_spec.cr` before anything else did.
    # **A tree recurs.** Hashes are content-addressed, so a database
    # that deletes what it just added is back at a hash it already
    # passed through, and `Checkout.revert!` is that on purpose. In
    # "does not re-apply a discovered source drained once already" the
    # copy's deletion lands home on a tree home held four writes
    # earlier; the earliest row naming it is that old checkpoint, the
    # fork point outranked it, and the re-drain gate -- which needs
    # theirs' drained root to be the base -- stopped firing.
    #
    # So the clock stays the newest row's, and exactly one row is
    # stopped from voting. That is the smaller claim as well as the
    # working one: every writer's timestamp means "home held or agreed
    # on this tree at this moment" and is worth reading as the newest
    # such moment, except the one row that was never making that claim.
    #
    # ## Ranking pins below trees home authored would re-open it
    #
    # The other candidate was to prefer `checkpoint`/`live`/`history`
    # over pins and it is wrong for a case that exists: after a stamped
    # copy is drained, `.apply!` advances `fork:<copy_id>` onto
    # *theirs'* drained root, and when the merge result differs from it
    # that pin is the **only** row home holds for that tree (measured --
    # no checkpoint, no live, no history). A copy of that copy shares
    # exactly that tree and it is the correct base for draining it;
    # stepping back to the fork point instead is #430 through a
    # different door.
    #
    # ## The tie, which is real and is only made deterministic here
    #
    # `created_at` is millisecond-precision `strftime`, so two trees
    # named in one millisecond tie. `rowid` breaks it: SQLite hands an
    # insert `max(rowid) + 1` over the *surviving* rows, so among rows
    # that still exist it is insertion order, and `VACUUM` /
    # `VACUUM INTO` preserve that order (measured -- neither renumbered
    # at all, and a renumbering copies in rowid order anyway). It is the
    # rowid of the row whose clock won, never a minimum over the hash.
    # A restamp (a save's `live`, a re-pin) takes the next rowid as well
    # as the clock (`PUBLISH_LIVE_SQL`, `#pin!`), so rowid order is the
    # order trees were last named in. Before that a restamp kept its
    # rowid, `live` stayed rowid 1, and a drain's import row and home's
    # next save in one millisecond picked the drain's tree as the newest
    # (plan 281; named_trees_tie_spec, attachment_drain_spec).
    #
    # So two trees named in one millisecond are ordered by which was
    # named last, the same answer a finer clock would give. The same
    # coarse clock is ticket #381 -- a `prune_checkpoints!`
    # boundary that misses same-millisecond rows -- which is a
    # different question about the same column and neither fix settles
    # the other.
    def named_trees : Array(Root)
      Burl::Merkle.settle(@db)
      voting = {} of String => {Root, Int64}
      parked = {} of String => {Root, Int64}
      @db.query("SELECT name, hash, kind, reason, created_at, rowid FROM merkle_roots") do |rs|
        rs.each do
          root = read_root(rs)
          rowid = rs.read(Int64)
          into = Merkle.merge_base_pin?(root.name) ? parked : voting
          held = into[root.hash]?
          if held.nil? || root.created_at > held[0].created_at ||
             (root.created_at == held[0].created_at && rowid > held[1])
            into[root.hash] = {root, rowid}
          end
        end
      end
      # A tree whose *only* row is a base pin is still a tree both files
      # held -- the pin is what keeps it collectable-proof while a
      # conflict is open, and its checkpoint may have been pruned since.
      # It keeps its own clock rather than being dropped: silently
      # losing a candidate would turn a merge into a refusal.
      parked.each { |hash, row| voting[hash] = row unless voting.has_key?(hash) }
      voting.values.sort! do |a, b|
        by_clock = b[0].created_at <=> a[0].created_at
        by_clock.zero? ? b[1] <=> a[1] : by_clock
      end.map(&.[0])
    end

    # The row `#named_trees` would report for one hash -- the newest
    # row naming that tree, under the same rule, with its name, kind and
    # home's clock on it. Nil for a hash this database names nowhere.
    #
    # This is what makes a chosen merge base legible to a person (#430):
    # a bare hash cannot be argued with, and "the checkpoint your save
    # made at 09:31" and "the pin a drain left behind" are the two
    # answers that tell you whether the engine picked what you expected.
    def named_tree(hash : String) : Root?
      named_trees.find { |root| root.hash == hash }
    end

    private def read_root(rs : DB::ResultSet) : Root
      Root.new(
        name: rs.read(String),
        hash: Merkle.hex(rs.read(Bytes)),
        kind: rs.read(String),
        reason: rs.read(String?),
        created_at: rs.read(String),
      )
    end

    # The stored hash for a note, hashing its whole subtree first if it has
    # never been hashed at all.
    #
    # Self-healing only for a *missing* hash, never a stale one. That
    # distinction is the point: a writer that bypasses `Burl::Notes`
    # entirely (`ui/src/burl_ui/demo_seed.cr` inserts rows directly) leaves
    # notes with no hash, and this brings them in on first contact rather
    # than raising at a user; a writer that *changed* a row without
    # touching is a bug, and `#consistent?` is what refuses to paper over
    # it.
    private def stored_note_hash(note_id : Int64, on : Session) : String?
      Merkle.hex?(on.query_one?("SELECT hash FROM note_hashes WHERE note_id = :id", note_id, as: Bytes?))
    end

    private def ensure_hash(note_id : Int64) : String
      stored_note_hash(note_id, @db) || recompute_now!(note_id)
    end

    # How many rows go into one multi-`VALUES` statement.
    #
    # A note object now has one child per *line* as well as one per child
    # note (`burl-note-v2`, ticket #40), so a thousand-line note writes a
    # thousand `object_edges` rows every time it is rehashed -- which is
    # every autosave flush. One statement per row cost 6 ms of the 15 ms a
    # `set_body` on such a note took; batched it is under 1 ms.
    #
    # Chunked rather than one statement of any size because the bind
    # parameters are the limit: `SQLITE_MAX_VARIABLE_NUMBER` is 32766 on
    # anything current but was **999** before SQLite 3.32 (2020), and
    # ADR-0011's recovery ladder found Python's bundled sqlite3 running
    # 3.37 in the wild. 200 rows is 600 or 800 parameters, comfortably
    # under the old ceiling, and the per-statement overhead this exists to
    # avoid is already amortised two hundred times over.
    BATCH_ROWS = 200

    # Whether a note version may be stored as a delta at all (ADR-0063).
    # Set false, every list is written in full, which is what a file
    # written before v38's `edge_copies` holds: the switch to reach for
    # when a delta writer is suspected, since every reader and copier
    # handles both forms either way.
    DELTA_EDGES = true

    # `base` is the version `blob` replaces, when the caller knows one: the
    # note's previous hash, or the base a sync's wire delta used. Writer
    # rules 1-3 decide here whether a delta may be written against it
    # (ADR-0063, *When the writer stores a full list*):
    # - only a note's list, against a note version (rule 1);
    # - with the same tag, so a rehash never leaves an old-tag object
    #   inside a current chain, which `Migrate#live_tree_current?` would
    #   read as stale (rule 2);
    # - and a base fewer than `EdgeLists::MAX_DEPTH` deltas from its full
    #   list (rule 3).
    # `EdgeLists.store_delta!` keeps rules 4 and 5, and callers that must
    # store in full (`#rebuild!`, roots, guidance) pass no base (rule 6).
    private def store(blob : Blob, base : String? = nil) : String
      result = @db.exec(
        "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (:hash, :kind, :size, :body)",
        Merkle.bin(blob.hash), blob.kind, blob.text.bytesize, blob.text)
      # Only a genuinely new object needs edges. An object already in the
      # store already has them, by construction — the bytes are the same
      # bytes, so the children are the same children.
      #
      # That this is a plain `INSERT` rather than `INSERT OR IGNORE` is
      # safe for a second reason, and it is the fragile one:
      # `object_edges.parent_hash` is
      # `REFERENCES objects(hash) ON DELETE CASCADE` (`migrate.cr:389`),
      # armed by the `foreign_keys=1` that `Database.connect` sets on
      # every physical connection. `#gc!` deletes from `objects` alone,
      # so the cascade is the only thing stopping a collected object's
      # edges from outliving it -- and an orphan edge would meet this
      # statement again on re-creation and raise on
      # `PRIMARY KEY (parent_hash, seq)`. Ticket #68 proposed `OR IGNORE`
      # here; it is redundant, but only for as long as that holds.
      if result.rows_affected > 0
        store_edges(blob) unless base && store_delta(blob, base)
      end
      blob.hash
    end

    # Writes `blob`'s list as a delta against `base` when the rules allow,
    # answering whether it did; false leaves the full list to the caller.
    private def store_delta(blob : Blob, base : String) : Bool
      return false unless DELTA_EDGES && blob.kind == "note"
      key = Merkle.bin(base)
      row = @db.query_one?("SELECT kind, substr(body, 1, instr(body, ',')) FROM objects WHERE hash = ?", key,
        as: {String, String})
      return false unless row && row[0] == "note"
      return false unless row[1] == blob.text[0, blob.text.index(',').try(&.+(1)) || 0]
      depth = EdgeLists.depth(@db, key)
      return false unless depth && depth < EdgeLists::MAX_DEPTH
      EdgeLists.store_delta!(@db, Merkle.bin(blob.hash), blob.children.map { |c| Merkle.bin(c) },
        key, EdgeLists.resolve(@db, key))
    end

    # Brings what the store holds under a guidance object's hash, and under
    # each of its lines', back to `object` and `leaves`.
    #
    # `#store` and `#store_leaves` leave a row that is already there as it
    # is. That is right for a row this build wrote, and wrong for a row
    # that holds another body under the same key: the text just saved
    # would never be read under its own hash (`#guidance_as_read`), so
    # it could not be accepted in this file again. For guidance only,
    # because that is the text a hash is accepted for; a note's own lines
    # are read from their rows.
    #
    # One statement a line that changes nothing when the body is right,
    # and one read of the object's list. A list that is not `object`'s, or
    # does not resolve, is written again in full, as guidance always is
    # (`#store`, rule 6).
    private def keep_true!(object : Blob, leaves : Array(Blob)) : Nil
      (leaves + [object]).each do |blob|
        @db.exec(
          "UPDATE objects SET kind = ?, size = ?, body = ? WHERE hash = ? AND (body <> ? OR size <> ? OR kind <> ?)",
          blob.kind, blob.text.bytesize, blob.text, Merkle.bin(blob.hash),
          blob.text, blob.text.bytesize, blob.kind)
      end
      key = Merkle.bin(object.hash)
      held = begin
        EdgeLists.resolve(@db, key).map(&.hexstring)
      rescue Error
        nil
      end
      return if held == object.children
      @db.exec("DELETE FROM edge_copies WHERE parent_hash = ?", key)
      @db.exec("DELETE FROM object_edges WHERE parent_hash = ?", key)
      store_edges(object)
    end

    private def store_edges(blob : Blob) : Nil
      seq = 0
      blob.children.each_slice(BATCH_ROWS) do |chunk|
        args = [] of DB::Any
        chunk.each do |child|
          args << Merkle.bin(blob.hash) << seq.to_i64 << Merkle.bin(child)
          seq += 1
        end
        @db.exec(
          "INSERT INTO object_edges (parent_hash, seq, child_hash) VALUES " +
          Array.new(chunk.size, "(?, ?, ?)").join(", "), args: args)
      end
    end

    # Writes a batch of childless objects — block objects, which is every
    # object that has no edges of its own. Same `INSERT OR IGNORE`
    # semantics as `#store`, in as few statements as the parameter ceiling
    # allows.
    private def store_leaves(blobs : Array(Blob)) : Nil
      return if blobs.empty?
      blobs.each_slice(BATCH_ROWS) do |chunk|
        args = [] of DB::Any
        chunk.each { |blob| args << Merkle.bin(blob.hash) << blob.kind << blob.text.bytesize.to_i64 << blob.text }
        @db.exec(
          "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES " +
          Array.new(chunk.size, "(?, ?, ?, ?)").join(", "), args: args)
      end
    end

    ROW_COLUMNS = "id, parent_id, stable_id, sort_key, title, format, extension, icon, rich_spans, archived, deleted"

    private def note_row(note_id : Int64) : Row?
      @db.query_one?(<<-SQL, note_id) { |rs| read_row(rs) }
        SELECT #{ROW_COLUMNS} FROM notes WHERE id = :id
        SQL
    end

    private def read_row(rs : DB::ResultSet) : Row
      Row.new(
        id: rs.read(Int64),
        parent_id: rs.read(Int64?),
        stable_id: rs.read(String),
        sort_key: rs.read(String),
        title: rs.read(String),
        format: rs.read(String),
        extension: rs.read(String?),
        icon: rs.read(String?),
        rich_spans: rs.read(String?),
        archived: rs.read(Int64) != 0,
        deleted: rs.read(Int64) != 0,
      )
    end

    # A note's blocks in ordinal order — the same plain `ORDER BY ordinal`
    # `Blocks#of` and schema.sql's materialising triggers use, and it has
    # to be, since the hash covers the blocks in exactly this order.
    private def blocks_of(note_id : Int64) : Array(Blocks::Block)
      blocks = [] of Blocks::Block
      @db.query(<<-SQL, note_id) do |rs|
        SELECT id, note_id, ordinal, text, rich_spans, stable_id
        FROM blocks WHERE note_id = :note_id ORDER BY ordinal
        SQL
        rs.each { blocks << read_block(rs) }
      end
      blocks
    end

    # #525: a note's guidance lines, in `ordinal` order.
    #
    # `Blocks::Block` unchanged, because the rows are the same shape --
    # which is the point rather than a convenience. Every block these
    # become is an ordinary `BLOCK_TAG` object, so `Import`'s three-way
    # merge is the same code and not a second copy of it.
    private def guidance_blocks_of(note_id : Int64) : Array(Blocks::Block)
      blocks = [] of Blocks::Block
      @db.query(<<-SQL, note_id) do |rs|
        SELECT id, note_id, ordinal, text, rich_spans, stable_id
        FROM guidance_blocks WHERE note_id = :note_id ORDER BY ordinal
        SQL
        rs.each { blocks << read_block(rs) }
      end
      blocks
    end

    # The guidance blob for a note, or nil for a note carrying none
    # (#525).
    #
    # **Nil rather than an empty-list object, and the two are different
    # hashes.** A note with no guidance must serialise the way a v6 note
    # did -- a `-` marker and no edge -- or every existing note would
    # acquire a guidance object on rehash and the store would grow by
    # one object per note for a feature nobody used.
    #
    # Returns the leaf blobs beside it because the caller has to store
    # them *before* the object that names them, the same
    # child-before-parent discipline `#recompute_now!` already applies
    # to a note's own blocks.
    private def guidance_blob(note_id : Int64) : {Blob, Array(Blob)}?
      rows = guidance_blocks_of(note_id)
      return nil if rows.empty?
      leaves = rows.map { |block| Merkle.block_blob(block) }
      hashes = leaves.map(&.hash)
      {Blob.of("guidance", Merkle.serialize_guidance(hashes.size), hashes), leaves}
    end

    # A note's edge list, in the order `.parse_note` partitions it:
    # guidance, then annotations (ADR-0052), then blocks, then children.
    # One place, because `#recompute_now!`, `#compute` and `#restated`
    # must all spell it identically or the same note hashes three ways.
    def self.note_edges(guidance : String?, annotations : String?,
                        blocks : Array(String), children : Array(String)) : Array(String)
      head = [guidance, annotations].compact
      head.empty? ? blocks + children : head + blocks + children
    end

    # Every remark of one note, retired ones included: retirement is
    # outside the hash, so a retired remark still travels.
    private def annotation_rows_of(note_stable_id : String) : Array(Annotations::Annotation)
      rows = [] of Annotations::Annotation
      @db.query("SELECT #{Annotations::COLUMNS} FROM annotations WHERE note_stable_id = :sid",
        note_stable_id) do |rs|
        rs.each { rows << Annotations.read_row(rs) }
      end
      rows
    end

    private def all_annotation_rows : Hash(String, Array(Annotations::Annotation))
      grouped = Hash(String, Array(Annotations::Annotation)).new { |h, k| h[k] = [] of Annotations::Annotation }
      @db.query("SELECT #{Annotations::COLUMNS} FROM annotations") do |rs|
        rs.each { row = Annotations.read_row(rs); grouped[row.note_stable_id] << row }
      end
      grouped
    end

    private def read_block(rs : DB::ResultSet) : Blocks::Block
      Blocks::Block.new(
        id: rs.read(Int64),
        note_id: rs.read(Int64),
        ordinal: rs.read(String),
        text: rs.read(String),
        rich_spans: rs.read(String?),
        stable_id: rs.read(String),
      )
    end

    private def parent_stable_id_of(parent_id : Int64?) : String?
      return nil unless parent_id
      @db.query_one?("SELECT stable_id FROM notes WHERE id = :id", parent_id, as: String)
    end

    private def parent_id_of(note_id : Int64) : Int64?
      @db.query_one?("SELECT parent_id FROM notes WHERE id = :id", note_id, as: Int64?)
    end

    # Children in `sort_key` order — the same plain `ORDER BY sort_key`
    # `Notes#children` uses, and it has to be, since the hash covers the
    # children in exactly this order.
    private def child_ids(parent_id : Int64?) : Array(Int64)
      ids = [] of Int64
      @db.query("SELECT id FROM notes WHERE parent_id IS :parent_id ORDER BY sort_key", parent_id) do |rs|
        rs.each { ids << rs.read(Int64) }
      end
      ids
    end

    # ------------------------------------------------------------------
    # Proving it, and rebuilding it
    # ------------------------------------------------------------------

    # Hash the whole tree from the rows, writing nothing. This is the
    # independent answer that `#consistent?` compares the incrementally
    # maintained state against, and it is what makes "hashing was dropped
    # from a save path" a *provable* failure rather than an invisible one.
    def compute(ties : Hash(String, Int32)? = nil) : Computed
      rows = all_rows
      # Equal sort keys in the order `ties` gives, for a checkout of a tree
      # that holds them; in rowid order otherwise.
      ties.try { |at| rows.sort_by! { |row| {row.sort_key, at[row.stable_id]? || 0} } }
      # One query for every block in the file rather than one per note.
      # This method's whole job is to be the *independent* answer
      # `#consistent?` compares against, and it is asked on every
      # `merkle_spec` assertion, so a query per note would make proving the
      # invariant cost more than maintaining it.
      blocks = all_blocks
      # #525, and one query for the reason directly above.
      guidance = all_guidance_blocks
      annotations = all_annotation_rows
      Burl::Merkle.tree(rows, blocks, guidance, annotations, attached_by_note, setting_pairs)
    end

    # The tree of `rows`, which are in sibling order, with what hangs on each
    # note: nothing is read or written here.
    def self.tree(rows : Array(Row), blocks : Hash(Int64, Array(Blocks::Block)),
                  guidance : Hash(Int64, Array(Blocks::Block)),
                  annotations : Hash(String, Array(Annotations::Annotation)),
                  attached : Hash(Int64, Attached), pairs : Array({String, String})) : Computed
      by_parent = Hash(Int64?, Array(Row)).new { |h, k| h[k] = [] of Row }
      stable_ids = {} of Int64 => String
      rows.each do |row|
        by_parent[row.parent_id] << row
        stable_ids[row.id] = row.stable_id
      end
      hashes = {} of Int64 => String
      blobs = [] of Blob
      children = hash_children(nil, by_parent, blocks, stable_ids, hashes, blobs, attached,
        guidance, annotations)
      settings = settings_of(pairs)
      blobs << settings if settings
      root_text = serialize_root(children.size, !settings.nil?)
      root = Blob.of("root", root_text, root_edges(settings.try(&.hash), children))
      blobs << root
      Computed.new(hashes, root.hash, blobs)
    end

    # The file's pins as one blob, or nil when there are none.
    private def settings_blob : Blob?
      Burl::Merkle.settings_of(setting_pairs)
    end

    protected def self.settings_of(pairs : Array({String, String})) : Blob?
      return nil if pairs.empty?
      Blob.of("settings", serialize_settings(pairs), [] of String)
    end

    # The file's pins in key order -- read straight off `file_settings` so
    # that, like `#compute` for notes, this is the independent answer
    # `#consistent?` holds the recorded root against. Only `key` and `value`:
    # `updated_at` and `device` are outside the hash (ADR-0040 §3).
    private def setting_pairs : Array({String, String})
      pairs = [] of {String, String}
      @db.query("SELECT key, value FROM file_settings ORDER BY key") do |rs|
        rs.each { pairs << {rs.read(String), rs.read(String)} }
      end
      pairs
    end

    # What the root blob's `object_edges` carry: the settings hash
    # first, then the note children -- so GC reaches the pins through
    # the root exactly as it reaches a note, while `#root_children`,
    # which reads the *bytes*, keeps answering notes only.
    protected def self.root_edges(settings : String?, children : Array(String)) : Array(String)
      settings ? [settings] + children : children
    end

    # Post-order, so `blobs` comes out child-before-parent and can be
    # inserted straight down the array. Block blobs go in before the note
    # that names them, for the same reason.
    private def self.hash_children(parent_id : Int64?,
                                   by_parent : Hash(Int64?, Array(Row)),
                                   blocks : Hash(Int64, Array(Blocks::Block)),
                                   stable_ids : Hash(Int64, String),
                                   hashes : Hash(Int64, String),
                                   blobs : Array(Blob),
                                   attached : Hash(Int64, Attached) = Hash(Int64, Attached).new,
                                   guidance : Hash(Int64, Array(Blocks::Block)) = Hash(Int64, Array(Blocks::Block)).new,
                                   annotations : Hash(String, Array(Annotations::Annotation)) = Hash(String, Array(Annotations::Annotation)).new) : Array(String)
      (by_parent[parent_id]? || [] of Row).map do |row|
        kids = hash_children(row.id, by_parent, blocks, stable_ids, hashes, blobs, attached, guidance, annotations)
        block_hashes = (blocks[row.id]? || [] of Blocks::Block).map do |block|
          blob = Merkle.block_blob(block)
          blobs << blob
          blob.hash
        end
        # #525. Built here rather than through `#guidance_blob`
        # because this path is the *independent* answer `#consistent?`
        # compares against, and it is given its rows rather than
        # querying for them -- the same reason `blocks` arrives as an
        # argument. The two must spell the same bytes, which is exactly
        # what `#consistent?` asserts.
        guidance_rows = guidance[row.id]? || [] of Blocks::Block
        guidance_hash =
          unless guidance_rows.empty?
            hashes_of = guidance_rows.map do |block|
              blob = Merkle.block_blob(block)
              blobs << blob
              blob.hash
            end
            text = Merkle.serialize_guidance(hashes_of.size)
            blob = Blob.of("guidance", text, hashes_of)
            blobs << blob
            blob.hash
          end
        parent_stable_id = row.parent_id.try { |pid| stable_ids[pid]? }
        # ADR-0052, leaves before the object as everywhere else.
        annotations_hash = Merkle.annotations_blob(annotations[row.stable_id]? || [] of Annotations::Annotation).try do |(object, leaves)|
          blobs.concat(leaves)
          blobs << object
          object.hash
        end
        text = Merkle.serialize_note(row, parent_stable_id, block_hashes.size, kids.size,
          attached[row.id]? || Attached.none, !guidance_hash.nil?, !annotations_hash.nil?)
        # Guidance first, then blocks, then child notes -- the ordering
        # `#recompute_now!` writes and `.parse_note` reads back off the
        # body's marker and two counts.
        edges = Merkle.note_edges(guidance_hash, annotations_hash, block_hashes, kids)
        blob = Blob.of("note", text, edges)
        blobs << blob
        hashes[row.id] = blob.hash
        blob.hash
      end
    end

    # Every note whose recorded hash disagrees with what its rows say it
    # should be — empty for a database whose write paths all hash.
    def stale_notes : Array(Int64)
      Burl::Merkle.settle(@db)
      fresh = compute.note_hashes
      stored = {} of Int64 => String
      @db.query("SELECT note_id, hash FROM note_hashes") do |rs|
        rs.each { stored[rs.read(Int64)] = Merkle.hex(rs.read(Bytes)) }
      end
      ids = fresh.keys.to_set | stored.keys.to_set
      ids.select { |id| fresh[id]? != stored[id]? }.to_a.sort!
    end

    # Reads nothing into the store and writes nothing: the question is
    # "does the recorded tree still describe the rows".
    def consistent? : Bool
      Burl::Merkle.settle(@db)
      computed = compute
      return false unless stored_root_hash == computed.root_hash
      stored = {} of Int64 => String
      @db.query("SELECT note_id, hash FROM note_hashes") do |rs|
        rs.each { stored[rs.read(Int64)] = Merkle.hex(rs.read(Bytes)) }
      end
      stored == computed.note_hashes
    end

    # Hash the whole tree and write the result, replacing whatever was
    # recorded. Used by `Burl::Migrate` to give an existing `.burl` its
    # first tree, and as the repair for a database something wrote behind
    # `Burl::Notes`' back.
    def rebuild! : String
      publish!(compute)
    end

    # `#rebuild!`, with equal sort keys in the order `ties` gives. A method
    # of its own: a spec reopens `#rebuild!` as it is written above.
    def rebuild_ordered!(ties : Hash(String, Int32)) : String
      publish!(compute(ties))
    end

    private def publish!(computed : Computed) : String
      Burl::Merkle.deferred_on(@db).try do |work|
        work.stale.clear
        work.root_stale = false
      end
      transactional do
        # Block objects have no edges, so the whole run of them goes in a
        # handful of statements; everything else keeps the one-at-a-time
        # path, which is where the edge writing lives.
        leaves, rest = computed.blobs.partition { |blob| blob.kind == "block" }
        store_leaves(leaves)
        rest.each { |blob| store(blob) }
        @db.exec "DELETE FROM note_hashes"
        computed.note_hashes.each do |note_id, hash|
          @db.exec "INSERT INTO note_hashes (note_id, hash) VALUES (:note_id, :hash)",
            note_id, Merkle.bin(hash)
        end
        # `kind` is named here, and the reason it once was not is worth
        # keeping. This INSERT used to run inside `Migrate.to_v5` --
        # before the step that adds the column -- so naming it would have
        # failed every 0.x-to-current migration, and the step's backfill
        # `CASE` stamped the `'live'` name afterwards instead. Ticket
        # #169 moved the tree rebuild to the end of `Migrate.run`, and
        # the step that adds `kind` now runs before it, so both callers
        # reach this line with the column already there: the migration
        # last, `Checkout` at runtime.
        #
        # Naming it is not merely now-safe, it is *required*. The
        # backfill only fires on a table the step is rebuilding, so on
        # every file where that step is skipped as already-done, an
        # unnamed INSERT takes the column DEFAULT and publishes the live
        # tree as a `'pin'`. `migrate_spec.cr`'s fresh-vs-migrated
        # comparison is what caught it.
        @db.exec(PUBLISH_LIVE_SQL, LIVE_ROOT, Merkle.bin(computed.root_hash))
        computed.root_hash
      end
    end

    private def all_rows : Array(Row)
      rows = [] of Row
      # Globally ordered by `sort_key`, which leaves each sibling group in
      # its own order once grouped — the same order the hash is defined
      # over, obtained in one pass.
      @db.query(<<-SQL) do |rs|
        SELECT #{ROW_COLUMNS} FROM notes ORDER BY sort_key
        SQL
        rs.each { rows << read_row(rs) }
      end
      rows
    end

    # Every block in the file, grouped by note and in ordinal order within
    # each — `ORDER BY note_id, ordinal` leaves each group in its own
    # order once grouped, the same trick `#all_rows` plays with
    # `sort_key`, served by the same `UNIQUE (note_id, ordinal)` index.
    private def all_blocks : Hash(Int64, Array(Blocks::Block))
      grouped = Hash(Int64, Array(Blocks::Block)).new { |h, k| h[k] = [] of Blocks::Block }
      @db.query(<<-SQL) do |rs|
        SELECT id, note_id, ordinal, text, rich_spans, stable_id
        FROM blocks ORDER BY note_id, ordinal
        SQL
        rs.each { block = read_block(rs); grouped[block.note_id] << block }
      end
      grouped
    end

    # `#all_blocks` for guidance (#525), and one query for the
    # same reason: `#compute` is asked on every `merkle_spec` assertion.
    private def all_guidance_blocks : Hash(Int64, Array(Blocks::Block))
      grouped = Hash(Int64, Array(Blocks::Block)).new { |h, k| h[k] = [] of Blocks::Block }
      @db.query(<<-SQL) do |rs|
        SELECT id, note_id, ordinal, text, rich_spans, stable_id
        FROM guidance_blocks ORDER BY note_id, ordinal
        SQL
        rs.each { block = read_block(rs); grouped[block.note_id] << block }
      end
      grouped
    end

    # ------------------------------------------------------------------
    # Garbage collection
    # ------------------------------------------------------------------
    #
    # An object is live if a **root** reaches it, and there are exactly
    # two kinds of root: a row in `merkle_roots`, whatever its kind, and
    # an *unresolved* row in `merge_conflicts`, or one a newer arrival
    # closed as `'superseded'`, which a closed proposal still shows read
    # only (Paul, REVIEW 2332 Q1; `Conflicts.closed`). Nothing else counts — not
    # `note_hashes`, which is reachable from `'live'` by construction,
    # and not age.
    #
    # ## Why the conflict queue is a root and not a pin (#361)
    #
    # `merge_conflicts` stores three object hashes per row rather than
    # three copies of the text, and `Conflicts#pending` resolves them
    # through this store every time somebody opens the resolver. So a
    # queued row is a *reference into the object graph held outside the
    # graph*, and until #361 nothing said so: `Import` pinned base and
    # theirs under `import:<id>:…`, and **mine was covered only by
    # accident** — by the live tree while the block was untouched, and
    # after that by the `history` root the apply retained, which
    # `Database#compact!` prunes on a policy clock that has never heard
    # of a pending conflict. Edit the block again, wait out retention,
    # compact: `no object <hash>`, from two ordinary actions.
    #
    # A fourth pin (`import:<id>:mine`) was the other candidate and is
    # the worse one on three counts. It would have to name the whole
    # pre-import tree, because mine has no single object the way theirs
    # has a root — so it retains far more than the rows need. It has to
    # be retired by hand in `Conflicts.retire_pins_if_drained`, and a
    # retirement somebody forgets is an unbounded leak that looks like
    # nothing. And it cannot express a row whose `mine_hash` is null
    # (mine deleted the block, theirs edited it) or whose `base_hash` is
    # null (new on both sides) except by pinning something those rows do
    # not reference.
    #
    # Reading the table instead makes the queue's own `resolved_at`
    # column the retirement: a row stops holding its three objects at
    # the instant it stops being answerable, with no second bookkeeping
    # to drift. The `import:<id>:base` and `import:<id>:theirs` pins stay
    # exactly as they are — they carry `Checkout.unwind_imports`, which
    # is not this — and they are simply no longer the only thing standing
    # between a pending row and a crash. (#195's discovery record used to
    # be on that list, sharing the `theirs` name; it is
    # `import:<id>:consumed` since #375, and the lifetimes are tabulated
    # in `Conflicts.retire_pins_if_drained`.)
    #
    # `IS NOT NULL` twice rather than a `COALESCE`: a null side is a
    # thing a row genuinely says (see `Conflicts::Pending`), and a null
    # in the root set would compare against nothing and mask nothing —
    # but it would also make this read as though the queue always names
    # three objects, which it does not.
    #
    # `UNION`, not `UNION ALL`: the store is a DAG rather than a tree,
    # because identical subtrees on two branches dedupe to one object, so
    # the same hash is genuinely reached by more than one path. Same
    # reason `Notes#reachable` uses it for the link graph.
    #
    # Over `object_edges` rather than by parsing bodies, and that is the
    # entire reason that table exists: GC must keep working across a
    # serialisation version bump, and a collector that had to understand
    # `burl-note-v1` to free a `burl-note-v1` object would not.
    #
    # The recursive term stays last, which is SQLite's requirement: the
    # selects above it are one compound initial-select, and only the
    # term that names `reachable` may follow them.
    #
    # The fifth is the note log (ADR-0067): a version a `note_log` row names
    # is a root, as a history point's tree is, so `#gc!`
    # keeps it. `#root_hashes` lists the same roots for the garbage memo.
    #
    # The sixth and seventh are guidance (format v45, REVIEW 2561): every
    # hash a `guidance_acceptance` or `guidance_writes` row names, whatever
    # the row's counter, key or signature. When a note's guidance is
    # removed no note reaches the text any more, and the box that asks
    # for the removal to be accepted shows it. Every named hash, not the
    # latest: which row is latest depends on whose keys count for the
    # machine reading, and nothing a row says may unroot another row's
    # object. A row can only root an object this file already holds.

    # `REACHABLE_CTE` without its closing parenthesis, so `#gc!`
    # can put a condition on the recursive step.
    REACHABLE_OPEN = <<-SQL
      WITH RECURSIVE reachable(hash) AS (
          SELECT hash FROM merkle_roots
          UNION
          SELECT base_hash FROM merge_conflicts
          WHERE (resolved_at IS NULL OR resolution = 'superseded') AND base_hash IS NOT NULL
          UNION
          SELECT mine_hash FROM merge_conflicts
          WHERE (resolved_at IS NULL OR resolution = 'superseded') AND mine_hash IS NOT NULL
          UNION
          SELECT theirs_hash FROM merge_conflicts
          WHERE (resolved_at IS NULL OR resolution = 'superseded')
          UNION
          SELECT version FROM note_log WHERE version IS NOT NULL
          UNION
          SELECT guidance_hash FROM guidance_acceptance
          UNION
          SELECT guidance_hash FROM guidance_writes
          UNION
          SELECT e.child_hash
          FROM object_edges e
          JOIN reachable r ON e.parent_hash = r.hash
      SQL

    REACHABLE_CTE = "#{REACHABLE_OPEN}\n)\n"

    # Storage a single `object_edges` row occupies: two 32-byte hashes
    # and a small integer, in a fixed-width record.
    #
    # **One number now, not table-plus-index** (#447). Before
    # `WITHOUT ROWID`, a row cost 146.4-ish bytes of table plus 88.9-ish
    # of `sqlite_autoindex_object_edges_1` beside it, and this constant
    # was their sum. The autoindex no longer exists -- the primary key
    # *is* the table's own storage -- so there is one number rather than
    # two added together.
    #
    # A constant rather than a measurement because the row genuinely is
    # fixed width -- there is no body in it, and a hash is 32 bytes
    # whatever it hashes.
    #
    # ## RE-DERIVED FOR #542, AND THE OLD VALUE POINTED THE EXPENSIVE WAY
    #
    # The hex value was **155**, rounded down from 159.744 measured on
    # two synthetic tables and confirmed at **159.0** on the author's
    # real notebook the day #542 was written. With 32-byte hashes the
    # same measurement over **five real `.burl` files**, each migrated on
    # a copy and `VACUUM`ed, reads **73.37, 73.98, 76.92, 80.84,
    # 82.56**. Rounded *down* under the smallest.
    #
    # **Leaving 155 in place would not have been conservative, it would
    # have been the opposite**, and that is worth a sentence because the
    # instinct is backwards: an over-estimate of garbage makes
    # `Database#needs_compaction?` fire **early**, and this method's own
    # docstring is explicit that a gate firing early *"spends a whole-
    # database rewrite"* where one firing late costs nothing.
    # `merkle_spec`'s "under-promises rather than over-promises against a
    # real compact!" is what caught it, which is the example doing
    # exactly the job it was written for.
    EDGE_ROW_BYTES = 70_i64

    # Storage an `objects` row occupies beyond the body that `size`
    # already counts: the 32-byte hash in the row, again in the
    # primary-key autoindex, and again in `objects_size_idx`.
    #
    # Less stable than `EDGE_ROW_BYTES` above, because how well bodies
    # pack into pages depends on how big they are. Re-derived for #542
    # over the same five migrated files -- **106.83, 107.52, 122.22,
    # 133.65, 140.83** -- and rounded down under the smallest, the way
    # the hex-era pair (220.9 and 270.5, rounded to 210) was.
    #
    # The spread is wider than it looks and it is the body size doing
    # it: the two lowest are the two large notebooks, whose stores are
    # ~24k and ~10k block objects averaging 127 bytes, and the three
    # highest are small files with fewer, fatter rows per page.
    OBJECT_ROW_OVERHEAD = 100_i64

    # How long `#garbage_bytes` lets a lost root go without the full walk
    # it forces -- the most the compaction gate can be late by. See
    # `#garbage_bytes`, "Exact for stable roots".
    GARBAGE_REWALK_WINDOW = 10.minutes

    # Bytes the collector would hand back: the serialisations of every
    # object no root reaches, **plus the rows that go with them**.
    #
    # ## Why the rows are not a rounding error
    #
    # `#gc!` deletes from `objects` and `object_edges` follows by
    # `ON DELETE CASCADE`, so counting body bytes alone measures a
    # fraction of what a collection frees. Since the v2 serialisation
    # (ADR-0016 part 3, ticket #40) it is not a large fraction: a note
    # object stopped carrying its body and started carrying its blocks'
    # hashes, so a note with N blocks writes N edge rows *per version*.
    # On this repo's own notes that is 134 edges per note object, and
    # `object_edges` is the biggest thing in the file -- larger than
    # `objects` itself, even after #447 removed the separate index it
    # used to carry alongside it.
    #
    # What that costs is the gate rather than the number.
    # `Database#needs_compaction?` requires the reclaimable share to
    # clear `COMPACT_MIN_RATIO`, and on a 7.4 MB `burl.burl` the
    # body-only phrasing reported 1.17 MB -- 15.8%, under the threshold
    # -- where `gc!` plus `VACUUM` actually returned 5.38 MB, or 71% of
    # the file. Under-reporting by 4.6x meant the gate never fired and
    # the store grew without bound: exactly the silent failure
    # `#needs_compaction?`'s own docstring warns about for the freelist,
    # in the one term that docstring did not cover (ticket #194).
    #
    # ## Why constants rather than a real measurement
    #
    # The honest number lives in `dbstat`, which walks every page in the
    # database -- affordable never, let alone on every autosave tick.
    # These two multiply a *count* instead, which the same query already
    # computes, and both are rounded down so the estimate under-promises.
    # That direction is deliberate: a gate that fires slightly late costs
    # nothing, where one that fires early spends a whole-database
    # rewrite. Against the 5.38 MB the `VACUUM` above actually returned,
    # this phrasing predicted 5.10 MB under `EDGE_ROW_BYTES`'s pre-#447
    # value (230) -- a smaller under-prediction now that the constant
    # itself is smaller (155), which only widens this method's own
    # margin, never narrows it.
    #
    # ## Why it is usually not a walk any more (#573)
    #
    # The walk is the cost, and it is proportional to the whole store, not
    # to the garbage. Every save keeps its predecessor as a checkpoint, so
    # until the tiering policy retires some, *everything* is reachable and
    # the answer is 0 -- which #569 measured taking ~7.6 s on a 4000-note,
    # 185 MB notebook (262k objects, 720k edges), on every autosave. The
    # 8.6 ms that `Database#needs_compaction?` used to quote was a 500-note
    # file, and the cost is superlinear: 0.2 s at 16k objects, 0.9 s at
    # 65k, 2.1 s at 131k, 7.6 s at 262k (`backend/db/garbage_gate_bench.cr`).
    #
    # So the answer is remembered, and brought up to date instead of being
    # recomputed. That is exact, not an estimate, because of three facts
    # about the store, each of which is checked rather than assumed:
    #
    # 1. **Reachability only grows while no root goes away.** An object's
    #    edges are written once, with the object (`#store`), and never
    #    change. So if every root hash of the remembered answer is still a
    #    root hash now, everything that was reachable still is.
    # 2. **So only two kinds of object can have changed side:** objects
    #    inserted since (rowid above the remembered maximum), and the
    #    remembered garbage itself, which a new root can reach again (a
    #    revert to content a retired checkpoint held). A walk from the
    #    *new* roots that descends only into those two kinds visits
    #    exactly what changed -- tens of objects per autosave, not 262k.
    # 3. **Nothing was deleted or renumbered**, which is what would make
    #    the rowid test lie. `#gc!` forgets the memo
    #    itself; for everything else -- another process's `gc!` or
    #    `VACUUM`, which can renumber rowids -- the count of rows at or
    #    below the remembered maximum, and the hash at it, must both be
    #    what they were.
    #
    # Anything the walk cannot settle falls back to the full walk: a root
    # that went away (a checkpoint retired, a pin dropped, a conflict
    # resolved -- the ways garbage is *made*), a failed check in (3), or a
    # new object the new roots do not reach (a rehydrate filling in an old
    # tree's missing children would be one). So the incremental answer
    # never *adds* garbage; only a full walk can report more, which keeps
    # `Database#needs_compaction?`'s ordering trap covered: history-only
    # bloat appears by retiring roots, and retiring roots forces the walk
    # -- within one `GARBAGE_REWALK_WINDOW`, per the next section.
    #
    # ## Exact for stable roots; up to one window late across root loss
    #
    # **The walk a lost root forces is rate-limited to one per
    # `GARBAGE_REWALK_WINDOW`** (the coordinator's ruling on #573,
    # 2026-09-26). Checkpoint tiering runs in every `Database#save`, and
    # when there was work at the same hours 48 hours earlier, checkpoints
    # cross the dense window continuously, so most autosaves would retire
    # a root and pay the full walk again. Inside the window, the remembered
    # answer stands unchanged. So across root loss, the gate can fire up to
    # one window LATE -- never not at all, because the window always
    # expires, and the next ask after it walks. Compaction is housekeeping,
    # and ten minutes late costs nothing. For edits against stable roots
    # the answer is exact. The first ask on a handle always walks, since
    # there is nothing remembered to stand in for it.
    #
    # **"The next ask walks" is true of this method only.** burl-ui's
    # autosave asks `#known_garbage_bytes` instead, which never walks, and
    # leaves the walk to the quit (Paul's ruling on the first-edit stall,
    # 2026-09-26). So for the app, "never not at all" holds only across a
    # clean quit; see `Database#needs_compaction?`.
    #
    # ## The full walk: the anti-join, now
    #
    # `NOT IN (SELECT hash FROM reachable)` over the `size` column,
    # returning one row per unreachable object, because the incremental
    # path needs to know *which* objects are garbage and not only how many
    # bytes. It is also the faster phrasing now that nothing reads a body:
    # 4.6-5.2 s against 6.8-7.5 s for the old subtraction on the 262k
    # store, alternated. (The subtraction won at 26k objects when the
    # anti-join summed `LENGTH(body)`; see #194's history.) An object that
    # is garbage has its edges counted by the primary key's prefix.
    def garbage_bytes(at : Time = Time.utc) : Int64
      memo = @garbage_memo
      memo = (memo && advance_garbage_memo(memo, at)) || full_garbage_memo(at)
      @garbage_memo = memo
      memo.bytes
    end

    # `#garbage_bytes` without the full walk: the remembered answer
    # brought up to date, or nil when only a walk could give one -- a cold
    # handle, or a memo `#advance_garbage_memo` cannot carry (a root lost
    # past `GARBAGE_REWALK_WINDOW`, a renumbered store). A memo that cannot
    # be carried is dropped rather than kept, so a stale answer is never
    # reported as a current one; the next `#garbage_bytes` walks, exactly
    # as it would have.
    #
    # Measured on a copy of burl.burl (118k objects, 550k edges): the walk
    # this avoids is 841 ms, on the frame, on a session's first autosave.
    def known_garbage_bytes(at : Time = Time.utc) : Int64?
      return nil unless memo = @garbage_memo
      @garbage_memo = advance_garbage_memo(memo, at)
      @garbage_memo.try(&.bytes)
    end

    # What `#garbage_bytes` remembers between asks. `garbage` is hash =>
    # {body size, edge rows}; `count` is how many rows sat at or below
    # `max_rowid`, and `max_hash` which one sat at it.
    private record GarbageMemo,
      roots : Set(Bytes),
      max_rowid : Int64,
      count : Int64,
      max_hash : Bytes?,
      garbage : Hash(Bytes, {Int64, Int64}),
      walked_at : Time do
      def bytes : Int64
        body = 0_i64
        edges = 0_i64
        garbage.each_value do |(size, edge_rows)|
          body += size
          edges += edge_rows
        end
        body + garbage.size.to_i64 * OBJECT_ROW_OVERHEAD + edges * EDGE_ROW_BYTES
      end
    end

    @garbage_memo : GarbageMemo? = nil

    # How many times `#garbage_bytes` has walked the whole graph through
    # this handle -- the claim of #573 is that it usually does not, and
    # `merkle_spec.cr` counts rather than believes it, as `#objects_read`
    # does for the tree.
    getter garbage_walks = 0_i64

    # Drop the remembered answer, so the next ask walks. Called by the
    # writers in this class that delete objects.
    def forget_garbage_memo! : Nil
      @garbage_memo = nil
    end

    # The root hashes `REACHABLE_CTE` starts from, as a set.
    private def root_hashes(conn : DB::Connection) : Set(Bytes)
      roots = Set(Bytes).new
      conn.query_each(<<-SQL) { |rs| (hash = rs.read(Bytes?)) && roots << hash }
        SELECT hash FROM merkle_roots
        UNION SELECT base_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded')
        UNION SELECT mine_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded')
        UNION SELECT theirs_hash FROM merge_conflicts WHERE (resolved_at IS NULL OR resolution = 'superseded')
        UNION SELECT version FROM note_log WHERE version IS NOT NULL
        UNION SELECT guidance_hash FROM guidance_acceptance
        UNION SELECT guidance_hash FROM guidance_writes
        SQL
      roots
    end

    # Where the rowids stand: the maximum, how many rows sit at or below
    # it, and the hash of the row at it.
    #
    # **This makes the steady state O(objects), not constant.** The
    # COUNT is a full scan of `objects_size_idx` (filtered on rowid) on
    # every ask. The whole incremental ask measured 51.6 ms at 262k
    # objects (#569's 4000-note seed), and this COUNT is the part of it
    # that grows with the store: 20-30 ms of it, warm, measured alone.
    # Linear, so a million objects extrapolates to roughly 100-200 ms --
    # not measured. Far below the walk it replaces, and not constant.
    private def rowid_anchor(conn : DB::Connection, max : Int64? = nil) : {Int64, Int64, Bytes?}
      max ||= conn.scalar("SELECT COALESCE(MAX(rowid), 0) FROM objects").as(Int64)
      count = conn.scalar("SELECT COUNT(*) FROM objects INDEXED BY objects_size_idx WHERE rowid <= ?", max).as(Int64)
      hash = conn.query_one?("SELECT hash FROM objects WHERE rowid = ?", max, as: Bytes)
      {max, count, hash}
    end

    # The full walk, remembered.
    private def full_garbage_memo(at : Time) : GarbageMemo
      @garbage_walks += 1
      with_snapshot do |conn|
        garbage = {} of Bytes => {Int64, Int64}
        conn.query_each(<<-SQL) { |rs| garbage[rs.read(Bytes)] = {rs.read(Int64), rs.read(Int64)} }
          #{REACHABLE_CTE}
          SELECT o.hash, o.size,
                 (SELECT COUNT(*) FROM object_edges e WHERE e.parent_hash = o.hash)
          FROM objects o
          WHERE o.hash NOT IN (SELECT hash FROM reachable)
          SQL
        max, count, max_hash = rowid_anchor(conn)
        GarbageMemo.new(root_hashes(conn), max, count, max_hash, garbage, at)
      end
    end

    # `memo` brought up to date without a full walk, or nil when that
    # cannot be done exactly (see `#garbage_bytes`).
    private def advance_garbage_memo(memo : GarbageMemo, at : Time) : GarbageMemo?
      with_snapshot do |conn|
        roots = root_hashes(conn)
        # A root went away, so garbage may have appeared and only a full
        # walk can say how much. At most one per `GARBAGE_REWALK_WINDOW`:
        # inside it, the remembered answer stands, unchanged.
        unless memo.roots.subset_of?(roots)
          next at - memo.walked_at < GARBAGE_REWALK_WINDOW ? memo : nil
        end
        next nil unless rowid_anchor(conn, memo.max_rowid) == {memo.max_rowid, memo.count, memo.max_hash}

        new_roots = roots - memo.roots
        garbage = memo.garbage.dup
        # The walk: from each new root, into objects inserted since the
        # memo or held in its garbage, and nowhere else.
        seen = Set(Bytes).new
        frontier = new_roots.to_a
        until frontier.empty?
          hash = frontier.pop
          next if seen.includes?(hash)
          rowid = conn.query_one?("SELECT rowid FROM objects WHERE hash = ?", hash, as: Int64)
          next unless rowid
          next unless rowid > memo.max_rowid || garbage.has_key?(hash)
          seen << hash
          garbage.delete(hash)
          conn.query_each("SELECT child_hash FROM object_edges WHERE parent_hash = ?", hash) do |rs|
            frontier << rs.read(Bytes)
          end
        end
        # Every object inserted since must have been reached; one that was
        # not is either new garbage or reached through an OLD object (a
        # rehydrate), and only the full walk can tell which.
        # The same pass moves the anchor, so it is not counted twice.
        unreached = false
        max, count, max_hash = memo.max_rowid, memo.count, memo.max_hash
        conn.query_each("SELECT rowid, hash FROM objects WHERE rowid > ? ORDER BY rowid", memo.max_rowid) do |rs|
          max = rs.read(Int64)
          hash = rs.read(Bytes)
          max_hash = hash
          count += 1
          unreached = true unless seen.includes?(hash)
        end
        next nil if unreached

        GarbageMemo.new(roots, max, count, max_hash, garbage, memo.walked_at)
      end
    end

    # One consistent read of the store for the memo's several queries: a
    # deferred transaction on one connection, so a writer committing in
    # between cannot make the root set and the rowids disagree. Inside a
    # caller's window the window already is that snapshot.
    private def with_snapshot(& : DB::Connection -> T) : T forall T
      session = @db
      return yield session if session.is_a?(DB::Connection)
      session.using_connection do |conn|
        conn.exec("BEGIN")
        begin
          yield conn
        ensure
          conn.exec("COMMIT")
        end
      end
    end

    # How many objects no root reaches. The subtraction `#garbage_bytes`
    # used before #573; nothing asks it on the autosave path.
    def garbage_count : Int64
      @db.scalar(<<-SQL).as(Int64)
        #{REACHABLE_CTE}
        SELECT (SELECT COUNT(*) FROM objects)
             - (SELECT COUNT(*) FROM reachable r JOIN objects o ON o.hash = r.hash)
        SQL
    end

    # Delete every unreached object. Returns how many went.
    #
    # ## An archived note's old versions (#538, Paul 2026-12-25)
    #
    # An archive reads no history; this is where its old versions go. A
    # delta names its base through an edge, and reachability follows edges,
    # so a held delta keeps its whole chain of older versions, which
    # nothing else may name. For an archived note, such a delta is first
    # rewritten as a full list (ADR-0063). One whose base something else
    # holds is left as it is: rewriting it would free nothing and store
    # more. The same walk finds both and the garbage (`#gc_hold_archived`).
    #
    # Deleting rows does not shrink a SQLite file — it moves pages onto the
    # freelist — so this is only half an answer on its own and is called
    # from inside `Database#compact!`, immediately before the `VACUUM`
    # that turns those pages back into bytes. See ADR-0014 and the
    # ADR-0016 addendum for why it is composed that way rather than run on
    # a schedule of its own.
    #
    # `object_edges` follows its parent by `ON DELETE CASCADE`.
    #
    # ## In batches, so no other writer waits long (plan 247, COMPACTMCP)
    #
    # This was one `DELETE`, holding the write lock while it walked the
    # whole store: 3.9 s on a copy of burl.burl with 66.6 MB of garbage
    # (2026-11-27), against another writer's 5 s `busy_timeout`. Now the
    # walk is a read, and the deletes are batches of `batch` objects, each
    # its own short write transaction (burl-coordinator's ruling,
    # 2026-11-27).
    #
    # **Why a batch can trust a walk it did not make.** Between two batches
    # another process can commit, and `#compact!`'s flock does not stop it:
    # `#store` and every other object write (`import.cr`'s and `fork.cr`'s
    # `INSERT OR IGNORE`, each root write here) run in an ordinary write
    # transaction and take no flock, only `#save` and `#compact!` do. Such
    # a commit can bring an object back to life: a store of identical
    # bytes keeps the existing row and points a new root at it. So every
    # batch begins by reading `PRAGMA data_version`, which moves exactly
    # when another connection has committed, and if it moved since the
    # walk, the batch deletes nothing and the walk is done again. One
    # pinned connection throughout, as that number is one connection's.
    #
    # **Parents before children.** Each batch takes only objects that no
    # remaining garbage object points at (`indeg` 0), so no deleted object
    # ever leaves an edge pointing at it. A writer that resurrects a
    # garbage object between batches therefore resurrects a whole subtree:
    # the walk after it finds nothing missing below.
    #
    # **A batch is bounded by rows, not objects.** Deleting an object also
    # deletes its edges (the cascade), and a note object can have thousands.
    # 500 objects a batch was 0.73 s median and 0.95 s at worst on that copy,
    # about 87,000 edge rows each. So a batch takes objects until it holds
    # `batch` rows, counting each object and its edges, and always at least
    # one object.
    #
    # Inside a caller's transaction (a `Connection` session) it keeps the
    # single statement, which is atomic there already.
    #
    # `on_batch` runs after each committed batch with the seconds that
    # batch held the write lock, for a spec and a measurement.
    GC_BATCH = 20_000

    def gc!(batch : Int32 = GC_BATCH, on_batch : Proc(Float64, Nil)? = nil) : Int64
      forget_garbage_memo!
      session = @db
      return gc_in_one_statement! unless session.is_a?(DB::Database)
      deleted = 0_i64
      session.using_connection do |conn|
        begin
          loop do
            version, flat = gc_mark!(conn)
            next unless gc_flatten!(conn, version, flat)
            swept, restart = gc_sweep!(conn, version, batch, on_batch)
            deleted += swept
            break unless restart
          end
        ensure
          gc_drop_temp_tables(conn)
        end
      end
      deleted
    end

    private GC_TEMP_TABLES = %w(gc_g gc_in gc_batch gc_kids gc_reach gc_archived gc_prefix)

    # Never raises: on the way out of a refused batch it must not replace
    # the refusal. A statement left active by that refusal would make a
    # DROP fail with SQLITE_LOCKED, so every statement is reset first, as
    # `WriteTransaction` does after a refusal (#319). A table left behind
    # is a temp table, gone when the connection closes, and the next mark
    # drops it before making it again.
    private def gc_drop_temp_tables(conn : DB::Connection) : Nil
      if conn.is_a?(SQLite3::Connection)
        handle = conn.to_unsafe
        stmt = LibSQLite3.next_stmt(handle, Pointer(Void).null.as(LibSQLite3::Statement))
        until stmt.null?
          LibSQLite3.reset(stmt)
          stmt = LibSQLite3.next_stmt(handle, stmt)
        end
      end
      GC_TEMP_TABLES.each { |t| conn.exec "DROP TABLE IF EXISTS temp.#{t}" }
    rescue SQLite3::Exception
    end

    # The garbage, as `temp.gc_g`, with each object's count of edges from
    # other garbage (`indeg`) and its rows: itself and its own edges
    # (`rows`). Answers the `data_version` the walk saw, and the deltas of
    # archived notes to rewrite before anything is deleted.
    private def gc_mark!(conn : DB::Connection) : {Int64, Array(Bytes)}
      gc_drop_temp_tables(conn)
      conn.exec "CREATE TEMP TABLE gc_g (hash BLOB PRIMARY KEY, indeg INTEGER NOT NULL DEFAULT 0, " \
                "rows INTEGER NOT NULL DEFAULT 1) WITHOUT ROWID"
      conn.exec "CREATE TEMP TABLE gc_batch (hash BLOB PRIMARY KEY) WITHOUT ROWID"
      # Every read of `object_edges` here is a `CROSS JOIN` from a temp
      # table, which fixes SQLite's join order: a plain `JOIN` planned
      # `SCAN e`, the whole edge table, and cost 0.65 s a batch (33 s of
      # 36 on a copy of burl.burl). From the temp side it is one primary
      # key search per parent.
      conn.exec "CREATE TEMP TABLE gc_kids (hash BLOB PRIMARY KEY, n INTEGER NOT NULL) WITHOUT ROWID"
      conn.exec "CREATE TEMP TABLE gc_in (hash BLOB PRIMARY KEY, n INTEGER NOT NULL) WITHOUT ROWID"
      # One read transaction, so the version is the walk's. Writing only
      # temp tables, it takes no write lock on the notebook.
      conn.exec "BEGIN"
      begin
        deltas = gc_archived_deltas(conn)
        flat = [] of Bytes
        if deltas.empty?
          conn.exec "#{REACHABLE_CTE} INSERT INTO temp.gc_g (hash) " \
                    "SELECT hash FROM objects WHERE hash NOT IN (SELECT hash FROM reachable)"
        else
          flat = gc_hold_archived(conn, deltas)
          conn.exec "INSERT INTO temp.gc_g (hash) " \
                    "SELECT hash FROM objects WHERE hash NOT IN (SELECT hash FROM temp.gc_reach)"
        end
        version = conn.scalar("PRAGMA data_version").as(Int64)
        conn.exec "INSERT INTO temp.gc_in SELECT e.child_hash, count(*) " \
                  "FROM temp.gc_g p CROSS JOIN object_edges e ON e.parent_hash = p.hash " \
                  "WHERE e.child_hash IN (SELECT hash FROM temp.gc_g) GROUP BY e.child_hash"
        conn.exec "UPDATE temp.gc_g SET indeg = i.n FROM temp.gc_in i WHERE i.hash = gc_g.hash"
        conn.exec "DELETE FROM temp.gc_in"
        conn.exec "INSERT INTO temp.gc_in SELECT e.parent_hash, count(*) " \
                  "FROM temp.gc_g p CROSS JOIN object_edges e ON e.parent_hash = p.hash GROUP BY e.parent_hash"
        conn.exec "UPDATE temp.gc_g SET rows = 1 + i.n FROM temp.gc_in i WHERE i.hash = gc_g.hash"
        conn.exec "COMMIT"
        {version, flat}
      rescue ex
        gc_rollback(conn)
        raise ex
      end
    end

    # The versions of archived notes stored as deltas, from one scan of
    # the note objects. Empty, at the cost of one query, when the notebook
    # holds no archived note.
    private def gc_archived_deltas(conn : DB::Connection) : Set(Bytes)
      deltas = Set(Bytes).new
      stable_ids = conn.query_all("SELECT stable_id FROM notes WHERE archived = 1", as: String)
      return deltas if stable_ids.empty?
      conn.exec "CREATE TEMP TABLE gc_prefix (prefix TEXT PRIMARY KEY) WITHOUT ROWID"
      lengths = Set(Int32).new
      stable_ids.each do |stable_id|
        Merkle.note_prefixes(stable_id).each do |prefix|
          lengths << prefix.bytesize
          conn.exec "INSERT OR IGNORE INTO temp.gc_prefix (prefix) VALUES (?)", prefix
        end
      end
      # A prefix is matched as `#note_object_hashes` matches it, looked up
      # in a set rather than tested one at a time.
      tests = lengths.map { |length| "substr(o.body, 1, #{length}) IN (SELECT prefix FROM temp.gc_prefix)" }
      conn.query_each("SELECT o.hash FROM objects o WHERE o.kind = 'note' AND (#{tests.join(" OR ")}) " \
                      "AND EXISTS (SELECT 1 FROM object_edges e WHERE e.parent_hash = o.hash AND e.seq = -1)") do |rs|
        deltas << rs.read(Bytes)
      end
      deltas
    end

    # Fills `temp.gc_reach` with what is reachable once the deltas this
    # answers are rewritten as full lists. The walk does not follow the
    # base edge of an archived note's delta. For each such delta it
    # reaches, a base reached some other way keeps the delta; otherwise
    # the delta is to be rewritten, and the walk follows its full list.
    # Those are the notes' few held versions, so that second part is small.
    private def gc_hold_archived(conn : DB::Connection, deltas : Set(Bytes)) : Array(Bytes)
      conn.exec "CREATE TEMP TABLE gc_reach (hash BLOB PRIMARY KEY) WITHOUT ROWID"
      conn.exec "CREATE TEMP TABLE gc_archived (hash BLOB PRIMARY KEY) WITHOUT ROWID"
      deltas.each { |hash| conn.exec "INSERT INTO temp.gc_archived (hash) VALUES (?)", hash }
      conn.exec <<-SQL
        #{REACHABLE_OPEN}
          WHERE NOT (e.seq = -1 AND e.parent_hash IN (SELECT hash FROM temp.gc_archived))
        )
        INSERT OR IGNORE INTO temp.gc_reach SELECT hash FROM reachable WHERE hash IS NOT NULL
        SQL

      flat = [] of Bytes
      frontier = [] of Bytes
      held = conn.query_all("SELECT hash FROM temp.gc_archived WHERE hash IN (SELECT hash FROM temp.gc_reach)", as: Bytes)
      held.each { |hash| gc_follow_delta(conn, hash, flat, frontier) }
      until frontier.empty?
        hash = frontier.pop
        next if conn.exec("INSERT OR IGNORE INTO temp.gc_reach (hash) VALUES (?)", hash).rows_affected == 0
        if deltas.includes?(hash)
          gc_follow_delta(conn, hash, flat, frontier)
        else
          conn.query_each("SELECT child_hash FROM object_edges WHERE parent_hash = ?", hash) { |rs| frontier << rs.read(Bytes) }
        end
      end
      flat
    end

    # What a reached delta of an archived note adds to the walk.
    private def gc_follow_delta(conn : DB::Connection, hash : Bytes, flat : Array(Bytes), frontier : Array(Bytes)) : Nil
      base_held = conn.query_one?("SELECT 1 FROM object_edges e JOIN temp.gc_reach r ON r.hash = e.child_hash " \
                                  "WHERE e.parent_hash = ? AND e.seq = -1", hash, as: Int32)
      if base_held
        conn.query_each("SELECT child_hash FROM object_edges WHERE parent_hash = ? AND seq >= 0", hash) { |rs| frontier << rs.read(Bytes) }
      else
        begin
          list = EdgeLists.resolve(conn, hash)
        rescue EdgeLists::Damaged
          # Left as it stands and followed by its edges, base included:
          # one unreadable version must not stop every compaction.
          conn.query_each("SELECT child_hash FROM object_edges WHERE parent_hash = ?", hash) { |rs| frontier << rs.read(Bytes) }
          return
        end
        flat << hash
        frontier.concat(list)
      end
    end

    # How many deltas `#gc_flatten!` rewrites in one write transaction.
    GC_FLATTEN_BATCH = 50

    # Rewrites `flat` as full lists, before the sweep, in short write
    # transactions. Each checks `data_version` as a batch of the sweep
    # does; false means another connection committed, so walk again.
    private def gc_flatten!(conn : DB::Connection, version : Int64, flat : Array(Bytes)) : Bool
      flat.each_slice(GC_FLATTEN_BATCH) do |slice|
        gc_begin_immediate(conn)
        begin
          if conn.scalar("PRAGMA data_version").as(Int64) != version
            gc_rollback(conn)
            return false
          end
          EdgeLists.write_in_full!(conn, slice)
          conn.exec "COMMIT"
        rescue ex
          gc_rollback(conn)
          raise ex
        end
      end
      true
    end

    # Deletes `temp.gc_g` top-down, `batch` rows at a time. Answers how many
    # objects went and whether another connection committed, so the walk
    # must be redone.
    private def gc_sweep!(conn : DB::Connection, version : Int64, batch : Int32,
                          on_batch : Proc(Float64, Nil)?) : {Int64, Bool}
      deleted = 0_i64
      loop do
        conn.exec "DELETE FROM temp.gc_batch"
        conn.exec "INSERT INTO temp.gc_batch SELECT hash FROM (" \
                  "SELECT hash, sum(rows) OVER (ORDER BY hash ROWS UNBOUNDED PRECEDING) AS upto, " \
                  "ROW_NUMBER() OVER (ORDER BY hash) AS rn FROM temp.gc_g WHERE indeg = 0" \
                  ") WHERE upto <= ? OR rn = 1", batch
        return {deleted, false} if conn.scalar("SELECT count(*) FROM temp.gc_batch").as(Int64).zero?
        # The batch's children inside the garbage, read before their edges
        # cascade away. A commit in between is caught by the version below.
        conn.exec "DELETE FROM temp.gc_kids"
        conn.exec "INSERT INTO temp.gc_kids SELECT e.child_hash, count(*) FROM temp.gc_batch b " \
                  "CROSS JOIN object_edges e ON e.parent_hash = b.hash " \
                  "WHERE e.child_hash IN (SELECT hash FROM temp.gc_g) GROUP BY e.child_hash"
        locked_at = Time.instant
        gc_begin_immediate(conn)
        begin
          if conn.scalar("PRAGMA data_version").as(Int64) != version
            gc_rollback(conn)
            return {deleted, true}
          end
          conn.exec "INSERT INTO object_delete_allowed DEFAULT VALUES"
          deleted += conn.exec("DELETE FROM objects WHERE hash IN (SELECT hash FROM temp.gc_batch)").rows_affected
          conn.exec "DELETE FROM object_delete_allowed"
          conn.exec "COMMIT"
        rescue ex
          gc_rollback(conn)
          raise ex
        end
        locked = (Time.instant - locked_at).total_seconds
        conn.exec "DELETE FROM temp.gc_g WHERE hash IN (SELECT hash FROM temp.gc_batch)"
        conn.exec "UPDATE temp.gc_g SET indeg = indeg - k.n FROM temp.gc_kids k WHERE k.hash = gc_g.hash"
        on_batch.try(&.call(locked))
      end
    end

    # `WriteTransaction.open`'s refusal, on this pinned connection: a held
    # lock is a `WriteRefused`, which `Serve::Compaction.run` answers as a
    # deferral.
    private def gc_begin_immediate(conn : DB::Connection) : Nil
      conn.exec "BEGIN IMMEDIATE"
    rescue ex : SQLite3::Exception
      raise ex unless (ex.code & 0xff) == Database::SQLITE_BUSY
      raise WriteRefused.new(ex)
    end

    private def gc_rollback(conn : DB::Connection) : Nil
      conn.exec "ROLLBACK"
    rescue SQLite3::Exception
      # Nothing was open to roll back.
    end

    # The form before plan 247, for a caller already inside a transaction. It
    # rewrites no delta; compaction never takes it.
    private def gc_in_one_statement! : Int64
      deleting_objects do
        @db.exec(<<-SQL).rows_affected
          #{REACHABLE_CTE}
          DELETE FROM objects WHERE hash NOT IN (SELECT hash FROM reachable)
          SQL
      end
    end

    # Every object in this store that is a version of the note named by
    # `stable_id` -- its current one and every older one still present.
    #
    # Matched on a **prefix of the body** rather than through a table,
    # because there is no table: `note_hashes` maps a note to the *one*
    # hash it is at now, and an older version is only a row in `objects`
    # whose bytes happen to begin with this note's identity.
    #
    # The prefix is exact rather than a `LIKE` pattern, and that is the
    # whole reason this is safe. `#serialize_note` writes the tag and
    # then the stable id, both as netstrings, so a v7 note object opens
    # with precisely `12:burl-note-v7,32:<sid>,` -- a fixed 52 bytes
    # that no other note's object can begin with and that no field
    # further along can forge, since every field is length-prefixed.
    # Built from `NOTE_TAG` rather than spelled out, so the day the tag
    # moves this moves with it.
    def note_object_hashes(stable_id : String) : Array(String)
      prefixes = Merkle.note_prefixes(stable_id)
      clause = "(#{Array.new(prefixes.size, PREFIX_TEST).join(" OR ")})"
      args = Merkle.prefix_args(prefixes)
      @db.query_all("SELECT hash FROM objects WHERE kind = 'note' AND #{clause}",
        args: args, as: Bytes).map { |bin| Merkle.hex(bin) }
    end

    # ADR-0052's delete guard, opened for one statement. `schema.sql`'s
    # `objects_keep_annotated` refuses to delete a v8 note or an
    # annotation object unless a row is in `object_delete_allowed`, so an
    # OLDER build -- which cannot read those objects and would sweep them
    # as superseded on a bare open (measured against 1.59.0) -- aborts
    # instead. This build's collector puts the row in and takes it out
    # **inside their own transaction**, so a crash between the two rolls
    # back to guarded. `Migrate`'s drop never calls this: if this build
    # ever judged a current object superseded, the guard refuses rather
    # than deletes.
    #
    # **The reset is an `ensure`** (burl-ff, 2026-10-05). Inside an outer
    # transaction -- `#transactional` only yields when `@db` is already a
    # connection, as for a caller of `#gc!` that owns one -- a raise here does
    # not roll anything back by itself, and a caller that rescued and then
    # committed would commit the row and disarm the guard for good.
    private def deleting_objects(&block : -> T) : T forall T
      @db.exec "INSERT INTO object_delete_allowed DEFAULT VALUES"
      begin
        block.call
      ensure
        @db.exec "DELETE FROM object_delete_allowed"
      end
    end
  end
end

require "./merkle_diff"

require "./edge_lists"
