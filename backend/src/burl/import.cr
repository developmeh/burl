require "db"
require "uuid"
require "./database"
require "./conflict_answers"
require "./private_temp"
require "./merkle"
require "./edge_lists"
require "./merkle_diff"
require "./diff3"
require "./decor_drain"
require "./file_settings_strands"
require "./table_remap"
require "./board_merge"
require "./table_cells"
require "./sort_key"
require "./device_id"
require "./notes"
require "./migrate"
# #563, ADR-0044 §1: `burl.import.report` and `burl.import.apply`.
# **Counts only** -- see `.note_report` and `.note_result` at the bottom
# of this file for what a drain is allowed to say out loud.
require "./trace_db"

module Burl
  # The reintegration engine (#149, ADR-0026): drain a published copy's
  # changes back into the database that published it.
  #
  # ## The shape of a drain
  #
  # Both copy-out verbs stamp both files with a `copy_id`, a
  # `published_copies` row each, and a `fork:<copy_id>` pin on the root
  # they parted at. A drain of such a copy never guesses its base: it is
  # the pinned fork root on the first drain, and the recorded
  # `consumed_root` on every drain after — the state of *theirs* that the
  # previous drain consumed, which is the last state both sides provably
  # agreed on.
  #
  # ## Which lineage, when theirs claims several (#218, #219)
  #
  # A copy is a `VACUUM INTO` of its source, so it inherits every
  # `published_copies` row the source held and `Database.mark_as_copy`
  # flips only the newly-minted id. A copy of a copy therefore says
  # `is_copy = 1` about *two* lineages, and both are true — it really is
  # the copy in both. Home does not have to pick between them, and
  # `ambiguous source` (which is what this used to refuse with) was
  # never home's question anyway. Home asks the only one it can answer
  # from its own rows: **which of these did I publish** — its own
  # `published_copies` at `is_copy = 0`. What is left over is a sibling
  # or a stranger, and goes to `.discover_base` below like any other
  # unstamped bytes.
  #
  # The `is_copy = 0` half is load-bearing on its own (#219). Home's row
  # for a lineage can be its own `is_copy = 1` row — the record of home
  # being somebody *else's* copy — and every `published_copies` lookup
  # and update here has to say which side it means, or a drain writes
  # home-side bookkeeping onto home's copy-side row: `consumed_root`
  # stamped and `fork:<copy_id>` advanced onto the pin that is home's
  # only link back to the database that published it. That failure is
  # silent at the time and refuses a drain weeks later.
  #
  # ## The base when nothing stamped one (#195)
  #
  # A `.burl` copied outside burl — `cp`, a file manager, a sync folder —
  # carries no stamp, and refusing it said the wrong thing: how the bytes
  # were copied is not something the file records, and it is not what
  # makes a base knowable. So the stamp is a **fast path**, not the
  # precondition. With no `copy_id` that resolves here, `.discover_base`
  # takes the newest tree both files *name* — `merkle_roots` against
  # `theirs.merkle_roots`, root hashes and nothing else — and refuses
  # only when that is genuinely empty.
  #
  # Two things that follow are worth stating where they are easy to
  # break. The discovery reads root hashes **before** the adoption
  # below, because a refusal must not be a write. And a discovered drain
  # has no id to key a re-drain on, so it keys on the tree: the apply
  # pins theirs' drained root, which is then a root both files name, and
  # the next drain of the same bytes discovers *it* and stops at
  # `nothing_to_do`.
  #
  # What discovery does not reach is stated with it, because it is the
  # honest shape of the feature: both files must still *name* the tree
  # they parted at. A copy whose divergence is pure edits and creates
  # retains nothing (retention fires on destructive writes, #153), and
  # then neither file names the fork tree even though both stores still
  # hold the object — measured, and left refusing.
  #
  # ## Which *file*, once the lineage is settled (#224)
  #
  # The join above settles a lineage, correctly. It does not settle a
  # **file**, and the stamped fast path is about a file: home's record
  # says where *the copy it published* stands, and since #218 a lineage
  # is a set of files — the copy, every `VACUUM INTO` of it, every `cp`
  # of it, all carrying the same row, the same `fork:<copy_id>` pin, and
  # after a drain the same `consumed_root` home wrote back. Whatever
  # home stamps into a file is copied along with the file, so **home
  # cannot prove which file it published.** Two byte-identical `.burl`
  # files are the same file, and `cp` makes two of them.
  #
  # What home can prove is which trees a file holds, and that is enough,
  # because the stamp only ever mattered as a claim about trees. Two
  # gates in `.read_source`, one per claim the stamp makes: theirs must
  # not be provably a *descendant* of the copy (it claims to be the copy
  # in a lineage home holds no row for, which only a copy-out downstream
  # of home could have minted), and theirs must **name** the tree home
  # recorded this lineage standing at. Failing either is not a refusal —
  # `copy_id` drops and the drain becomes a discovery, which is the
  # mechanism #195 already built for a file home did not stamp.
  #
  # Both halves matter and neither is redundant. The first catches the
  # generation-2 copy before home's record is ever falsified; the second
  # catches the `cp` sibling, which is *not* detectable and whose drain
  # therefore does advance home's record — and stops the next drain of
  # the real copy from reading a root it has never held, diffing from
  # it, and reverting everything the sibling contributed. That was #224,
  # and it was silent at both ends.
  #
  # The source is opened by copying it to a scratch file and attaching
  # *that*: the original is never opened writable by the merge itself
  # (ADR-0017 makes published copies read-only to their consumers), and
  # the scratch is also where an older-schema source is migrated forward
  # before being read. Theirs' `objects`/`object_edges` are adopted into
  # the home store wholesale — content-addressed, so `INSERT OR IGNORE`
  # is exact — which both lets `Merkle::Diff` run entirely inside one
  # store and keeps every hash a queued conflict names resolvable at
  # home. Theirs' `notes` and `blocks` **rows** are buffered besides,
  # because note objects deliberately carry no ordinals and the block
  # pass needs theirs' ordinals for the blocks it inserts.
  #
  # ## What merges, what queues (the tiers)
  #
  # Tree first, matched by stable id: a note changed on one side takes
  # that side's fields; fields changed on both sides merge per field; a
  # scalar field (title, parent, format, icon, note-level rich spans,
  # sort key) changed differently on both sides keeps **mine** and
  # queues theirs, with the *note's* stable id standing in
  # `block_stable_id` — a documented convention, safe because both
  # namespaces are UUID hex and cannot collide. Deletion loses to edit,
  # in both directions, at both the tree and the block level: ADR-0016
  # §6 states the rule for trees, and the block rule is kept identical
  # here rather than deciding the same question twice. At both levels a
  # move or reorder alone is not an edit, so a deletion wins over it
  # (Paul, 2026-10-31: "Deletion wins"; `Change#placement_only?`).
  #
  # Bodies merge block by block (blocks are lines, #40): a block changed
  # on one side takes that side; changed on both, `Diff3` merges
  # character regions within the line, and an overlap — or a rich-spans
  # carve-out, where either side carries formatting whose spans no text
  # merge could reposition — queues the block with **mine kept in
  # place**.
  #
  # A block's *order* is a separate change from its text, and since #357
  # it is decided separately. Ordinals are fractional sort keys that the
  # base objects deliberately do not carry, but a note object's block
  # hash list **is** a sequence, so the base's ordering is knowable and
  # the same three-way test the scalars get applies: theirs' ordinals are
  # taken when theirs reordered the note and mine did not, mine's stand
  # otherwise. A note both sides reordered keeps mine's order and is
  # *reported* rather than queued — `merge_conflicts` stores objects,
  # block objects carry no key, and a row for an ordinal-only divergence
  # would show a person the same string twice and resolve to nothing.
  # `Pass#adopt_theirs_order?` argues that at length. Before #357 mine's
  # ordinal simply won, always, and a reorder on theirs racing any edit
  # at home was discarded with `conflicts=0`.
  #
  # A conflict never blocks the drain: the queue is the
  # resolution surface, and a second import while conflicts are pending
  # simply queues more rows under its own import id (`UNIQUE (import_id,
  # block_stable_id)` is why the queue is keyed on both).
  #
  # ## The pin advance, and the trap it steps around
  #
  # After a drain the fork pin advances to **theirs' drained root** —
  # `consumed_root` — and deliberately *not* to the merged root. The
  # merged root is not an ancestor of theirs: diffing the next drain
  # against it would read every home-side change since the fork as a
  # theirs-side deletion, and the second drain would quietly delete this
  # database's own work. Theirs' state at this drain is in home already
  # (conflicts parked in the queue aside), so it is the true last-agreed
  # state and the only correct base for the next drain.
  #
  # "The next drain" means the next drain *of this file*, and #224 is
  # what happens when that goes unsaid: the pin and `consumed_root` name
  # a lineage, several files can present one, and the state one of them
  # drained from is not a state the others ever held. The advance stays
  # exactly as it is — home has no way to know it is talking to a
  # different file, and refusing every drain it cannot place would break
  # `cp` (#195) for a case that is usually not happening. What changed is
  # that the record is *checked against the file in front of it* before
  # it is read, in `.read_source`'s second gate.
  #
  # Every hash a queued conflict names stays reachable, and since #361
  # the thing that makes that true is **the queue itself**:
  # `Merkle::REACHABLE_CTE` treats an unresolved `merge_conflicts` row as
  # a garbage-collection root and walks its three hashes. This paragraph
  # used to claim mine was covered by the `history` root the apply
  # retains — and mine *is* in that tree, but a history root is pruned by
  # `Database#compact!`'s retention policy, which knows nothing about a
  # pending conflict. Edit the block again so mine leaves the live tree,
  # let retention expire, compact, and reading the queue raised
  # `no object <hash>`.
  #
  # The two import-tied pins below are unchanged, and still written only
  # when the import queued anything. What they are *for* is narrower than
  # this paragraph used to say: keeping the whole base and theirs trees
  # around for `Checkout` to unwind an import against, and nothing else
  # (#375). Revert removes them with the import's queue;
  # `Conflicts.retire_pins_if_drained` retires them when the last
  # conflict resolves. The retained `history` root still makes the whole
  # import revertible, which is its actual job (see `Checkout`).
  #
  # A **discovered** source's consumed root (#195) is a third pin,
  # `import:<id>:consumed`, written on every discovered drain whether it
  # queued anything or not. It used to be `import:<id>:theirs` wearing a
  # second hat, and #375 is what that cost: the conflict retirement above
  # spent a record that had nothing to do with conflicts. Since #392 it
  # **advances** rather than accumulating — the drain that finds a
  # consumed record as its base supersedes it, so a source has one
  # retained tree rather than one per drain — and a record nothing ever
  # supersedes ages out on `Database::CONSUMED_KEEP_DAYS`. Its lifetime,
  # and everything else's, is tabulated in
  # `Conflicts.retire_pins_if_drained`.
  #
  # ## The dry run
  #
  # `.report` answers "what would this do" without writing to either
  # file, and it answers it by **doing the drain on a throwaway mirror of
  # home and looking at what happened**. That is the whole design, and it
  # is a deliberate rejection of the obvious alternative: a second differ
  # that re-derives the tiers above and reports its own opinion. Such a
  # differ would agree with `.apply!` on the day it was written and drift
  # from it on the first tier anybody edited, and a preview that
  # disagrees with the drain it previews is worse than no preview — a
  # person acts on it.
  #
  # So the two verbs share every decision: the same `.check_source_file!`
  # and `.prepare` gates, the same `.plan`, the same `Pass#apply!`. What
  # `.report` adds is a before/after snapshot of `notes` and of the
  # blocks the plan touches, and a plain row comparison over the two —
  # which cannot drift, because it observes the result rather than
  # predicting it. What it skips is bookkeeping that changes nothing
  # about *what* the merge does: the retained history root, the `imports`
  # row, the rebuild, the pin advance, the consumed records, and the
  # post-commit `sync_links!` (which reconciles the `links` table only —
  # it never rewrites a body, so the rows the report describes are the
  # rows the apply lands).
  #
  # The mirror is made with `VACUUM INTO`, the same read-only
  # whole-database copy `Database#save_copy_to` is built on: home is only
  # ever read, and every write the dry run makes — the object adoption
  # included, which is a write and is why running this against home
  # itself was never an option — lands in a file that is deleted before
  # `.report` returns.
  module Import
    class Error < Exception
    end

    # A precondition refused before anything was written. The message
    # names the gate; nothing about the database changed.
    class Refused < Error
    end

    # A refusal because the file shares no history with this database's, so
    # nothing can merge: it was not forked from here, or its fork pin
    # disagrees. Its own class so `Serve::Host` can name the kind to a
    # phone (FIX B3, REVIEW 1628), which offers a fresh copy instead of
    # pairing. A base missing from this store is a damaged store, not this.
    class NoCommonRoot < Refused
    end

    # What a drain did. `nothing_to_do` is the friendly non-event — the
    # copy is already consumed at exactly this state — and `detail` then
    # names the import that consumed it.
    #
    # `reorders_declined` counts the notes whose theirs-side block
    # ordering the drain did not take, because mine had reordered the
    # same note too (#357). It is deliberately *not* folded into
    # `conflict_count`: nothing was queued and there is nothing for
    # anybody to resolve, and a count that moved would make
    # `conflict_count.zero?` — which every caller reads as "clean" —
    # start meaning something else. It is here so that "a change was
    # dropped" is a thing the drain says out loud rather than a thing a
    # person discovers later. See `Pass#adopt_theirs_order?`.
    record Result,
      import_id : String?,
      merged_root : String?,
      conflict_count : Int32,
      nothing_to_do : Bool = false,
      detail : String? = nil,
      reorders_declined : Int32 = 0,
      # ADR-0040 §6: the file's pins whose value or presence the drain
      # changed, as `Report#settings_count` predicts.
      settings_carried : Int32 = 0,
      # #450: `Report#notes.size`, `#block_change_count`, `#attachment_count` and
      # `#attachment_bytes` for the drain that happened, described by the
      # same `Import.describe_pass` at the same points. With no write in
      # between they equal the preview's; a difference is the gap a write
      # that landed between preview and apply made.
      note_count : Int32 = 0,
      block_count : Int32 = 0,
      attachment_count : Int32 = 0,
      attachment_bytes : Int64 = 0_i64,
      # Plan 430 slice 6: the `recipe_runs` rows the drain added, as
      # `Report#runs` predicts. A drain whose only difference is these is
      # not `nothing_to_do`.
      runs_carried : Int32 = 0,
      # Plan 2052 PHONEQUEUE P3: home's pending write conflicts the drain
      # stamped with theirs' answers. A drain whose only difference is
      # these is not `nothing_to_do` either.
      answers_stamped : Int32 = 0,
      # DESIGN 2085: theirs' answers to lines home had already answered
      # differently, each now a pending write conflict here. Not
      # `nothing_to_do` either.
      answers_conflicted : Int32 = 0,
      # Plan 1857 FORKDECOR: the decoration changes the drain made, as
      # `Report#decoration` predicts. A fork that changed only its
      # decoration has an unmoved tree, and is not `nothing_to_do`.
      decoration_changed : Int32 = 0

    # One note a drain would touch, in the vocabulary of the tree rather
    # than of the merge — this is read by a person deciding whether to
    # drain, not by anything that has to act on it.
    #
    # `kind` is one of:
    #
    # - `"created"` — the note is not here and would arrive (theirs added
    #   it, or theirs edited one mine deleted and edit beats deletion).
    # - `"deleted"` — theirs' deletion stands and the note goes away.
    # - `"moved"` — its place changed: a new parent, or a new sort key
    #   among the same siblings. One kind for both because a reorder and
    #   a re-parent are the same sentence to a reader ("it is somewhere
    #   else now"), and `Merkle::Diff::Change` already splits them for
    #   anyone who needs the distinction.
    # - `"renamed"` — its title changed. burl's verb for that is
    #   `Notes#rename` and this is the same event.
    # - `"retitled"` — its title *line* changed some other way: icon,
    #   format or extension. Grouped rather than given a kind each because
    #   they are one thing to a reader — how the note presents itself in
    #   the tree — and because none of them is worth a line of its own in
    #   a preview.
    # - `"restyled"` — the copy really restyled the note's text (bold,
    #   italic, colour: `notes.rich_spans`, offsets into the body, not the
    #   title). It was `"retitled"` until Paul ruled otherwise on plan 280
    #   (2026-11-22): the styling is on the body, and a row saying the
    #   title changed sends a reader looking for a title that did not.
    #
    # A note that changed in several of these ways gets several rows: the
    # kinds are facts about the note, not a classification of it, and
    # collapsing "moved and renamed" into one row would have to pick
    # which half to drop.
    record NoteChange,
      stable_id : String,
      title : String,
      kind : String

    # One block a drain would touch, and — for `"conflict"` — one row it
    # would queue.
    #
    # `kind` is one of `"added"`, `"removed"`, `"merged"` (the block ends
    # up with text neither side had, or with theirs' text taken cleanly —
    # either way nobody has to answer anything), `"moved"` (its place
    # among the note's surviving lines changes, because theirs reordered
    # them and mine did not — #357), `"declined"` (theirs reordered a
    # note mine had reordered too, so *this* order stands and theirs' is
    # dropped; one row per note, not per block), and `"conflict"` (the
    # drain would keep mine in place and park theirs in the queue).
    #
    # A block can be both `"merged"` and `"moved"`, and gets a row for
    # each, for `NoteChange`'s reason: the kinds are facts about the
    # block rather than a classification of it.
    #
    # A `"conflict"` row is deliberately *not* also a `"merged"` row: the
    # engine leaves mine's text exactly where it was, so as far as the
    # blocks table is concerned nothing changed, and the row exists to
    # say a question would be waiting.
    #
    # `block_stable_id` carries `Import`'s documented convention for a
    # note-scalar conflict, which has nowhere block-shaped to point at
    # and so parks the *note's* stable id there (see `Conflicts`). Such a
    # row's `preview` names the fields that disagree rather than quoting
    # text, because there is no block text to quote. A `"declined"` row
    # uses the same convention for the same reason: an ordering is a
    # property of the note, not of any one line in it.
    # `Report#block_change_count`'s rule, shared so `Result#block_count`
    # counts a drain's rows the way the preview's count line did (#450):
    # the footer after Apply quotes the preview's number back, and a
    # table row listed by two cells must not read as two lines there and
    # one in the panel.
    def self.block_change_count(blocks : Array(BlockChange)) : Int32
      blocks.count(&.cell.nil?) + blocks.compact_map { |b| b.cell && b.block_stable_id }.uniq!.size
    end

    record BlockChange,
      note_stable_id : String,
      note_title : String,
      block_stable_id : String,
      kind : String,
      preview : String,
      # The table cell this line is about, when a table row is listed by
      # cell (plan 1009, TABLE-RESOLVE, frame R1); `preview` then names
      # the row and the column. Nil for a whole line.
      cell : Int32? = nil

    # A fork, as the preview names it: the note it was forked from (home's
    # title, or the fork's if home deleted it), how many of home's notes
    # it carried, and how many of home's notes it did not.
    #
    # Its three sentences live here (plan 280 backlog) so the window's
    # preview, `burl-backend report`/`pull` and MCP `burl_merge_report`
    # say the same words; the window's `fork_line` and friends call these.
    record ForkSummary, note_title : String, carried : Int32, outside : Int32, linked_unidentified : Bool = false do
      # The line a fork's preview adds when its *Linked from home* folder
      # was not found (plan 412 F2b): the fork's moves and deletions of
      # linked notes are left out, and this says so.
      LINKED_UNIDENTIFIED = "linked notes: their moves and deletions are not brought home"

      # The file line, whole: `source - a fork of "X", N notes`.
      def line(source : String) : String
        "#{source} - a fork of \"#{note_title}\", #{ForkSummary.note_count(carried)}"
      end

      # The notes the fork did not carry, which no fork drain can change.
      def outside_line : String
        ForkSummary.outside_line(outside)
      end

      # The linked-unidentified line, or nil when the folder was found.
      def linked_line : String?
        linked_unidentified ? LINKED_UNIDENTIFIED : nil
      end

      def self.note_count(carried : Int32) : String
        carried == 1 ? "1 note" : "#{carried} notes"
      end

      def self.outside_line(outside : Int32) : String
        outside == 1 ? "the 1 note outside the fork is not touched" : "the #{outside} notes outside the fork are not touched"
      end
    end

    # What a drain would do, having done none of it.
    #
    # `base_root` and `theirs_root` are here because they are the two
    # facts that make the rest of the report checkable: the state both
    # sides last agreed on, and the state of theirs being drained. A
    # report that listed changes without saying what it diffed could not
    # be argued with.
    #
    # `base_name`, `base_kind` and `base_created_at` are the same fact
    # made legible (#430). A hash cannot be argued with either: it is
    # 64 characters that say nothing about *why* that tree was chosen,
    # and when the choice went wrong there was no surface anywhere --
    # CLI, MCP or app -- on which a person could have seen it. These
    # three are `Merkle#named_tree`'s answer for `base_root`: the name
    # and kind of the earliest row home holds for it, and home's clock
    # on that row. "the checkpoint your save made at 09:31" and "the
    # pin the drain of that copy left behind" are the two readings that
    # tell you whether the engine picked the tree you meant.
    #
    # Nilable because a `Report` is also built by hand -- `cli_spec`
    # constructs one to exercise `render_report`'s branches -- and
    # because a base whose row has since been pruned is a real state
    # this must render rather than raise on.
    #
    # `fork` is set when theirs is a fork (plan 412 F2): the preview names
    # the note it was forked from and says how many notes it carried and
    # how many it left alone, as the `fork-preview` frame draws it.
    record Report,
      copy_id : String?,
      base_root : String,
      theirs_root : String,
      nothing_to_do : Bool,
      detail : String?,
      notes : Array(NoteChange),
      blocks : Array(BlockChange),
      conflict_count : Int32,
      base_name : String? = nil,
      base_kind : String? = nil,
      base_created_at : String? = nil,
      fork : ForkSummary? = nil,
      attachment_count : Int32 = 0,
      attachment_bytes : Int64 = 0_i64,
      # ADR-0040 §6: each file setting the drain changes at home, with its
      # new value, or nil where it unpins one (plan 285 SETTINGSCOUNT).
      settings : Array({String, String?}) = [] of {String, String?},
      # Plan 412 F4a: each link half the drain brings that home lacks,
      # from the same list `Pass#apply!` unions, so the panel and Apply
      # cannot disagree.
      identity_links : Array(IdentityLink) = [] of IdentityLink,
      # Plan 430 slice 6 (ADR-0061): the `recipe_runs` rows the drain brings
      # that home lacks, from the same missing-rows question `Pass#apply!`
      # asks, so a drain whose only difference is a run is not "nothing to do".
      runs : Int32 = 0,
      # Plan 411 F4b (note 1862): each key revocation the drain brings that
      # would end a key (a row that does not verify, or whose revoker holds
      # no complete pair with the key it names, is in `revocations_arrived`
      # and has no row), and each arriving half set aside because its key
      # is ended here or in the same fork.
      identity_revocations : Array(IdentityRevocation) = [] of IdentityRevocation,
      revocations_arrived : Int32 = 0,
      identity_kept : Array(IdentityKept) = [] of IdentityKept,
      # Plan 1857 FORKDECOR: one row of words per decoration change, from
      # `DecorDrain.plan`, the plan `Pass#apply!` applies.
      decoration : Array(String) = [] of String do
      # Nothing would queue. Deliberately not "nothing would change":
      # most drains change a great deal and ask nothing, which is the
      # answer somebody hovering over the menu item wants.
      def clean? : Bool
        conflict_count.zero?
      end

      # Nothing would change at all. Weaker than `nothing_to_do`, and the
      # gap between them is real: theirs' root can have moved (so the
      # copy is not "already consumed") while every change on it is one
      # home already has or one mine's deletion outranks, and then there
      # is genuinely nothing to apply.
      #
      # A `"declined"` block row (#357) makes this false even though home
      # ends up byte-identical, and deliberately: `render_report` stops
      # at "nothing would change" and prints no lists, which would hide
      # the one line saying a reordering of theirs is being dropped.
      # "Nothing would change" and "nothing is worth saying" are not the
      # same claim, and this is the one place they come apart.
      def empty? : Bool
        notes.empty? && blocks.empty? && conflict_count.zero? && attachment_count.zero? &&
          settings_count.zero? && identity_links.empty? && runs.zero? &&
          revocations_arrived.zero? && identity_kept.empty?
      end

      # The preview's run-records line, nil when no run arrives.
      def runs_line : String?
        runs.zero? ? nil : "#{runs} run record(s)"
      end

      def link_statement_count : Int32
        identity_links.size
      end

      # The preview's statements line (`f4-fork-new-link`, mark 1), nil
      # when no link half or revocation arrives, so a plain fork draws what
      # it always did. Keys, alias certificates and attributions travel too
      # and are not counted: none changes who reads as this machine's.
      #
      # With a revocation it reads `0 link statement(s), 1 revocation(s)`
      # (frame f4b-p1). With only halves set aside because their key is
      # ended it reads `1 identity statement(s) ignored: key ended here`
      # (f4b-p3). A drain with both a kept half and a link half names the
      # link halves alone and lists the kept row under them: no frame
      # draws that mix.
      def identity_line : String?
        if revocations_arrived > 0
          "#{identity_links.size} link statement(s), #{revocations_arrived} revocation(s)"
        elsif identity_links.empty? && !identity_kept.empty?
          "#{identity_kept.size} identity statement(s) ignored: key ended here"
        elsif !identity_links.empty?
          "#{identity_links.size} link statement(s)"
        end
      end

      # The count line's "block change(s)": one per line listed, except
      # that a table row listed by cell counts once, however many of its
      # cells are listed (R1: a merged cell and a conflicting one in one
      # row read "1 block change(s)").
      def block_change_count : Int32
        Import.block_change_count(blocks)
      end

      # The preview's count line (ADR-0055 ruling 5), `3 attachments,
      # 12 MB`, or nil when the drain changes none. The UI draws it and the
      # CLI prints it, so both say the same words.
      def attachment_line : String?
        return nil if attachment_count.zero?
        "#{attachment_count} attachment#{attachment_count == 1 ? "" : "s"}, " \
        "#{Import.attachment_size(attachment_bytes)}"
      end

      def settings_count : Int32
        settings.size
      end

      # Each change as the preview names it: `font size 23`,
      # `wrap width unpinned` (`FileSettings.phrase`).
      def settings_phrases : Array(String)
        settings.map { |(key, value)| FileSettings.phrase(key, value) }
      end

      # The line under the counts (Paul, REVIEW 1542 Q1: named, with the
      # value), naming the first `shown` changes and counting the rest:
      # `2 file settings: font size 23, wrap width unpinned`, or
      # `5 file settings: font size 23, and 4 more`. nil when the drain
      # changes none, so the panel draws what it always did. The CLI
      # names them all; the window passes how many fit.
      def settings_line(shown : Int32 = settings.size) : String?
        return nil if settings.empty?
        head = "#{settings.size} file setting#{settings.size == 1 ? "" : "s"}"
        return head if shown < 1
        named = settings_phrases.first(shown).join(", ")
        rest = settings.size - {shown, settings.size}.min
        rest > 0 ? "#{head}: #{named}, and #{rest} more" : "#{head}: #{named}"
      end

      # The decoration head, `3 decoration changes:`, with each row under
      # it in the preview (frame `forkdecor-preview-both-changed.svg`).
      # nil when the drain changes no decoration.
      def decoration_line : String?
        return nil if decoration.empty?
        "#{decoration.size} decoration change#{decoration.size == 1 ? "" : "s"}:"
      end
    end

    # Theirs' rows, buffered while the scratch copy is attached. Note
    # objects carry everything else; these carry what they cannot —
    # block ordinals — plus the note rows keyed for parent-chain walks.
    record TheirNote,
      stable_id : String,
      parent_stable_id : String?,
      sort_key : String,
      title : String,
      format : String,
      extension : String?,
      icon : String?,
      rich_spans : String?,
      # Since #538, and the guard that made this non-optional is
      # `import_spec`'s walk over `SCALAR_FIELDS`: a peer-created note
      # whose archived state this struct did not carry would arrive at
      # home editable, which is the same two-halves-of-one-decision
      # split the propagation fixture found in the hash.
      archived : Bool,
      # ADR-0066, for the same reason: a deleted note from a peer arrives
      # deleted.
      deleted : Bool

    record TheirBlock,
      stable_id : String,
      ordinal : String,
      text : String,
      rich_spans : String?

    # One block row the apply will write.
    record BlockRow,
      stable_id : String,
      ordinal : String,
      text : String,
      rich_spans : String?

    # One queued conflict, before it has an import id.
    #
    # `preview` is the odd one out: it is never written to
    # `merge_conflicts`, which stores hashes precisely so that a row goes
    # on describing something as the blocks under it keep being edited
    # (see `Conflicts`). It is carried here because the queue's *author*
    # is the only place that has theirs' text and the differing field
    # names already in hand, and the dry-run report would otherwise have
    # to resolve three hashes back through the store to say one line —
    # for a row it is not going to write anyway. Nothing but `.report`
    # reads it.
    record Conflict,
      note_stable_id : String,
      block_stable_id : String,
      base_hash : String?,
      mine_hash : String?,
      theirs_hash : String,
      preview : String = "",
      # Which block set `block_stable_id` names (#525). Defaulted
      # because two of `Pass#queue`'s three call sites -- the scalar
      # collision and the cycle branch -- are about the note's own
      # fields and cannot be about either block set; only
      # `#queue_block` has a set to pass, and it passes its own.
      block_set : String = "body",
      # ADR-0055: `"attachment"` for an attachment row, which reads its
      # three hashes as note objects whatever `block_stable_id` says, and
      # the file it is about. Nil on every other row.
      kind : String? = nil,
      attachment : String? = nil,
      # The table cell a body row's conflict is about, by index in the
      # row (plan 1009, TABLE-RESOLVE). Nil for a whole line.
      cell : Int32? = nil

    # One note's hashed fields as a row, for the dry run's before/after
    # comparison. `Merkle::NoteObject`'s field set minus the child and
    # block hash lists, because those are the tree and the body and both
    # are reported by other means.
    record NoteState,
      stable_id : String,
      parent_stable_id : String?,
      sort_key : String,
      title : String,
      format : String,
      extension : String?,
      icon : String?,
      rich_spans : String?

    # Everything read out of the source while its scratch was attached.
    #
    # `copy_id` is nil for a source burl did not stamp — bytes somebody
    # copied with `cp`, a file manager or a sync folder — and then
    # `discovered_base` holds the root the two stores were found to
    # share instead (#195). Exactly one of the two is ever set: a stamp
    # home cannot vouch for is dropped in `.read_source` rather than
    # carried alongside a discovered base, because a `copy_id` this
    # database never issued keys nothing here.
    record Source,
      copy_id : String?,
      claimed_fork_root : String?,
      theirs_root : String,
      pin : String?,
      notes : Hash(String, TheirNote),
      blocks : Hash(String, Array(TheirBlock)),
      discovered_base : String? = nil,
      # #525: theirs' guidance lines, keyed by the *note's* stable
      # id exactly as `blocks` is. `TheirBlock` unchanged, because the
      # rows are the same shape -- which is what lets one merge serve
      # both sets.
      guidance : Hash(String, Array(TheirBlock)) = Hash(String, Array(TheirBlock)).new,
      # ADR-0052: theirs' remarks, keyed by note stable id. Read off
      # theirs' rows rather than its objects for `guidance`'s reason --
      # one shape for the planner to merge.
      annotations : Hash(String, Array(Annotations::Annotation)) = Hash(String, Array(Annotations::Annotation)).new,
      # Plan 411 ID1-SCHEMA: theirs' rows in v32's identity tables, which
      # `.union_identity!` adds to home's.
      identity : IdentityRows = IdentityRows.new,
      # ADR-0055: theirs' attachments, keyed by note stable id.
      attachments : Hash(String, Array(AttachmentRow)) = Hash(String, Array(AttachmentRow)).new,
      # ADR-0040 §6: theirs' `file_settings` rows, evidence included,
      # which the hashed settings object does not carry.
      settings : Hash(String, FileSettings::Pin) = Hash(String, FileSettings::Pin).new,
      # What `.mark_skips` reads of theirs' `imports`: the skipped set its
      # latest drain recorded, and its drains before ADR-0055 that recorded
      # none, each with the tree it consumed.
      skips : Array(SkipKey) = [] of SkipKey,
      drains : Array({String, String}) = [] of {String, String},
      # Plan 2052 PHONEQUEUE P3: the write conflicts theirs answered,
      # which `.drain!` stamps on home's rows still pending.
      answers : Array(WriteConflicts::Answer) = [] of WriteConflicts::Answer,
      # Plan 1857 FORKDECOR: theirs' shaders and bindings, which no tree
      # carries, for `DecorDrain`.
      shaders : Array(DecorDrain::Shader) = [] of DecorDrain::Shader,
      bindings : Array(DecorDrain::Binding) = [] of DecorDrain::Binding

    # One link half the drain brings (plan 412 F4a): the name its signer's
    # key carries, and whether home already holds the other machine's half,
    # so this one completes the link. Neither is verified, as a drain
    # verifies nothing on arrival.
    record IdentityLink, name : String, completes : Bool do
      # The row's words after the name, `link  studio-mac: half arrived,
      # yours not signed` (`f4-fork-new-link`, mark 2). A half that completes
      # a link home already holds gets the same words: Paul chose one
      # sentence for both cases (REVIEW 1817, item 7), so `completes` no
      # longer changes the row.
      def row_text : String
        "half arrived, yours not signed"
      end
    end

    # One key revocation the drain brings that would end a key (plan 411
    # F4b, frames f4b-p1 and f4b-p2): the name of the key that is ended, or
    # `own` when it is this machine's, and the name of the machine that
    # ended it. Neither is more than a label: a revocation is checked when
    # a key is read.
    record IdentityRevocation, name : String, own : Bool, by : String do
      # The row's words after `revoked  `: `laptop-2: key ended by
      # studio-mac`, or `this machine: key ended by studio-mac`.
      def row_text : String
        "#{own ? "this machine" : name}: key ended by #{by}"
      end
    end

    # One half the drain brings whose key is ended here or in the same
    # fork (frame f4b-p3): it is added to the file and counts for nothing.
    record IdentityKept, name : String do
      def row_text : String
        "#{name}: its half ignored, key ended here"
      end
    end

    # One identity table's rows as read: its column names and the rows.
    alias HalfRows = {Array(String), Array(Array(DB::Any))}

    # Each identity table's column names, with theirs' rows in that order.
    alias IdentityRows = Hash(String, {Array(String), Array(Array(DB::Any))})

    # The scalar note fields the tree pass merges per field. `body` is
    # deliberately absent — bodies merge as blocks — and the vocabulary
    # must track `Merkle::Diff.differing_fields`'.
    #
    # **`guidance` is absent for `body`'s reason, not by omission**
    # (#525): it is block-structured, so it merges as blocks. A field
    # reaching `#field_of` that is not a scalar raises there, which is
    # the backstop for getting this wrong.
    #
    # `attachments` is absent the same way (ADR-0055): the attachment step
    # merges them per file, in `import_attachments.cr`.
    SCALAR_FIELDS = %w[parent sort_key title format extension icon rich_spans archived deleted]

    # Two copies of one remark agree on everything burl never changes
    # (ADR-0052 decision 6): all but the anchor, the local `retired_at`,
    # and the removal state its 2026-10-07 amendment made mutable.
    def self.same_remark?(a : Annotations::Annotation, b : Annotations::Annotation) : Bool
      a.note_stable_id == b.note_stable_id && a.author == b.author && a.at == b.at &&
        a.line_text == b.line_text && a.text == b.text
    end

    # ADR-0052's amendment, decision 10: `ours` with the removal state a
    # drain keeps, every other field left as ours. The higher
    # `removed_seq` wins -- "more acts wins", whatever the clocks say. On
    # an equal count with the same state, that state and the smaller
    # `removed_at`; with different states -- which burl's verbs cannot
    # make, since an odd count is removed -- present, with the present
    # side's `removed_at`. Every arm is the same on both copies, so two
    # copies that drain each other converge on the same bytes.
    def self.merge_removal(ours : Annotations::Annotation,
                           theirs : Annotations::Annotation) : Annotations::Annotation
      if theirs.removed_seq > ours.removed_seq
        ours.copy_with(removed: theirs.removed?, removed_seq: theirs.removed_seq,
          removed_at: theirs.removed_at)
      elsif theirs.removed_seq < ours.removed_seq
        ours
      elsif ours.removed? == theirs.removed?
        ours.copy_with(removed_at: earlier(ours.removed_at, theirs.removed_at))
      else
        present = ours.removed? ? theirs : ours
        ours.copy_with(removed: false, removed_at: present.removed_at)
      end
    end

    private def self.earlier(a : String?, b : String?) : String?
      return b unless a
      return a unless b
      a < b ? a : b
    end

    NOW_SQL = "strftime('%Y-%m-%dT%H:%M:%fZ', 'now')"

    # `objects.kind` to the tag that kind spells inside the body, for
    # error messages only: the failure this names was *read* as a tag
    # mismatch (`is not a burl-note-v3 object (tag "burl-tree-v1")`), and
    # a guard that reported it in a different vocabulary than the crash
    # it prevents would not be recognised as the same thing.
    private CONFLICT_HASH_TAGS = {
      "note"  => Merkle::NOTE_TAG,
      "block" => Merkle::BLOCK_TAG,
      "root"  => Merkle::ROOT_TAG,
    }

    # Refuse to queue a `merge_conflicts` row whose hashes are not the
    # kind of object its reader is going to hand them to (#377).
    #
    # ## Why this table needs a guard no other hash in this store does
    #
    # Every other reader here -- `Checkout`, `Merkle::Diff`, this
    # engine's own block pass -- takes a hash *from the graph*, where the
    # kind is settled by where the hash was found: a note object's
    # `blocks` list holds block hashes because that is what that list is,
    # and there is no way to put the wrong sort of thing in it.
    # `merge_conflicts` is the one place in this store where a hash
    # crosses into a column whose kind is settled by **convention**
    # instead. `Conflicts.pending` reads all three hashes of a row
    # through `Merkle#note_object` when `block_stable_id` equals
    # `note_stable_id`, and through `Merkle#block_object` otherwise --
    # and a convention is a thing a caller can get wrong in silence.
    #
    # #358 was exactly that. `Pass#update`'s cycle branch parked
    # `@source.theirs_root`, a `burl-tree-v1`, in `theirs_hash` on a row
    # it also made scalar. Nothing objected at queue time, nothing
    # objected at commit, and the first read of the queue afterwards --
    # `pending_conflicts`, which the app calls on the line after a
    # conflicted drain -- raised `is not a burl-note-v3 object (tag
    # "burl-tree-v1")` from a file that had done nothing wrong. The row
    # was malformed at queue time and misdiagnosed at read time, in a
    # different file, on a different call.
    #
    # All three call sites are right today; they were audited during
    # #358. This is for the fourth one somebody adds later, where the
    # bug is invisible at the call site and invisible in review.
    #
    # One consequence, measured by mutation on 2026-09-10 and written
    # down beside #358's examples in `spec/conflicts_spec.cr`: because
    # this fires at *queue* time, reverting #358's queue-side fix now
    # errors here, inside that spec's fixture, and #358's read-time
    # examples never run. This guard pre-empts their test; remove it
    # and they become the only thing standing there.
    #
    # ## A hash the store does not hold fails here too
    #
    # Not scope creep -- the same defect one step earlier. The schema's
    # own comment says a row names "three hashes already in the object
    # store"; `Conflicts.pending` raises `no object <hash>` on one that
    # is not, and #361 is the ticket where a row's hash going missing
    # actually happened. Queue time is where that is still cheap to say
    # and still has the planner that composed the hash on the stack.
    #
    # ## Always on
    #
    # Through `Merkle#object_kind`, which is one index lookup of a
    # five-byte column, up to three per queued row -- against a
    # `#insert_conflicts` that already does an INSERT per row into a
    # table with a UNIQUE index and a foreign key, inside a transaction
    # that ends in a whole `Merkle#rebuild!`. The guard is not the reason
    # any drain is slow, which is why it is not fenced behind a debug
    # build or left to the specs: a check the shipped binary does not run
    # is a check the fourth call site does not have.
    #
    # A nil hash is skipped, and the two of them are nilable for the
    # reasons `Conflicts::Pending` documents: no common ancestor for
    # `base_hash`, mine deleted the block for `mine_hash`. Neither
    # interacts with the kind question -- there is no object to be the
    # wrong kind. `theirs_hash` is not nilable at all, because a row
    # exists precisely to carry an incoming side.
    def self.assert_conflict_kinds!(store : Merkle, note_stable_id : String,
                                    block_stable_id : String, base_hash : String?,
                                    mine_hash : String?, theirs_hash : String,
                                    attachment : Bool = false) : Nil
      scalar = block_stable_id == note_stable_id
      want = scalar || attachment ? "note" : "block"
      shape = if attachment
                "an attachment conflict (ADR-0055: its three hashes are note objects)"
              elsif scalar
                "note-scalar (its block_stable_id is its note_stable_id)"
              else
                "a block conflict (its block_stable_id names a block)"
              end
      [{"base", base_hash}, {"mine", mine_hash}, {"theirs", theirs_hash}].each do |side, hash|
        next unless hash
        kind = store.object_kind(hash)
        unless kind
          raise Error.new("conflict queued for note #{note_stable_id} names #{hash} as " \
                          "#{side}_hash and the object store does not hold it. A queued " \
                          "row's three hashes have to outlive the drain that wrote them " \
                          "(#361); reading this one back would raise `no object #{hash}`.")
        end
        next if kind == want
        raise Error.new("conflict queued for note #{note_stable_id} is #{shape}, so " \
                        "`Conflicts.pending` reads its #{side}_hash as a #{want} object " \
                        "(#{CONFLICT_HASH_TAGS[want]}), and #{hash} is a #{kind} object " \
                        "(#{CONFLICT_HASH_TAGS[kind]? || kind}). This is #358's shape: the " \
                        "row is malformed at queue time and would not fail until the queue " \
                        "was next read, in another file.")
      end
    end

    # Drain `source_path` into `db`. Raises `Refused` when a
    # precondition fails (nothing written), returns a `nothing_to_do`
    # result when the copy is already consumed at this exact state, and
    # otherwise applies the merge in one transaction and reports what it
    # did.
    #
    # `from_network` is a copy that arrived over `POST /receive`: it must
    # already be at this build's format (`.refuse_unjudged_file!`).
    #
    # `attached` reads the copy by attaching it to home, as every drain did
    # before plan 2184 STORE-1; only `Attached.apply!` passes it.
    def self.apply!(db : Database, source_path : String,
                    device : String = DeviceId.current, origin : String? = nil,
                    from_network : Bool = false, attached : Bool = false) : Result
      # Plan 285 (lane-busywrites; the audit, note 404): several windows
      # that must not be cut off part way, so this waits for the lock even
      # inside a caller's refuse-at-once scope (the UI's frame).
      WriteTransaction.waiting do
        Trace::Db.span("burl.import.apply", db) do |span|
          check_source_file!(db.path, source_path)
          prepared = attached ? prepare(db, source_path, from_network) : prepare_file(db, source_path, from_network)
          # Only a stamped copy gets a consumed record written back into it:
          # there is no row to update in a file burl did not stamp, and
          # minting one would be this database writing its bookkeeping into
          # somebody else's file to key a drain the home side already keys
          # on the tree.
          stamp = -> do
            if copy_id = prepared.source.copy_id
              record_consumption_on_copy(source_path, copy_id, prepared.source.theirs_root)
            end
            nil
          end
          drain!(db, span, prepared, device, origin || File.basename(source_path, ".burl"), stamp)
        ensure
          prepared.try { |p| release(p) }
        end
      end
    end

    # The drain itself, once `prepared` holds theirs and the base: from a
    # copy file (`.apply!`, with its scratch attached as `theirs` for the
    # window) or from objects already ingested (`.apply_objects!`, with no
    # scratch). `committed` runs after the commit and before the result is
    # reported, and only when the window ran, which is when `.apply!`
    # stamps the copy. `origin` names where a shortcut points.
    private def self.drain!(db : Database, span : Burl::OTel::Span, prepared : Prepared,
                            device : String, origin : String, committed : Proc(Nil)? = nil) : Result
      source = prepared.source
      base = prepared.base
      if detail = prepared.consumed_detail
        # `detail` is a prose sentence about this person's files and
        # never reaches the span; `.note_result` emits the counts and
        # the booleans. A `return` out of this block still ends the
        # span -- `Tracer#span` finishes and sinks it in an `ensure`.
        #
        # A copy whose tree has not moved can still carry identity rows
        # home lacks: a cross-signature changes no note (plan 411). They
        # land in a window of their own, opened only when home lacks
        # one; the tree has nothing to do.
        #
        # A run row is one of them (plan 430 slice 6): it lands, so the
        # result counts it and is not `nothing_to_do`, which the host
        # reads as "no need to save".
        runs = 0
        if db.db.using_connection { |conn| identity_missing?(conn, source.identity) }
          WriteTransaction.open(db.db) do |conn|
            runs = runs_missing(conn, source.identity)
            union_identity!(conn, source.identity)
          end
        end
        # A "keep mine" answered on a copy changes no line, so a copy
        # carrying only that lands here, and its answers with it (P3). So
        # does one whose keep-mine differs from an answer home already
        # gave (DESIGN 2085): no text moved, so home's line is as it was.
        stamped = 0
        conflicted = 0
        # Read first, so a sync with nothing to write opens no window.
        to_write = db.db.using_connection do |conn|
          WriteConflicts.stampable?(conn, source.answers) ||
            !WriteConflicts.plan_conflicts(conn, source.answers, WriteConflicts.home_texts(conn, source.answers)).empty?
        end
        if to_write
          WriteTransaction.open(db.db) do |conn|
            planned = WriteConflicts.plan_conflicts(conn, source.answers, WriteConflicts.home_texts(conn, source.answers))
            queued = WriteConflicts.queue_conflicts!(conn, planned, nil)
            conflicted = queued.size
            stamped = WriteConflicts.stamp_answers!(conn, source.answers.reject { |a| queued.includes?(a.block_stable_id) })
          end
        end
        # Shaders and bindings are in no tree, so a fork that changed only
        # its decoration lands here too (plan 1857 FORKDECOR). Read first,
        # for the same reason; the base it writes is a pin, so the root is
        # republished in the same window.
        decorated = 0
        unless db.db.using_connection { |conn| decoration_plan(conn, source) }.rows.empty?
          WriteTransaction.open(db.db) do |conn|
            plan = decoration_plan(conn, source)
            apply_decoration!(conn, source, plan, device)
            db.merkle.on_connection(conn) { db.merkle.update_root! }
            decorated = plan.rows.size
          end
        end
        already = Result.new(nil, nil, 0,
          nothing_to_do: runs.zero? && stamped.zero? && conflicted.zero? && decorated.zero?, detail: detail,
          runs_carried: runs, answers_stamped: stamped, answers_conflicted: conflicted,
          decoration_changed: decorated)
        note_result(span, already)
        return already
      end

      import_id = UUID.random.hexstring
      conflicts = [] of Conflict
      answers_stamped = 0
      answers_conflicted = Set(String).new
      declined = [] of String
      carried_settings = 0
      carried_runs = 0
      carried_decoration = 0
      merged_root = ""
      note_count = 0
      block_count = 0
      attachment_count = 0
      attachment_bytes = 0_i64

      # This window opens its own `BEGIN IMMEDIATE`, and
      # `WriteTransaction.open`'s refusals have already been asked:
      # `.prepare` reached `.read_source`, which asks them before its
      # adoption, the drain's first write (plan 285, UNKNOWNSCHEMA).
      db.db.using_connection do |conn|
        with_theirs(conn, prepared) do
          conn.exec "BEGIN IMMEDIATE"
          begin
            store = Merkle.new(conn)
            require_base!(conn, base)

            home_live = store.root_hash
            store.retain!("import #{import_id}", home_live)
            conn.exec(<<-SQL, import_id, source.copy_id, Merkle.bin(base), Merkle.bin(source.theirs_root), Merkle.bin(home_live))
            INSERT INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root, carried_attachments)
            VALUES (:import_id, 'copy', :copy_id, :fork_root, :theirs_root, :pre_import_root, 1)
            SQL

            pass = plan(conn, store, source, base, home_live, device, import_id)
            # The preview's snapshots, at the preview's points (#450):
            # after the plan, and straight after the pass -- before the
            # rebind and the link sync below, which `.report_on` never
            # runs -- so `Result`'s counts are `Report`'s for the same
            # drain. Measured at 10.8 ms against an 8.2 s drain of a
            # 449 MB notebook (plan 280 #450).
            rewritten = pass.rewritten_notes
            before_notes = note_snapshot(conn)
            before_blocks = block_snapshot(conn, rewritten)
            pass.attachment_origin = origin
            pass.byte_source = prepared.byte_source
            settled = mark_skips(conn, store, pass, source, import_id, home_live)
            titles_before = rename_before(conn, pass)
            # Home's text on the lines theirs answered, before the pass
            # lands theirs' edits over it (DESIGN 2085).
            answered_texts = WriteConflicts.home_texts(conn, source.answers)
            pass.apply!
            described_notes, described_blocks = describe_pass(pass, before_notes,
              note_snapshot(conn), before_blocks, block_snapshot(conn, rewritten))
            note_count = described_notes.size
            block_count = block_change_count(described_blocks)
            attachment_count = pass.attachment_count
            attachment_bytes = pass.attachment_bytes
            unless pass.skipped.empty?
              conn.exec "UPDATE imports SET skipped_attachments = :skipped WHERE import_id = :id",
                pass.skipped.to_json, import_id
            end
            settled.each do |old, keys|
              conn.exec "UPDATE imports SET skipped_attachments = :skipped WHERE import_id = :id",
                keys.to_json, old
            end
            conflicts = pass.conflicts
            declined = pass.declined_reorders
            carried_settings = pass.settings_carried
            carried_runs = pass.runs_carried
            carried_decoration = pass.decoration.rows.size
            # A line theirs answered differently from home's earlier
            # answer keeps home's text and waits as a write conflict,
            # which replaces any drain conflict the pass queued for it
            # (DESIGN 2085). Before the rebuild and the link sync, so
            # the merged root and the links have home's text.
            answers_conflicted = WriteConflicts.queue_conflicts!(conn,
              WriteConflicts.plan_conflicts(conn, source.answers, answered_texts), import_id)
            conflicts = conflicts.reject { |c| answers_conflicted.includes?(c.block_stable_id) }
            # Before the rebuild, so the merged root this import records
            # includes the rebound text.
            rebind_renamed_referrers!(conn, titles_before)

            merged_root = store.rebuild!
            # `state` by `Migrate.to_v31`'s rule (ADR-0054; Paul, REVIEW 1070
            # Q2): open while a row this drain queued is unanswered. Nothing
            # closes it yet when the last row is answered; MR-HOLD does.
            conn.exec(<<-SQL, Merkle.bin(merged_root), import_id)
            UPDATE imports SET merged_root = :merged_root, finished_at = #{NOW_SQL},
                   state = CASE WHEN EXISTS (SELECT 1 FROM merge_conflicts m
                                              WHERE m.import_id = imports.import_id AND m.resolved_at IS NULL)
                                THEN 'open' ELSE 'accepted' END
            WHERE import_id = :import_id
            SQL

            # The pin advance — to theirs' drained root, never the merged
            # root; the module comment carries the argument. A conflicted
            # import additionally pins base and theirs under its own name,
            # so both whole trees survive this pin moving again on the next
            # drain — which is what `Checkout.unwind_imports` needs. It is
            # *not* what keeps a queued row's three hashes resolvable: the
            # unresolved row is its own GC root (#361), which is the only
            # phrasing that also covers mine.
            #
            # **Every drain leaves exactly one consumed record, and it is
            # never one of those two (#375).** For a stamped copy that
            # record is `fork:<copy_id>`; for a discovered one it is
            # `import:<id>:consumed`, below. The two conflict pins are a
            # different lifetime with a different retirer — the table in
            # `Conflicts.retire_pins_if_drained` is the whole list.
            if copy_id = source.copy_id
              # Moving `fork:` on leaves the tree the copy was written as
              # rooted by nothing. A fork identifies its folder by that
              # tree on every later drain (`.fork_shape`), so it is kept
              # under its own name, here at its first drain, whichever
              # burl wrote the fork. Only a fork: a Save As copy's tree
              # is the whole notebook, and pinning it would keep that
              # much history alive for nothing. The cost: the fork's tree
              # stays reachable until `forget`, and `forget` itself fails
              # on a drained copy today (BUG FORGETFK, plan 280), so for
              # now the pin is held until that is fixed.
              if pass.shape.forked && (written = original_tree(store, conn, copy_id)) &&
                 store.root_hash_named("fork-written:#{copy_id}").nil?
                store.pin!("fork-written:#{copy_id}", written)
              end
              store.pin!("fork:#{copy_id}", source.theirs_root)
            else
              # A discovered source has no id, so `published_copies` has
              # nowhere to record what was consumed — the tree has to be
              # the key instead (#195). This pin is that record: it names
              # theirs' drained root here, which makes it a root both files
              # name, so the next discovery over the same bytes finds it,
              # and `.prepare` answers `nothing_to_do` rather than
              # replaying the merge. It is also what keeps that tree alive
              # to be found.
              #
              # **Its own name, and #375 is why it is no longer
              # `import:<id>:theirs`.** Sharing that name was the original
              # choice and the argument for it was about revert:
              # `Checkout.unwind_imports` already deletes it, and a
              # reverted discovered import has to become re-drainable
              # exactly the way a stamped one does. That was right about
              # revert and silent about the *other* retirement.
              # `Conflicts.retire_pins_if_drained` drops
              # `import:<id>:theirs` the moment the last row of this import
              # resolves — so a discovered source whose drain queued
              # anything lost this record as soon as somebody answered the
              # question, and the next drain of the same bytes fell back to
              # the fork point and asked it again. One name cannot carry a
              # conflict lifetime and a consumption lifetime; this is the
              # second name, and `unwind_imports` deletes it alongside the
              # other two, which is what keeps the revert argument true.
              #
              # **And it advances rather than accumulating (#392).** A
              # pinned root is a GC root (#361), so a record per drain is
              # a *retained tree* per drain -- a `cp` workflow draining
              # the same file daily accretes one tree a day and
              # `Database#compact!` quietly stops being able to reclaim
              # anything they reach. The obvious lever is to retire this
              # pin eagerly, and it is exactly #375: delete the name and
              # the next drain replays a merge it already did.
              #
              # The way out is that a discovered source **does** have an
              # identity, derived rather than stamped: the tree it was
              # last drained at. That is what `.discover_base` just
              # resolved `base` to, on the same "a tree both files name"
              # test that makes a base honest at all -- so if `base` is
              # itself a consumed record, it is *this source's* previous
              # one, and the pin written above supersedes it. Deleting it
              # here is not eager retirement: the fact it stated is still
              # recorded, one tree further along, by the row that replaced
              # it. Nothing is retired at the moment of consumption, which
              # is the property #375 needs.
              #
              # One record per source rather than one per drain, on the
              # same terms `fork:<copy_id>` already carries for a stamped
              # lineage -- including the cost, which is the same cost:
              # a `cp` sibling left behind at the superseded tree drains
              # from an older base when it comes back. That was accepted
              # for stamped lineages when the fork pin was made to advance
              # (this ADR's #218/#224 amendments) and it is accepted here
              # for the same reason, by Paul 2026-09-08.
              #
              # `name <> :self` cannot fire -- `.prepare` returns
              # `nothing_to_do` when `theirs_root == base`, so the pin
              # just written never names `base` -- and is there because a
              # statement that deletes the row it just wrote would be a
              # very quiet bug.
              store.pin!("import:#{import_id}:consumed", source.theirs_root)
              conn.exec(<<-SQL, Merkle.bin(base), "import:#{import_id}:consumed")
              DELETE FROM merkle_roots
              WHERE name LIKE 'import:%:consumed'
                AND hash = :base
                AND name <> :self
              SQL
            end
            unless conflicts.empty?
              store.pin!("import:#{import_id}:base", base)
              store.pin!("import:#{import_id}:theirs", source.theirs_root)
            end
            if copy_id = source.copy_id
              # `AND is_copy = 0`: the home-side row of the lineage, never
              # home's record of being somebody else's copy (#219). An
              # unscoped update here is what let one sibling drain stamp a
              # copy's own row consumed and sever it from its publisher.
              conn.exec(<<-SQL, Merkle.bin(source.theirs_root), copy_id)
              UPDATE published_copies
              SET consumed_at = #{NOW_SQL}, consumed_root = :consumed_root
              WHERE copy_id = :copy_id AND is_copy = 0
              SQL
            end
            # Links last, titles all in place first: the ordering ADR-0016
            # §6 requires of any merge-shaped write, and the same
            # discipline `Checkout.revert!` follows. Every note rather than
            # a computed subset: a renamed note changes which *other*
            # bodies resolve to it, so the honest touched-set is the file.
            #
            # **Inside this window, on its connection** (plan 280 (c),
            # lane-280cd). They used to run after the COMMIT, one window
            # per note, so a lock refusing one part way left the remaining
            # notes' links stale. The copy was already consumed by then, so
            # applying it again found nothing to drain and nothing ever
            # re-synced them (`reintegration_refusal_spec.cr`: an empty
            # links table where the bodies said two links). Here a refusal
            # refuses the whole apply: nothing written, the copy
            # unconsumed, and applying again succeeds.
            linker = Notes.new(conn)
            linker.all(including_views: true).each { |note| linker.sync_links!(note.id, note.body) }
            # After the merge: a version taken on the copy is the line's
            # text by now, and its stamp lands in this same window (P3).
            # A line that became a conflict above is not stamped: its
            # new row would otherwise read as answered at once.
            answers_stamped = WriteConflicts.stamp_answers!(conn,
              source.answers.reject { |a| answers_conflicted.includes?(a.block_stable_id) })
            conn.exec "COMMIT"
          rescue ex
            begin
              conn.exec "ROLLBACK"
            rescue
              # A failure that already aborted the transaction leaves
              # nothing to roll back; the original exception is the
              # interesting one and must not be replaced by this.
            end
            raise ex
          end
        end
      end

      # Home has committed the merge, so the drain is counted here
      # rather than at the end: the step below writes the *copy*, and a
      # raise from it still leaves home holding the drain. Counted is
      # this COMMIT, the one that changes notes, blocks or roots. A
      # refusal, a raise before it, and a `nothing_to_do` (returned
      # above) are not counted -- though `.read_source` may already
      # have committed theirs' merkle objects on this connection, which
      # no view reads (plan 284; `Database#drains_in_process`).
      db.note_drain_committed!
      committed.try &.call

      result = Result.new(import_id, merged_root, conflicts.size,
        reorders_declined: declined.size, settings_carried: carried_settings,
        note_count: note_count, block_count: block_count,
        attachment_count: attachment_count, attachment_bytes: attachment_bytes,
        runs_carried: carried_runs, answers_stamped: answers_stamped,
        answers_conflicted: answers_conflicted.size, decoration_changed: carried_decoration)
      note_result(span, result)
      result
    end

    # What draining `source_path` into `home` **would** do, having
    # written to neither file. The module comment's "The dry run" section
    # carries the design; the short version is that this drains onto a
    # mirror of home and reports what the drain did, so there is no
    # second differ to disagree with `.apply!`.
    #
    # The preconditions are the real ones, because they are literally the
    # same code: a source that is not a copy of this lineage, or is a
    # newer schema, raises `Refused` with the message the drain would
    # have raised, and a copy already consumed at this exact state comes
    # back as `nothing_to_do` with the same `detail` sentence rather than
    # as an exception. Previewing a refusal has to *be* a refusal — a
    # preview that said "nothing would happen" where the drain says
    # "refused, and here is why" would be the one lie this method exists
    # to prevent.
    def self.report(home : Database, source_path : String,
                    device : String = DeviceId.current, attached : Bool = false) : Report
      Trace::Db.span("burl.import.report", home) do |span|
        # Asked of the real database before anything is copied. It is the
        # one gate that is about *which file this is*, and the mirror below
        # has a different path, so it cannot be asked down there.
        check_source_file!(home.path, source_path)

        mirror_path = PrivateTemp.create("burl-dry-run", ".burl")
        begin
          # `VACUUM INTO` rather than `File.copy`: `wal_autocheckpoint=0`
          # (see `Database.connect`) means home's WAL routinely holds
          # committed pages the main file does not, so copying the bytes
          # of `home.path` would mirror a database missing whatever has
          # not been checkpointed — including, quite likely, the changes
          # somebody is asking about. `VACUUM INTO` runs from a read
          # transaction on the live connection and sees all of it.
          #
          # Not `Database#save_copy_to`, which is the same statement plus a
          # lean tail: the tail is a markdown export of every note in the
          # file, and this mirror is deleted a few milliseconds from now.
          home.db.exec "VACUUM INTO :path", mirror_path
          mirror = Database.open(mirror_path)
          begin
            report = report_on(mirror, source_path, device, attached)
            note_report(span, report)
            report
          ensure
            mirror.close
          end
        ensure
          # `-journal` beside the WAL pair: `VACUUM INTO` writes a database
          # in SQLite's default rollback-journal mode and `Database.open`
          # flips it, so both shapes of sidecar can have existed here.
          {mirror_path, "#{mirror_path}-wal", "#{mirror_path}-shm",
           "#{mirror_path}-journal"}.each do |leftover|
            File.delete(leftover) if File.exists?(leftover)
          end
        end
      end
    end

    # What a `burl.import.report` span is allowed to say (ADR-0044 §3).
    #
    # **Counts and booleans, and that is the entire list.** `Report`
    # carries a `NoteChange` per touched note with its `title` and its
    # `stable_id` in it, a `BlockChange` per touched block, two merkle
    # roots, a `copy_id` and a `detail` sentence -- and every one of
    # those is either a person's words or an identifier §3's permitted
    # list does not name. `Import` is the seam where that rule is
    # hardest, because it is the one that handles note bodies and
    # conflict text, so the sizes of those arrays are taken and the
    # arrays themselves are not touched.
    private def self.note_report(span : Burl::OTel::Span, report : Report) : Nil
      return unless span.recording?
      span.attributes["burl.import.notes_changed"] = report.notes.size
      span.attributes["burl.import.blocks_changed"] = report.blocks.size
      span.attributes["burl.import.conflict_count"] = report.conflict_count
      span.attributes["burl.import.nothing_to_do"] = report.nothing_to_do
      span.attributes["burl.import.clean"] = report.clean?
      span.attributes["burl.import.empty"] = report.empty?
    end

    # The same rule over a drain's `Result`.
    #
    # `import_id` and `merged_root` are **whether**, not **which**:
    # `burl.import.applied` says a merge was written without naming the
    # import or the tree it produced. `detail` never appears at all --
    # it is a sentence about this person's files.
    private def self.note_result(span : Burl::OTel::Span, result : Result) : Nil
      return unless span.recording?
      span.attributes["burl.import.applied"] = !result.import_id.nil?
      span.attributes["burl.import.conflict_count"] = result.conflict_count
      span.attributes["burl.import.nothing_to_do"] = result.nothing_to_do
      span.attributes["burl.import.reorders_declined"] = result.reorders_declined
    end

    # The dry run, on a database that is already a throwaway: prepare,
    # plan, snapshot, apply, snapshot, compare.
    #
    # `Pass#apply!` really runs. That is not laziness about a preview —
    # it is the only way to get two of the answers right. `Pass#update`
    # can queue a conflict the *planning* pass never sees (mine moved an
    # ancestor under a note theirs moved under that ancestor: whether
    # that closes a cycle depends on the parent chain as earlier updates
    # this apply have already left it), and `Pass#create` fills in the
    # block rows of a note that arrives whole. A report that stopped
    # after planning would undercount conflicts in exactly the case a
    # person most needs warning about.
    #
    # **Not windowed, deliberately (#341).** `mirror` is a `VACUUM INTO`
    # of `home` that `.report` mints with `File.tempname`, opens once,
    # and closes and deletes in its own `ensure` the instant this
    # returns (see `.report` above) -- nothing else ever has this path
    # open, and `mirror.db`'s pool has made exactly one checkout by the
    # time the `BEGIN IMMEDIATE` below runs, which is the same
    # connection this whole method holds via `using_connection`. There
    # is no second connection and no second process that could ever
    # contend for this write lock, so a window here would buy the same
    # nothing #341 argues `.apply_schema_to` gets from one.
    #
    # No `WriteRefused` conversion for the same reason: with no
    # possible contention, a raise out of the `BEGIN IMMEDIATE`/`COMMIT`
    # below is a genuine bug, not "another writer has it, try again" --
    # naming it `WriteRefused` would be false advice.
    #
    # Defect (b) -- a statement left active pinning later reads to a
    # stale snapshot -- is also a non-issue here rather than an
    # oversight: `.report`'s `ensure mirror.close` runs immediately
    # after this returns (success or raise), and `Database#close` calls
    # `WriteTransaction.clear_refusals` before closing, which resets
    # every statement on the pool's one connection -- the same one this
    # method used -- before the file is deleted. There is no "later
    # read" for a poisoned statement to pin, because there is no file
    # left to read.
    private def self.report_on(mirror : Database, source_path : String,
                               device : String, attached : Bool) : Report
      prepared = attached ? prepare(mirror, source_path) : prepare_file(mirror, source_path)
      source = prepared.source
      # Asked of the mirror, which is home's own `merkle_roots` — the
      # base was chosen out of these rows, so this is the row that
      # chose it rather than a guess about it (#430).
      chosen = mirror.merkle.named_tree(prepared.base)
      fork = fork_summary(mirror, source, prepared.base)
      if detail = prepared.consumed_detail
        # A copy whose tree has not moved can still carry run rows home
        # lacks (plan 430 slice 6), and then it is not nothing to do.
        runs = mirror.db.using_connection { |conn| runs_missing(conn, source.identity) }
        decoration = mirror.db.using_connection { |conn| decoration_plan(conn, source) }.rows
        return Report.new(source.copy_id, prepared.base, source.theirs_root,
          nothing_to_do: runs.zero? && decoration.empty?, detail: detail,
          notes: [] of NoteChange, blocks: [] of BlockChange, conflict_count: 0,
          base_name: chosen.try(&.name), base_kind: chosen.try(&.kind),
          base_created_at: chosen.try(&.created_at), fork: fork, runs: runs, decoration: decoration)
      end

      notes = [] of NoteChange
      blocks = [] of BlockChange
      conflicts = [] of Conflict
      attachment_count = 0
      attachment_bytes = 0_i64
      settings = [] of {String, String?}
      identity_links = [] of IdentityLink
      runs = 0
      identity_revocations = [] of IdentityRevocation
      revocations_arrived = 0
      identity_kept = [] of IdentityKept
      decoration = [] of String

      import_id = UUID.random.hexstring

      mirror.db.using_connection do |conn|
        store = Merkle.new(conn)
        require_base!(conn, prepared.base)
        home_live = store.root_hash
        pass = plan(conn, store, source, prepared.base, home_live, device, import_id)

        # Both snapshots are taken over the same note set — the one the
        # *plan* names — rather than over whatever `@rewrites` holds
        # afterwards: `Pass#create` adds a created note's rows to it as
        # it inserts them, and a created note's blocks arrive with the
        # note rather than as changes to one.
        rewritten = pass.rewritten_notes
        before_notes = note_snapshot(conn)
        before_blocks = block_snapshot(conn, rewritten)

        pass.attachment_origin = File.basename(source_path, ".burl")
        pass.byte_source = prepared.byte_source
        with_theirs(conn, prepared) do
          mark_skips(conn, store, pass, source, import_id, home_live)
          conn.exec "BEGIN IMMEDIATE"
          begin
            # The `imports` row, on a mirror that will never be read
            # again. Not bookkeeping this could skip: `merge_conflicts`
            # holds a foreign key to it, so a drain that queues anything
            # needs its import to exist first, and skipping the row here
            # would make the dry run fail on exactly the drains it is
            # most needed for. Everything else the real apply writes
            # around the pass — the retained history root, the pin
            # advance, the rebuild, the consumed records — is left out,
            # because none of it changes what the pass does.
            conn.exec(<<-SQL, import_id, source.copy_id, Merkle.bin(prepared.base), Merkle.bin(source.theirs_root), Merkle.bin(home_live))
            INSERT INTO imports (import_id, source_kind, copy_id, fork_root, theirs_root, pre_import_root)
            VALUES (:import_id, 'copy', :copy_id, :fork_root, :theirs_root, :pre_import_root)
            SQL
            pass.apply!
            conn.exec "COMMIT"
          rescue ex
            begin
              conn.exec "ROLLBACK"
            rescue
              # Same reasoning as `.apply!`'s: an already-aborted
              # transaction has nothing to roll back and the original
              # exception is the one worth raising.
            end
            raise ex
          end
        end

        notes, blocks = describe_pass(pass, before_notes, note_snapshot(conn),
          before_blocks, block_snapshot(conn, rewritten))
        conflicts = pass.conflicts
        attachment_count = pass.attachment_count
        attachment_bytes = pass.attachment_bytes
        settings = pass.settings_changes
        identity_links = pass.identity_links
        runs = pass.runs_carried
        identity_revocations = pass.identity_revocations
        revocations_arrived = pass.revocations_arrived
        identity_kept = pass.identity_kept
        decoration = pass.decoration.rows
      end

      # `conflicts.size`, not the number of rows `merge_conflicts` would
      # end up with. `Pass#insert_conflicts` writes `OR IGNORE` against
      # `UNIQUE (import_id, block_stable_id)`, so a note that hit both
      # the scalar and the cycle path collapses to one row — but
      # `Result#conflict_count` counts the list, and a report that
      # disagreed with the result it predicts would fail its own test.
      Report.new(source.copy_id, prepared.base, source.theirs_root,
        nothing_to_do: false, detail: nil,
        notes: notes, blocks: blocks, conflict_count: conflicts.size,
        base_name: chosen.try(&.name), base_kind: chosen.try(&.kind),
        base_created_at: chosen.try(&.created_at), fork: fork,
        attachment_count: attachment_count, attachment_bytes: attachment_bytes, settings: settings,
        identity_links: identity_links, runs: runs, identity_revocations: identity_revocations,
        revocations_arrived: revocations_arrived, identity_kept: identity_kept, decoration: decoration)
    ensure
      prepared.try { |p| release(p) }
    end

    # The base a drain **would** pick, computed from a *list* of the other
    # side's named roots instead of from the other side's database.
    #
    # ## Why this exists, and why it is not `.discover_base`
    #
    # ADR-0034 §5 makes `GET /roots` a route so that "the shared-root
    # question must be askable before tens of megabytes move". This is the
    # asking. A machine deciding whether to pull from a server has a JSON
    # array of root hashes and no file, and `.discover_base` needs the
    # other database attached as `theirs.` — it does the intersection in
    # SQL, which is right when there is a second database and impossible
    # when there is only a wire.
    #
    # So there are two implementations of one rule, which is a thing to be
    # nervous about. The rule is identical in both, argued at length under
    # `.discover_base` and restated once here: **the newest tree both
    # sides deliberately *name*, skipping the empty forest every database
    # passes through.** Named rather than present in `objects`, because a
    # store holds a root for every state it passed through and taking one
    # of those would let a file's own live root be chosen as the base.
    # Newest by *home's* `created_at`, which is what `Merkle#roots` orders
    # by and what `.discover_base` orders by, because the two files agree
    # on timestamps only for rows that existed when the bytes were copied.
    #
    # The two are kept honest by a spec rather than by this paragraph:
    # `serve_spec.cr` fetches a snapshot, computes this answer from
    # `/roots`, previews the drain of the fetched file with `.report`, and
    # asserts the base predicted here is the base the engine chose.
    #
    # ## The refusal says more than `.discover_base`'s, on purpose
    #
    # ADR-0034 §4: "no shared root" has at least two meanings — never
    # related, or related and the tree you parted at has since been pruned
    # by `Merkle#prune_checkpoints!` — and **nothing distinguishes them**.
    # Over a network the second is the likelier one, because the point of
    # a network is that a machine can be away for a while, and §4's
    # consequence is that the retention policy is now a networking
    # parameter.
    #
    # `.discover_base`'s two sentences do not say that and should not be
    # changed to: they are drawn in the file browser's hint line, they are
    # written to a length budget for it, and since #200 a render rule
    # fails the build when they overrun. This one is only ever read off a
    # terminal, so it can afford the sentence that matters.
    #
    # `outcome` ends both refusals: what did not happen because of them.
    # A pull fetches nothing; `burl-backend send` sends nothing (REVIEW
    # note 1317, burl-support's F4).
    def self.shared_base(db : Database, theirs : Enumerable(String),
                         outcome : String = "Nothing was fetched") : String
      named = theirs.to_set
      store = db.merkle
      shared = store.named_trees.map(&.hash).select { |hash| named.includes?(hash) }
      if base = shared.find { |hash| !store.root_children(hash).empty? }
        return base
      end
      unless shared.empty?
        raise Refused.new(
          "no shared root: the only tree in common is the empty one every database " \
          "passes through, which is not shared history. #{outcome}")
      end
      raise Refused.new(
        "no shared root: this database names no tree that host also names. Either you " \
        "were never related, or you were and the tree you parted at has been pruned " \
        "since -- nothing distinguishes the two. #{outcome}")
    end

    # ------------------------------------------------------------------
    # Shared between the drain and the dry run
    # ------------------------------------------------------------------

    # The gates that are about the source *file*, asked before anything
    # is copied or attached. Split out of `.apply!` so `.report` can ask
    # them of the real home path while everything after runs against a
    # mirror.
    private def self.check_source_file!(home_path : String, source_path : String) : Nil
      # By device and inode as well as by name, so a symlink or a hard link
      # to the home is the home. The source is copied with a descriptor of
      # its own, and closing one on the home drops SQLite's SHARED lock on
      # it (`Database.held_by_this_process?`).
      #
      # Only the home is refused, because every importer holds only the
      # home. A process that holds two notebooks and imports one into the
      # other has to copy the source through its held connection
      # (`VACUUM INTO`), not `File.copy`, or the copy drops that lock.
      same = File.expand_path(source_path) == File.expand_path(home_path) ||
             ((key = Database.file_key(source_path)) && key == Database.file_key(home_path))
      raise Refused.new("#{source_path} is this database, not a copy of it") if same
      raise Refused.new("#{source_path} does not exist") unless File.exists?(source_path)
    end

    # "At rest" is a precondition, not a hope: a non-empty WAL beside
    # the source means somebody has it open mid-write, and a byte-wise
    # scratch copy of just the main file would silently miss whatever
    # that WAL holds. Asked under the source's lock, before the copy and
    # again after it (`.copy_source_at_rest`).
    private def self.refuse_unless_at_rest!(source_path : String) : Nil
      wal = "#{source_path}-wal"
      if File.exists?(wal) && !File.size(wal).zero?
        raise Refused.new("#{source_path} is not at rest (its WAL is not empty) -- close it and retry")
      end
    end

    # Ticket #431: the copy is taken under the source's own lock, the one
    # every burl's `#save` holds for its checkpoint, truncate and tail
    # rewrite -- the steps that tear a whole-file copy (ADR-0017). So a
    # second burl mid-save on the source makes the drain wait, not copy a
    # torn file. A commit is not a save and takes no lock, so the WAL is
    # read again after the copy: one that grew meanwhile means the scratch
    # is short of it, and the drain refuses. Only the copy is held, never
    # the merge, and a `cp` sibling with no WAL drains as before.
    private def self.copy_source_at_rest(source_path : String, scratch : String) : Nil
      Database.with_file_locked(source_path) do # rule:atrestlock
        refuse_unless_at_rest!(source_path)
        copy_source(source_path, scratch)
        refuse_unless_at_rest!(source_path) # rule:atrestagain
      end
    end

    # Everything both verbs must establish before either can say a word
    # about the merge: theirs' rows in hand, the lineage proven, the base
    # resolved — and, when there is nothing to drain, the sentence naming
    # the import that already took it.
    #
    # `db` is the home database for `.apply!` and a mirror of it for
    # `.report`, which is why every gate here asks the database and none
    # of them asks the path.
    #
    # `scratch` is the copy `.read_source` read, kept until the caller is
    # done with it (ADR-0055): the attachment step copies theirs' bytes out
    # of it inside the apply's window. The caller deletes it with
    # `.discard_scratch`, on every path. A drain from objects has no
    # scratch: its objects are already in this store, and `byte_source`
    # is where its attachment bytes come from instead of theirs' tables.
    #
    # Since plan 2184 STORE-1 a copy file is read through its own open
    # `Database`, `theirs`, which the caller closes with the scratch
    # (`.release`). `attached` marks the drain that attaches the scratch to
    # home instead (`Attached`), which `.with_theirs` does for its window.
    record Prepared,
      source : Source,
      base : String,
      consumed_detail : String?,
      scratch : String?,
      byte_source : AttachmentBytes = TheirsFile.new,
      theirs : Database? = nil,
      attached : Bool = false

    # The source's bytes, copied to `scratch` (made by `PrivateTemp`, so
    # owner-only). Not `File.copy`, which gives the copy the source's mode
    # and so a readable one (REVIEW 1990 D6).
    private def self.copy_source(source_path : String, scratch : String) : Nil
      File.open(source_path, "rb") do |source|
        PrivateTemp.open_write(scratch) { |copy| IO.copy(source, copy) }
      end
    end

    private def self.prepare(db : Database, source_path : String, from_network : Bool = false) : Prepared
      scratch = PrivateTemp.create("burl-import", ".burl")
      source =
        begin
          copy_source_at_rest(source_path, scratch)
          read_source(db, scratch, from_network)
        rescue ex
          discard_scratch(scratch)
          raise ex
        end

      if copy_id = source.copy_id
        base =
          begin
            stamped_base(db, source_path, source, copy_id)
          rescue ex
            discard_scratch(scratch)
            raise ex
          end
      else
        # Discovered in `.read_source`, before adoption and from root
        # hashes alone. Nothing else is asked of it here: the stamped
        # gates below it are all *about* the stamp, and there is no
        # weaker version of them a shared root has not already answered.
        base = source.discovered_base.not_nil!
      end

      if source.theirs_root == base
        # One sentence for both branches, on Paul's own correction of
        # what this ticket first proposed (#453): the two engine-shaped
        # messages this used to compute -- which import consumed a
        # stamped copy and when, or that "this database names no tree
        # that file also names" for a discovered one -- read as two
        # different flavours of the same outcome to a person, and the
        # flavour is engine business a click on Import never asked
        # about. `nothing_to_do` is not a refusal: the import ran and
        # correctly found nothing to move, which is a success, and the
        # UI draws it as one (`App#preview_copy!`).
        return Prepared.new(source, base, "import successful, no changes", scratch, attached: true)
      end

      Prepared.new(source, base, nil, scratch, attached: true)
    end

    # Closes the copy `prepared` holds open and deletes its scratch, on
    # every path out of a drain or a dry run.
    private def self.release(prepared : Prepared) : Nil
      prepared.theirs.try(&.close)
    ensure
      prepared.scratch.try { |scratch| discard_scratch(scratch) }
    end

    def self.discard_scratch(scratch : String) : Nil
      {scratch, "#{scratch}-wal", "#{scratch}-shm", "#{scratch}-journal"}.each do |leftover|
        File.delete(leftover) if File.exists?(leftover)
      end
    end

    # What the attachment step needs to know about the drains before
    # ADR-0055 (answer 3): the attachments they skipped, from the latest
    # record on each side and, for an old drain not yet settled, read off
    # the tree it consumed. Returns each of home's old drains read here
    # with its set, for the caller to record on it, which settles it
    # before a later drain moves the pin that holds its tree. Theirs'
    # scratch is attached.
    private def self.mark_skips(conn : DB::Connection, store : Merkle, pass : Pass, source : Source,
                                import_id : String, home_root : String) : Hash(String, Array(SkipKey))
      kept = Set(SkipKey).new
      kept.concat(recorded_skips(conn, "main", import_id))
      kept.concat(source.skips)
      settled = {} of String => Array(SkipKey)
      mine_rows = attachment_rows(conn, "main")
      unsettled_old_drains(conn, "main", import_id).each do |id, consumed|
        keys = skipped_by(store, consumed, home_root, mine_rows) || next
        settled[id] = keys
        kept.concat(keys)
      end
      source.drains.each do |_, consumed|
        skipped_by(store, consumed, source.theirs_root, source.attachments).try { |keys| kept.concat(keys) }
      end
      pass.kept_skipped = kept
      settled
    end

    # Theirs' scratch attached as `theirs` for the length of the block, so
    # the attachment step can copy rows out of it. Outside any transaction,
    # because SQLite refuses to ATTACH inside one.
    # Only `Attached`'s drain attaches anything: a copy read through its
    # own `Database`, and a drain from objects, attach nothing.
    private def self.with_theirs(conn : DB::Connection, prepared : Prepared, &)
      scratch = prepared.scratch
      unless prepared.attached && scratch
        yield
        return
      end
      conn.exec "ATTACH DATABASE ? AS theirs", scratch
      begin
        yield
      ensure
        conn.exec "DETACH theirs"
      end
    end

    # The stamped half of `.prepare`: home's own record of the fork, and
    # the pin gates that make it a proof rather than a claim. Unchanged
    # by #195 — a resolving `copy_id` is still the strongest evidence
    # there is, and it costs one indexed lookup.
    #
    # Since #224 a `copy_id` only *reaches* here having cleared the two
    # file-level gates in `.read_source`, the second of which is that
    # theirs names the base this method is about to return. That is what
    # makes `consumed_root` usable at all: home's record is about a
    # lineage, a lineage can be several files, and a root the file in
    # front of us never held is not its base however faithfully home
    # recorded it.
    private def self.stamped_base(db : Database, label : String,
                                  source : Source, copy_id : String) : String
      home_fork_root = nil.as(String?)
      consumed_root = nil.as(String?)
      # `AND is_copy = 0` for the reason `.read_source`'s join carries at
      # length (#219): home's row for a lineage can be its own
      # `is_copy = 1` row — the record of home being somebody else's
      # copy — and that row's `fork_root`/`consumed_root` describe the
      # *other* side of the lineage. Reading it here would hand the
      # merge a base home never agreed to. `.read_source` already
      # scopes the selection, so this cannot fire today; it is scoped
      # anyway because the two queries are asked for different reasons
      # (that one chooses a lineage, this one reads the base out of it)
      # and a gate that only holds because of its caller is not a gate.
      db.db.query_one?(<<-SQL, copy_id) do |rs|
        SELECT fork_root, consumed_root FROM published_copies
        WHERE copy_id = :copy_id AND is_copy = 0
        SQL
        home_fork_root = Merkle.hex(rs.read(Bytes))
        consumed_root = Merkle.hex?(rs.read(Bytes?))
      end
      unless home_fork_root
        raise NoCommonRoot.new(
          "no common root: #{label} (copy #{copy_id}) was not published from this database")
      end
      base = consumed_root || home_fork_root.not_nil!

      home_pin = db.merkle.root_hash_named("fork:#{copy_id}")
      raise Refused.new("the fork pin fork:#{copy_id} is missing here") unless home_pin
      raise Refused.new("the copy carries no fork pin -- not a published copy of this lineage") unless source.pin
      unless home_pin == base
        raise Refused.new(
          "the fork pin here names #{home_pin[0, 12]}..., not the recorded base #{base[0, 12]}...")
      end
      if consumed_root.nil? && source.pin != base
        # First drain: the verbatim requirement — the fork pin, present
        # and equal in both files, or no merge. After a drain the copy's
        # own pin only advances best-effort (the file may be read-only),
        # so a re-drain's equivalent proof is that theirs' store still
        # holds the consumed root — `read_source` adopted theirs' store,
        # and the base-presence check inside the transaction covers it.
        raise NoCommonRoot.new(
          "fork pins disagree: here #{base[0, 12]}..., in the copy #{source.pin.not_nil![0, 12]}... -- no common root")
      end
      base
    end

    # The base tree must be producible here — the fork pin has kept it
    # reachable since the publish, so a miss means a damaged store, never
    # a gate to skip.
    private def self.require_base!(conn : DB::Connection, base : String) : Nil
      unless conn.query_one?("SELECT 1 FROM objects WHERE hash = :hash", Merkle.bin(base), as: Int64)
        raise Refused.new("the base #{base[0, 12]}... is not in this store -- no common root to merge from")
      end
    end

    # The classification itself: both sides diffed from the base, and
    # every theirs-side change planned against what mine did to the same
    # note. Returns the `Pass` unapplied — planning writes nothing, which
    # is what lets the dry run stop here and look at it.
    private def self.plan(conn : DB::Connection, store : Merkle, source : Source,
                          base : String, home_live : String, device : String,
                          import_id : String) : Pass
      mine_changes = Merkle::Diff.between_roots(store, base, store, home_live)
      theirs_changes = Merkle::Diff.between_roots(store, base, store, source.theirs_root)
      pins = theirs_pins(store, source.theirs_root)
      from_home = pins["guidance_from_home"]?
      shape = fork_shape(store, conn, source, base, pins)
      mine_by_sid = mine_changes.compact_map { |change| unplace(change, shape, from_home, theirs: false) }
        .index_by(&.stable_id)
      pass = Pass.new(conn, store, source, device, import_id, mine_by_sid, from_home, shape)
      pass.settings_base = store.root_settings(base).try(&.pairs.to_h) || {} of String => String
      theirs_changes.each { |change| unplace(change, shape, nil, theirs: true).try { |kept| pass.plan(kept) } }
      pass.keep_subtrees_whole!
      pass
    end

    # A fork, as home identifies it (plan 412 F2b): the note it was forked
    # from, the note that is its *Linked from home* folder, and the notes
    # the base has in that folder. `unidentified` says the source is a
    # fork with a folder-like note no tree here names, so its linked notes
    # keep the rule before F2b and the preview says so.
    #
    # `carried` is every note the base holds: what the fork has, so what
    # it can be said to have seen.
    record ForkShape, forked : String?, folder : String?, linked : Set(String), unidentified : Bool,
      carried : Set(String) = Set(String).new do
      def self.none : ForkShape
        new(nil, nil, Set(String).new, false)
      end
    end

    # The tree a stamped fork was written as: home's `fork-written:` pin,
    # which a fork's first drain sets, else the row's `fork_root`, which
    # `fork:<copy_id>` holds until then. A drain moves `fork:` on, so
    # after it `fork_root` alone is not rooted and `compact!` frees it.
    # Nil for a source this home did not stamp.
    private def self.original_tree(store : Merkle, db : DB::Connection | DB::Database,
                                   copy_id : String?) : String?
      copy_id || return nil
      if named = store.root_hash_named("fork-written:#{copy_id}")
        return named
      end
      root = db.query_one?("SELECT fork_root FROM published_copies WHERE copy_id = :c AND is_copy = 0",
        copy_id, as: Bytes) || return nil
      hex = Merkle.hex(root)
      store.object(hex) ? hex : nil
    end

    # Which note was forked, and which is the folder, read first off the
    # tree the fork was written as, because a rename or a move in the fork
    # never reaches it: `Fork.write!` puts the forked note and, when
    # anything is linked, the folder at its top and nothing else. A fork
    # written by v1.68.0 carries no `fork_of`, so the forked note is the
    # one other top-level note of that tree, which home holds. Failing
    # that tree, the base stands in for it: the forked note is its one
    # top-level note home holds, beside the folder.
    #
    # Without a pin, a tree is taken for a fork only when it has the
    # folder: a top-level note titled as `Fork.write!` titles it, which
    # home does not hold. Nothing else a whole-notebook copy can produce
    # is evidence (burl-support, on F2b: a copy of a notebook kept under
    # one root, once home nests that root, has the same shape). A fork
    # with no pin and no folder -- one written before F2a, with nothing
    # linked and no guidance -- is not recognised, and drains as on master.
    private def self.fork_shape(store : Merkle, db : DB::Connection | DB::Database, source : Source,
                                base : String, pins : Hash(String, String)) : ForkShape
      at_home = Set(String).new
      db.query("SELECT stable_id FROM notes") { |rs| rs.each { at_home << rs.read(String) } }
      original = original_tree(store, db, source.copy_id)
      forked = pins["fork_of"]? || pins["guidance_from_home"]?
      folder = nil.as(String?)
      if original
        tops = store.root_children(original).map { |hash| store.note_object(hash) }
        folders, others = tops.partition { |n| n.title == Fork::LINKED_FOLDER && !at_home.includes?(n.stable_id) }
        if others.size == 1 && folders.size <= 1 && at_home.includes?(others[0].stable_id) &&
           (forked || folders.size == 1)
          forked ||= others[0].stable_id
          folder = folders[0]?.try(&.stable_id)
        end
      elsif forked.nil? && source.copy_id
        held, strangers = store.root_children(base).map { |hash| store.note_object(hash) }
          .partition { |n| at_home.includes?(n.stable_id) }
        named = strangers.select { |n| n.title == Fork::LINKED_FOLDER }
        if held.size == 1 && named.size == 1
          forked = held[0].stable_id
          folder = named[0].stable_id
        end
      end
      return ForkShape.none unless forked
      unidentified = false
      if folder.nil? && original.nil?
        strangers = store.root_children(base).map { |hash| store.note_object(hash) }
          .reject { |n| n.stable_id == forked || at_home.includes?(n.stable_id) }
        named = strangers.select { |n| n.title == Fork::LINKED_FOLDER }
        folder = named[0].stable_id if named.size == 1
        unidentified = folder.nil? && !strangers.empty?
      end
      linked = folder ? children_in(store, base, folder) : Set(String).new
      ForkShape.new(forked, folder, linked, unidentified, tree_sids(store, base).to_set)
    rescue Merkle::Error
      ForkShape.none
    end

    # The stable ids of `parent`'s children in the tree under `root`, or
    # none when that tree does not hold `parent`.
    private def self.children_in(store : Merkle, root : String, parent : String) : Set(String)
      queue = store.root_children(root)
      while hash = queue.pop?
        object = store.note_object(hash)
        if object.stable_id == parent
          return object.children.map { |child| store.note_object(child).stable_id }.to_set
        end
        queue.concat(object.children)
      end
      Set(String).new
    end

    # Theirs' file pins, read off the tree this drain reads. A drain never
    # writes file settings; two of theirs are read to plan a fork's drain.
    # A settings object that cannot be read is no pins, so a drain of a
    # damaged file plans as it did before forks were read here.
    private def self.theirs_pins(store : Merkle, root : String) : Hash(String, String)
      store.root_settings(root).try(&.pairs.to_h) || {} of String => String
    rescue Merkle::Error
      {} of String => String
    end

    # The preview's account of a fork, or nil when theirs is not one.
    # Carried is the base's notes home has, so the fork-only folder never
    # counts; outside is the rest of the notes a person sees at home, so
    # smart views and archived notes count on neither side. Both are read
    # before the drain, which is what the preview describes.
    private def self.fork_summary(home : Database, source : Source, base : String) : ForkSummary?
      store = home.merkle
      shape = fork_shape(store, home.db, source, base, theirs_pins(store, source.theirs_root))
      sid = shape.forked || return nil
      at_home = {} of String => String
      home.db.query("SELECT stable_id, title FROM notes WHERE #{Notes::NOT_A_VIEW} AND archived = 0 AND deleted = 0") do |rs|
        rs.each { at_home[rs.read(String)] = rs.read(String) }
      end
      carried = tree_sids(store, base).count { |each| at_home.has_key?(each) }
      title = at_home[sid]? || source.notes[sid]?.try(&.title) || return nil
      ForkSummary.new(title, carried, at_home.size - carried, shape.unidentified)
    end

    # Every note's stable id under `root`.
    private def self.tree_sids(store : Merkle, root : String) : Array(String)
      sids = [] of String
      queue = store.root_children(root)
      while hash = queue.pop?
        object = store.note_object(hash)
        sids << object.stable_id
        queue.concat(object.children)
      end
      sids
    end

    # The fields a fork sets for itself on the forked note: where it sits.
    FORK_PLACEMENT = %w[parent sort_key]

    # A fork puts the forked note at its top level, and home keeps it
    # under its parent. Diffed from the fork's own tree as the base, that
    # reads as home moving the note, a move then counted as an edit, and
    # a deletion in the fork lost to it: home kept the note and lost its
    # children (plan 412 F2, measured on `2dae1e75`). Placement the fork gave the
    # note is not home's edit, so it is left out of mine's change. Any
    # other field home changed still stands, and still beats a deletion
    # (Paul, REVIEW 924 item 5). Only when the base has the note at the
    # top, which is where `Fork.write!` puts it.
    #
    # Theirs' placement of that note is as fork-local, and is left out of
    # theirs' change the same way: a fork that files the note under a
    # note of its own, or reorders it among its own top-level notes, does
    # not move home's note (burl-support, F2a break pass; with mine's side
    # alone set aside it moved silently, where master queued a conflict).
    #
    # The guidance the fork carries on that note is home's cascade
    # flattened, so home's own guidance there differs from the base for
    # the same reason, and is left out of mine's change on the same terms
    # when theirs pins the note as `guidance_from_home` (`from_home`).
    # Theirs' copy of it is refused by `Pass#guidance_writable?`, so
    # theirs' side passes nil.
    #
    # The linked notes in *Linked from home* have the same mismatch: in the
    # base they sit in the folder, at home where home keeps them (plan 412
    # F2b; Paul, item 3: "Yes, as item 5 ruled"). Mine's placement of them
    # is left out the same way, so a fork's deletion of one deletes it at
    # home unless home edited it. Theirs' placement is left out only while
    # it is still the folder, a reorder there meaning nothing at home; a
    # fork that moves one out of the folder moves it at home. The folder
    # itself is the fork's own and never comes home, whatever the fork did
    # to it, and a note created in it lands under the forked note
    # (`Pass#resolve_parent`; item 1). With no folder identified
    # (`ForkShape#unidentified`), linked notes keep the rule before F2b:
    # nothing the fork does to their placement reaches home.
    #
    # And the costs on that side, for the forked note's reason -- the base
    # knows only "in the folder", never where home keeps the note: a move
    # home made to a linked note after forking reads as the folder's
    # phantom, so a fork's deletion still deletes it, and a fork's move of
    # it out of the folder replaces home's placement without a row. And a
    # fork carries a linked note without its children (`Fork.write!`), so
    # deleting it in the fork deletes it at home and lifts its children
    # there to its parent (`Pass#reparent_survivors`), as a copy's drain
    # would.
    #
    # The cost: a move home made to the forked note after forking is not
    # seen either, because the base records no parent at home; and for a
    # note forked from home's top level, which has no false move to set
    # aside, a reorder home made after forking is set aside with it. And
    # a forked note home deleted and the fork edited comes back where the
    # fork had it (`Pass#create` reads theirs' placement), not under its
    # old parent at home, which the fork's base never recorded. Since
    # `Pass#keep_subtrees_whole!`, its whole subtree comes back with it,
    # at the fork's top level.
    #
    # When both sides keep a change to the note, `Pass#plan_both_modified`
    # merges it field by field from the objects rather than from these
    # trimmed lists, so it sets the same two fields aside itself
    # (`Pass#fork_placement`).
    private def self.unplace(change : Merkle::Diff::Change, shape : ForkShape, from_home : String?,
                             theirs : Bool) : Merkle::Diff::Change?
      sid = change.stable_id
      return nil if theirs && sid == shape.folder
      return change unless change.kind.modified?
      base_parent = change.base.try(&.parent_stable_id)
      if sid == shape.forked
        return change unless base_parent.nil?
        fields = change.fields - FORK_PLACEMENT
        fields -= %w[guidance] if from_home == sid
      elsif shape.linked.includes?(sid) && base_parent == shape.folder
        return change if theirs && change.other.try(&.parent_stable_id) != shape.folder
        fields = change.fields - FORK_PLACEMENT
      else
        return change
      end
      fields.empty? ? nil : change.copy_with(fields: fields)
    end

    # What a drain's rebind reads before the drain applies anything: the
    # title home has now for each note this plan retitles, and those
    # titles' referrers as they stand (`Notes#rename_referrers`).
    record RenameBefore, titles : Hash(String, String), referrers : Notes::RenameReferrers

    private def self.rename_before(conn : DB::Connection, pass : Pass) : RenameBefore
      titles = {} of String => String
      pass.retitled.each do |sid|
        conn.query_one?("SELECT title FROM notes WHERE stable_id = :sid", sid, as: String).try { |t| titles[sid] = t }
      end
      RenameBefore.new(titles, Notes.new(conn).rename_referrers(titles.values))
    end

    # A note whose title this drain changed was renamed by the copy, and
    # home's links to its old title are bound to it the way `Notes#rename`
    # binds them at home (plan 280, BUG DRAINRENAMELINKS; Paul, 2026-10-31:
    # "Rebind, like a local rename"). A local rename binds before it
    # retitles, while every title still names what it named. A drain knows
    # which titles changed only once they have landed, so each referrer is
    # bound once from what home's titles resolved to before the drain
    # (`Notes#bind_after_drain!`): a swap, or a new title home already had,
    # binds each link to the note it meant (burl-support, F1 and F2).
    #
    # A title both sides changed keeps home's and queues a conflict, so it
    # is not retitled here; taking the copy's title in the resolver goes
    # through `Notes#rename`, which binds then. Only lines the drain left as
    # home had them are bound, so a line the copy wrote arrives as the copy
    # wrote it (burl-coordinator, 2026-11-01).
    #
    # The import preview does not list the notes this rewrites. A local
    # rename rebinds just as silently, so a drain adds no new kind of
    # surprise.
    #
    # Every title in `before` did change: `Pass#retitled` names only the
    # notes the plan writes theirs' title onto, and a scalar is written
    # only where theirs differs from home's.
    private def self.rebind_renamed_referrers!(conn : DB::Connection, before : RenameBefore) : Nil
      return if before.titles.empty?
      Notes.new(conn).bind_after_drain!(before.referrers, before.titles.values)
    end

    # ------------------------------------------------------------------
    # The dry run's before/after comparison
    # ------------------------------------------------------------------

    # What a pass did, in the preview's rows: the notes and blocks that
    # changed between the two snapshots, then the plan-derived rows no
    # snapshot can see. `.report_on` lists these; `.apply!` counts them
    # into `Result#note_count`/`#block_count` (#450), so the two say the
    # same numbers for the same drain.
    private def self.describe_pass(pass : Pass,
                                   before_notes : Hash(String, NoteState),
                                   after_notes : Hash(String, NoteState),
                                   before_blocks : Hash(String, Array(BlockRow)),
                                   after_blocks : Hash(String, Array(BlockRow))) : {Array(NoteChange), Array(BlockChange)}
      notes = describe_notes(before_notes, after_notes)
      blocks = describe_blocks(after_notes, before_blocks, after_blocks)

      # A linked note the fork deleted that stays at home (plan 412 F2b),
      # plan-derived for the declined rows' reason below.
      pass.kept_linked.each do |sid|
        title = after_notes[sid]?.try(&.title) || ""
        notes << NoteChange.new(sid, "#{title} -- has notes under it the fork never saw", "kept")
      end
      # A folder theirs deleted that stays, whole, because home changed
      # something under it (BUG RESURRECTSUBTREE).
      pass.kept_whole.each do |sid, reason|
        title = after_notes[sid]?.try(&.title) || ""
        notes << NoteChange.new(sid, "#{title} -- #{reason}", "kept")
      end

      # A theirs-side reordering the drain would not take, because mine
      # reordered the same note too (#357). Plan-derived like the
      # conflicts below and for the same reason: it is a thing that would
      # *not* happen, and a report that only observes cannot see one.
      # The note's own stable id sits in `block_stable_id`, which is
      # `Import`'s documented convention for a row with nowhere
      # block-shaped to point at.
      pass.declined_reorders.each do |sid|
        blocks << BlockChange.new(sid, after_notes[sid]?.try(&.title) || "",
          sid, "declined", "the copy reordered these lines; this order stands")
      end

      # Conflicts last, after the blocks that would simply change: a
      # reader scanning the list wants the questions at the end, where a
      # queue is.
      pass.conflicts.each do |conflict|
        blocks << BlockChange.new(
          conflict.note_stable_id,
          after_notes[conflict.note_stable_id]?.try(&.title) || "",
          conflict.block_stable_id, "conflict", excerpt(conflict.preview), conflict.cell)
      end
      {notes, blocks}
    end

    # Every note's hashed scalar fields, keyed by stable id, in row
    # order. The whole table rather than the plan's touched set, because
    # a drain moves notes the plan never names — `Pass#reparent_survivors`
    # lifts *mine's* children out from under a note theirs deleted, and
    # that is a change somebody previewing a drain should be told about.
    private def self.note_snapshot(conn : DB::Connection) : Hash(String, NoteState)
      snapshot = {} of String => NoteState
      conn.query(<<-SQL) do |rs|
        SELECT n.stable_id, p.stable_id, n.sort_key, n.title, n.format,
               n.extension, n.icon, n.rich_spans
        FROM notes n LEFT JOIN notes p ON p.id = n.parent_id
        ORDER BY n.id
        SQL
        rs.each do
          state = NoteState.new(
            stable_id: rs.read(String), parent_stable_id: rs.read(String?),
            sort_key: rs.read(String), title: rs.read(String),
            format: rs.read(String), extension: rs.read(String?),
            icon: rs.read(String?), rich_spans: rs.read(String?))
          snapshot[state.stable_id] = state
        end
      end
      snapshot
    end

    # The block rows of the named notes. Bounded by the plan rather than
    # the file: `blocks` is every line of every note, and the only ones a
    # drain can change are the ones it plans to rewrite.
    private def self.block_snapshot(conn : DB::Connection,
                                    note_sids : Array(String)) : Hash(String, Array(BlockRow))
      snapshot = {} of String => Array(BlockRow)
      note_sids.each do |sid|
        rows = [] of BlockRow
        conn.query(<<-SQL, sid) do |rs|
          SELECT b.stable_id, b.ordinal, b.text, b.rich_spans
          FROM blocks b JOIN notes n ON n.id = b.note_id
          WHERE n.stable_id = :sid ORDER BY b.ordinal
          SQL
          rs.each do
            rows << BlockRow.new(rs.read(String), rs.read(String),
              rs.read(String), rs.read(String?))
          end
        end
        snapshot[sid] = rows
      end
      snapshot
    end

    private def self.describe_notes(before : Hash(String, NoteState),
                                    after : Hash(String, NoteState)) : Array(NoteChange)
      changes = [] of NoteChange
      after.each do |sid, now|
        was = before[sid]?
        if was.nil?
          changes << NoteChange.new(sid, now.title, "created")
          next
        end
        if was.parent_stable_id != now.parent_stable_id || was.sort_key != now.sort_key
          changes << NoteChange.new(sid, now.title, "moved")
        end
        changes << NoteChange.new(sid, now.title, "renamed") if was.title != now.title
        if was.format != now.format || was.extension != now.extension || was.icon != now.icon
          changes << NoteChange.new(sid, now.title, "retitled")
        end
        changes << NoteChange.new(sid, now.title, "restyled") unless RichSpans.same?(was.rich_spans, now.rich_spans)
      end
      # Deletions last, and reported under the title they still have
      # here: there is no after-state to name them by, and "Child would
      # be deleted" is the only sentence available.
      before.each do |sid, was|
        changes << NoteChange.new(sid, was.title, "deleted") unless after.has_key?(sid)
      end
      changes
    end

    # Block rows, by identity rather than by ordinal: a block that moved
    # up the note because the one above it went away is not a change to
    # *it*, and ordinals are not something a reader of this report has
    # ever seen.
    #
    # Since #357 that objection is answered rather than contradicted by
    # also reporting `"moved"`. What is compared is a block's position
    # **among the blocks that are here both before and after**, so a row
    # that rose because its neighbour was deleted still holds its place
    # in that sequence and says nothing. What is left is a genuine
    # reorder — theirs', adopted by `Pass#adopt_theirs_order?` — which
    # before this was the one change a drain could make that the preview
    # of that drain did not mention.
    private def self.describe_blocks(after_notes : Hash(String, NoteState),
                                     before : Hash(String, Array(BlockRow)),
                                     after : Hash(String, Array(BlockRow))) : Array(BlockChange)
      changes = [] of BlockChange
      before.each do |sid, was_rows|
        # The note itself went away, or never existed here; either way
        # its `NoteChange` is the whole story and enumerating the lines
        # of a note that is arriving or leaving whole is noise.
        note = after_notes[sid]? || next
        now_rows = after[sid]? || [] of BlockRow
        was_by = was_rows.index_by(&.stable_id)
        now_by = now_rows.index_by(&.stable_id)

        # The survivors, in each snapshot's own order. A block's place in
        # *this* sequence is what "moved" is about — the rows that came
        # or went are reported as themselves below and must not drag
        # their neighbours into a move.
        moved = reordered(
          was_rows.map(&.stable_id).select { |id| now_by.has_key?(id) },
          now_rows.map(&.stable_id).select { |id| was_by.has_key?(id) })

        # A table body row is listed by cell, one line per cell whose
        # value changes, when it has as many cells before as after (plan
        # 1009, TABLE-RESOLVE: frame R1, and burl-coordinator's ruling U6
        # of 2026-11-16 for a row only the copy changed).
        was_cells = TableCells.rows(was_rows.map { |r| {r.stable_id, r.text} })
        now_cells = TableCells.rows(now_rows.map { |r| {r.stable_id, r.text} })

        now_rows.each do |row|
          if old = was_by[row.stable_id]?
            if old.text != row.text || !RichSpans.same?(old.rich_spans, row.rich_spans)
              if (table_row = now_cells[row.stable_id]?) && was_cells.has_key?(row.stable_id) &&
                 (changed = changed_cells(old.text, row.text))
                changed.each do |cell|
                  changes << BlockChange.new(sid, note.title, row.stable_id,
                    "merged", TableCells.label(table_row, cell), cell)
                end
              else
                changes << BlockChange.new(sid, note.title, row.stable_id,
                  "merged", excerpt(row.text))
              end
            end
            # A block can both change text and change place, and gets a
            # row for each: the kinds are facts about the block, the same
            # way `NoteChange`'s are facts about the note.
            if moved.includes?(row.stable_id)
              changes << BlockChange.new(sid, note.title, row.stable_id,
                "moved", excerpt(row.text))
            end
          else
            changes << BlockChange.new(sid, note.title, row.stable_id,
              "added", excerpt(row.text))
          end
        end
        was_rows.each do |row|
          next if now_by.has_key?(row.stable_id)
          changes << BlockChange.new(sid, note.title, row.stable_id,
            "removed", excerpt(row.text))
        end
      end
      changes
    end

    # The cells whose value differs between two spellings of one table
    # row, or nil when the row's cell count changed, or nothing but
    # spacing did: then the whole line is listed.
    private def self.changed_cells(was : String, now : String) : Array(Int32)?
      count = BurlMd::TableSource.cell_count(now)
      return nil unless count == BurlMd::TableSource.cell_count(was)
      changed = (0...count).select do |i|
        BurlMd::TableSource.cell(was, i) != BurlMd::TableSource.cell(now, i)
      end
      changed.empty? ? nil : changed
    end

    # Which of two orderings of the same rows actually moved — and no
    # more than that.
    #
    # `was` and `now` are permutations of one set (the caller restricts
    # both to the blocks present in both snapshots), so the rows that
    # *stayed* are a subsequence common to the two and the rows that
    # moved are what is left. Taking the complement of any common
    # subsequence would be sound; taking the **longest** is what stops
    # one line dragged to the top from being reported as every other line
    # dragged down, which is the only version of this a person would
    # recognise as what they did.
    #
    # A longest increasing subsequence over each row's old index, by
    # patience sorting: `tails[k]` holds the index into `now` of the
    # smallest tail among increasing runs of length `k + 1`, and `back`
    # links each row to its predecessor so the run can be walked back
    # out. `O(n log n)`, and it only runs at all when the two orderings
    # differ.
    private def self.reordered(was : Array(String), now : Array(String)) : Set(String)
      return Set(String).new if was == now
      was_at = {} of String => Int32
      was.each_with_index { |id, index| was_at[id] = index }

      tails = [] of Int32
      back = Array(Int32).new(now.size, -1)
      now.each_with_index do |id, index|
        value = was_at[id]
        low = 0
        high = tails.size
        while low < high
          mid = (low + high) // 2
          if was_at[now[tails[mid]]] < value
            low = mid + 1
          else
            high = mid
          end
        end
        back[index] = low.zero? ? -1 : tails[low - 1]
        if low == tails.size
          tails << index
        else
          tails[low] = index
        end
      end

      stayed = Set(String).new
      cursor = tails.empty? ? -1 : tails[-1]
      while cursor >= 0
        stayed << now[cursor]
        cursor = back[cursor]
      end
      now.reject { |id| stayed.includes?(id) }.to_set
    end

    # How much of a line a preview shows. Long enough that the todo.txt
    # and outline lines burl is mostly made of arrive whole, short enough
    # that a report of forty changes still reads as a list.
    EXCERPT_LIMIT = 72

    # Blocks are lines (#40), so an excerpt is a prefix — but a line
    # pasted in from elsewhere can still carry a tab or a stray newline,
    # and one wrapped row would break the shape of the whole report.
    # Collapsed first, then cut.
    private def self.excerpt(text : String) : String
      flat = text.gsub(/\s+/, " ").strip
      return flat if flat.size <= EXCERPT_LIMIT
      "#{flat[0, EXCERPT_LIMIT - 1].rstrip}..."
    end

    # Attach a scratch copy of the source, refuse or migrate its schema,
    # prove it is a published copy, adopt its objects, and buffer its
    # rows. The scratch is attached read-write and thrown away; the
    # original is never touched.
    #
    # ## Neither decision reads `PRAGMA user_version` any more (#388)
    #
    # This was the last place a schema decision was made off the header
    # integer, which is the shape ADR-0025's 2026-09-06 amendment
    # forbids for *any* decision about a file's schema. #108 rebuilt
    # `WriteTransaction.open`'s guard for this reason and this call site
    # was not brought along. Both halves failed, in opposite directions,
    # on files ADR-0025's own context table names as real:
    #
    # **The refusal fired on a file that was not ahead.** A copy
    # published from a `.burl` the shader branch stamped 7 months before
    # it merged carries a number above this binary's `CURRENT_VERSION`
    # while its schema is byte-for-byte what a fresh database has --
    # `Migrate.run`'s probes having brought it current -- and was
    # refused with "upgrade burl instead", which is advice that cannot
    # help.
    #
    # **And the migrate was skipped on a file that was behind.** A copy
    # stamped *above* `CURRENT_VERSION` but genuinely missing steps --
    # the shader branch's 7 against a master that had since taken 7
    # through 12 -- passed the `version <` test, never got opened, and
    # was adopted with whatever schema it had. That is #160/#162's
    # silent skip, still live here.
    #
    # So: **stop asking.** Open the scratch unconditionally and let
    # `Migrate.run`'s probes decide -- it has been probe-guarded and
    # idempotent since #162, so opening a file with nothing to do costs
    # one open of a file that has already been copied. Then ask the
    # schema, not the number, exactly as #108's guard does.
    #
    # The order is the whole point and it is `Database.open`'s own:
    # `Migrate.run` first, `SchemaKnowledge.remember!` after. So what
    # this reads back is the schema *after* the probes have repaired
    # everything they know how to repair, and anything still extra is
    # genuinely structure this build has never seen. A file that is
    # merely behind reports nothing here, which is the asymmetry
    # `SchemaKnowledge`'s header argues for at length: missing is
    # `Migrate`'s business, extra is this one's.
    private def self.read_source(db : Database, scratch : String, from_network : Bool) : Source
      source_checks!(scratch, from_network)
      db.db.using_connection do |conn|
        conn.exec "ATTACH DATABASE ? AS theirs", scratch
        begin
          claims = source_claims(conn)
          theirs_root = claims.theirs_root
          refuse_bad_ordinals!(conn) # rule:fileordinals

          # `WriteTransaction.open`'s refusals, asked by hand before the
          # first write on this connection (plan 285, UNKNOWNSCHEMA). That
          # write is `.scope_adoption!`'s temp table, inside
          # `.validate_adoption!`: on a replaced or moved-away home,
          # `Replacement`'s commit hook refuses its commit as a bare
          # `constraint failed` (`drain_write_guard_spec.cr` caught it).
          #
          # On a drain `db` is home. On a dry run (`report`) it is a
          # temporary copy of home, which carries home's schema and live
          # tree, so a preview of an import that would be refused is
          # refused too. The copy carries no pool state: a held, replaced
          # or moved-away home still previews, and the drain itself
          # refuses those.
          WriteTransaction.refuse_unwritable!(db.db)
          validate_adoption!(conn, theirs_root)

          # Adoption: the whole reason the rest of the engine runs in
          # one store. A raw window, whose refusals were asked above,
          # before the checks' temp table.
          adopt!(conn, theirs_root)

          source_rows(conn, claims)
        ensure
          # The DROP may not raise past the DETACH: a pooled connection
          # handed back with `theirs` attached fails the next drain's
          # ATTACH, and a raise here would hide the one in flight
          # (burl-support2). A table left behind is harmless, because
          # `.scope_adoption!` drops it before filling it.
          begin
            conn.exec "DROP TABLE IF EXISTS temp.burl_adopt"
          rescue
          end
          conn.exec "DETACH theirs"
        end
      end
    end

    # The file-level refusals, before anything reads a row out of the
    # scratch: theirs' identity DDL, its schema against this build's, its
    # declared references and attachment names. A drain from objects has
    # no file and so none of these; its objects pass `Merkle#ingest!`'s
    # hash check and the route's closure check instead.
    private def self.source_checks!(scratch : String, from_network : Bool) : Nil
      refuse_foreign_identity!(scratch)
      # After the identity check, so a damaged identity table keeps that
      # check's own sentence; both read the raw file before any open.
      refuse_unjudged_file!(scratch, from_network)
      # Unconditionally, and before anything reads a row out of it.
      # `Database.open` runs the probes and caches the schema answer;
      # `#close` forgets it, so the question is asked while it is open.
      #
      # Opening is also the first check the source's store meets (#432):
      # `Migrate`'s superseded-tag sweep drops, on the scratch, every
      # object whose body is not in the current tag for its kind, and
      # everything above it. So kind-against-tag never reaches
      # `.validate_adoption!` below (held by `import_validation_spec.cr`).
      #
      # **A dangling reference is refused here, by import's own check.**
      # It used to be the open's: `Migrate.run` checked foreign keys on
      # every open, and an edge with no object behind it refused there.
      # Since plan 281's OPENFAST that check runs only when the migration
      # wrote, so a source nothing needed to migrate is no longer looked
      # at by it -- and a source is the one file burl opens that it did
      # not write. Every key in it is checked before a row is read, and a
      # dangling one refuses by table, rather than reaching home, whose
      # `foreign_keys=1` would stop the copy with a bare constraint error.
      #
      # Defensive, because this open migrates a file another program wrote
      # (plan 1967, REVIEW 1994 F2; `SchemaTrust`).
      #
      # No example can tell this flag is gone today (an equivalent mutant,
      # kept as defense in depth, as plan 1967 keeps M44's). DEFENSIVE
      # matters only when a write during this open fires one of the copy's
      # own triggers, and none does: `.refuse_unjudged_file!` admits only
      # trigger names `schema.sql` declares, and the migration's one write
      # that fires a trigger, the superseded sweep's DELETE on `objects`,
      # runs after `Migrate` has replaced `objects_keep_annotated` with
      # its own text (`migrate.cr`, the ADR-0056 guard). Any new write here
      # to a table a copy's trigger watches makes the flag live, and is
      # where an example to kill this mutant becomes possible.
      copy =
        begin
          Database.open(scratch, defensive: true)
        rescue ex : Migrate::Error
          raise Refused.new("the source cannot be opened, so nothing was drained -- #{ex.message}")
        end
      unknown =
        begin
          refuse_undeclared_edge_parent!(copy.db)
          # Every other declared reference, the same way (plan 280
          # backlog). The edge check above stays as it is, with its own
          # words: Paul kept that refusal (Fix B), and this adds to it.
          missing = SchemaKnowledge.missing_foreign_keys(copy.db)
          unless missing.empty? # rule:importdeclaredfk
            raise Refused.new("the source cannot be opened, so nothing was drained -- its schema does not " \
                              "declare #{missing.size} reference#{missing.size == 1 ? "" : "s"} this build's " \
                              "does (#{missing.join("; ")}), so its rows cannot be checked against " \
                              "#{missing.size == 1 ? "it" : "them"}")
          end
          # Every table but the two edge tables (burl-coordinator ruled it,
          # 2026-11-28). Their only declared key is `parent_hash`:
          # `child_hash` declares none, so this check never saw a missing
          # child, only a missing parent. The drain reads and adopts edge rows only under objects in the
          # adoption scope (`ADOPT_SCOPE_SQL`), whose parents are objects
          # by construction. An in-scope edge whose child neither file
          # holds is refused by `.refuse_missing_children!`, and a new
          # object's edges are checked by `.check_new_objects!`. So
          # what goes unchecked is an edge or copied-run row outside the
          # closure of theirs' live root, which is never adopted or read.
          # Checking those cost about 3 s of every drain and report on a
          # 13.6M-edge source (plan 247; measured 2026-11-28), most of
          # the work of this check, for rows nothing reads.
          dangling, rows = Stats.dangling_references_of(copy.db, except: SCOPE_CHECKED_EDGE_TABLES)
          unless dangling.empty? # rule:importfk
            named = dangling.map { |ref| "#{ref.table} -> #{ref.parent}, #{ref.rows}" }.join("; ")
            raise Refused.new("the source cannot be opened, so nothing was drained -- it holds " \
                              "#{rows} row#{rows == 1 ? "" : "s"} with dangling references (#{named})")
          end
          refuse_unsafe_attachment_names!(copy.db)
          refuse_forged_attachment_bytes!(copy.db)
          SchemaKnowledge.unknown_objects_for(copy.db)
        ensure
          copy.close
        end
      unless unknown.empty?
        shown = unknown.first(5).join(", ")
        more = unknown.size > 5 ? " and #{unknown.size - 5} more" : ""
        plural = unknown.size == 1 ? "" : "s"
        raise Refused.new(
          "the source's schema includes #{unknown.size} object#{plural} this build does " \
          "not recognize (#{shown}#{more}) -- draining it would apply this build's rules " \
          "to structure it was not written for; open it with a build that understands " \
          "this schema")
      end
    end

    # The copy judged as bytes, before burl's own writer path touches it
    # (plan 1967, REVIEW 1990 D3 and REVIEW 1994 L1). `Database.open` below
    # migrates the copy, and a migration runs the copy's own triggers over
    # its rows, so what it may hold is settled first, on a connection that
    # cannot write:
    #
    # - SQLite's `quick_check` over the whole file. A file burl wrote
    #   passes it; a damaged one, or one written with
    #   `ignore_check_constraints`, is refused before anything parses its
    #   rows. Paid once per import, on the copy.
    # - Every view and trigger must be one this build's `schema.sql`
    #   declares, by type and name. burl's schema has no views, and every
    #   trigger any older format had kept its name, so an honest copy of
    #   any format passes. A body under a known name is not compared here;
    #   `trusted_schema=OFF` bounds what it can call (`SchemaTrust`).
    # - A copy that came over the network (`POST /receive`) must already be
    #   at this build's format. Every burl on a sync is upgraded together,
    #   so an older one is not migrated on a sender's word.
    private def self.refuse_unjudged_file!(scratch : String, from_network : Bool) : Nil
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(scratch))}" \
                    "?initial_pool_size=1&max_pool_size=1&max_idle_pool_size=1")
      begin
        raw.exec "PRAGMA query_only = 1"
        verdict =
          begin
            raw.query_all("PRAGMA quick_check", as: String)
          rescue ex : SQLite3::Exception
            [ex.message || "unreadable"]
          end
        unless verdict == ["ok"]
          raise Refused.new("the source failed SQLite's integrity check (#{verdict.first}), so nothing was drained")
        end
        if from_network
          version = raw.scalar("PRAGMA user_version").as(Int64)
          if version < Migrate::CURRENT_VERSION
            raise Refused.new("the copy sent is notebook format #{version} and this burl is at " \
                              "#{Migrate::CURRENT_VERSION}, so nothing was drained -- upgrade burl " \
                              "on the machine that sent it")
          end
        end
        stray = [] of String
        raw.query("SELECT type, name FROM sqlite_schema WHERE type IN ('view', 'trigger') ORDER BY name") do |rs|
          rs.each do
            type, name = rs.read(String), rs.read(String)
            stray << "#{type} #{name}" unless SchemaKnowledge.declares?(type, name)
          end
        end
        unless stray.empty?
          raise Refused.new("the source's schema includes #{stray.size} " \
                            "#{stray.size == 1 ? "view or trigger" : "views or triggers"} this build " \
                            "does not declare (#{stray.first(5).join(", ")}), so nothing was drained")
        end
      ensure
        raw.close
      end
    end

    # What theirs claims, read with theirs attached and before a byte is
    # adopted: the lineage home published, theirs' live root, the base
    # discovered when there is no lineage, and theirs' fork pin.
    record Claims, copy_id : String?, claimed : String?, theirs_root : String,
      discovered : String?, pin : String?

    # Theirs' line ordinals, read off the attached file before a byte is
    # adopted: each is one `SortKey` could have written, and no two lines
    # of a note share one (the third break pass on 3ac53a8a7). Before this a
    # copy's ordinal ending in "0" drained without a word, and one the
    # merge then had to key between raised `SortKey::Error` out of it, a
    # 500 at `/receive`. A gap on master before lane-updiff, closed here.
    private def self.refuse_bad_ordinals!(conn : DB::Connection, schema : String = "theirs") : Nil
      refuse_bad_note_keys!(conn, schema)
      {"blocks", "guidance_blocks"}.each do |table|
        next unless conn.query_one?("SELECT 1 FROM #{schema}.sqlite_master WHERE type = 'table' AND name = ?", table, as: Int32)
        keys = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
        # Read through typeof: a crafted file's table can hold a BLOB or a
        # number where an ordinal belongs, which a typed read raised on as a
        # 500 (the fourth break pass on 6f31e75bf, NIT 4).
        conn.query("SELECT n.stable_id, typeof(b.ordinal), CAST(b.ordinal AS TEXT) FROM #{schema}.#{table} b JOIN #{schema}.notes n ON n.id = b.note_id") do |rs|
          rs.each do
            sid, kind, text = rs.read(String), rs.read(String), rs.read(String?)
            unless kind == "text" && text # rule:ordinaltext
              raise Refused.new("the source's note #{sid} has an ordinal of type #{kind}, which SortKey never writes, so nothing was drained")
            end
            keys[sid] << text
          end
        end
        keys.each do |sid, ordinals|
          problem = ordinal_problem(ordinals) || next
          raise Refused.new("the source's note #{sid} has #{problem}, which SortKey never writes, so nothing was drained")
        end
      end
    end

    # Theirs' note sort keys, judged as its line ordinals are (REVIEW 1990
    # D4): every key must be one `SortKey` could have written. Two siblings
    # may share one: `SortKey` on one device writes the same first key on
    # two copies, so honest notebooks hold twins (the playground scenarios
    # do), unlike line ordinals, which are unique per note. `Pass#create`
    # stores a key as sent, and the next insert
    # at home between two siblings raises `SortKey::Error` out of
    # `SortKey.key_between` on a key it never writes. Read through typeof,
    # as the ordinals are, for a column holding a BLOB or a number.
    private def self.refuse_bad_note_keys!(conn : DB::Connection, schema : String = "theirs") : Nil
      groups = Hash(String?, Array(String)).new { |h, k| h[k] = [] of String }
      conn.query("SELECT p.stable_id, n.stable_id, typeof(n.sort_key), CAST(n.sort_key AS TEXT) " \
                 "FROM #{schema}.notes n LEFT JOIN #{schema}.notes p ON p.id = n.parent_id") do |rs|
        rs.each do
          parent, sid, kind, text = rs.read(String?), rs.read(String), rs.read(String), rs.read(String?)
          unless kind == "text" && text # rule:notekeytext
            raise Refused.new("the source's note #{sid} has a sort key of type #{kind}, which SortKey never writes, so nothing was drained")
          end
          groups[parent] << text
        end
      end
      refuse_bad_key_groups!(groups)
    end

    # One refusal for a copy's and an upload's note keys: `groups` maps a
    # parent's stable id (nil for the top level) to its children's keys.
    def self.refuse_bad_key_groups!(groups : Hash(String?, Array(String))) : Nil
      groups.each do |parent, keys|
        problem = ordinal_problem(keys, unique: false) || next # rule:notekeycheck
        where = parent ? "under note #{parent}" : "at the top level"
        raise Refused.new("the source's notes #{where} have #{problem}, a sort key SortKey never writes, so nothing was drained")
      end
    end

    private def self.source_claims(conn : DB::Connection) : Claims
      # **Lineage before adoption, and the order is the whole point.**
      #
      # `#prepare` asks the stamped half of this question again below
      # and raises the same refusal, so as a *gate* that half is
      # redundant. What it is not redundant about is when it runs.
      # The adoption a few lines down copies every object out of the
      # source into this store, and until this check moved up here it
      # ran first — so a `.burl` that is a published copy of somebody
      # *else's* database would clear the `is_copy` gate, have its
      # notes adopted, and only then be refused for having no common
      # root, leaving another database's note text inside this one.
      #
      # It is collectable (nothing roots it, so `garbage_count`
      # reports it and `#gc!` frees it), which is what makes this
      # hygiene rather than a leak. But collectable is not gone:
      # until somebody compacts, those bytes are in the file and they
      # travel with the next `publish_copy_to` or export. **A
      # refusal must not be a write.**
      #
      # #195 widened what counts as proof and did not move it: the
      # discovery below reads `theirs.merkle_roots.hash` and nothing
      # else — root hashes, no note, no block, no body — and it still
      # runs before a byte is adopted. `burl_merge_report` is the
      # surface that depends on that, and `import_spec.cr` asserts it
      # by counting objects *and* grepping for the stranger's text.
      #
      # ## Which lineage, out of everything theirs claims (#218, #219)
      #
      # `published_copies` carries two different facts under one
      # primary key: `is_copy = 0` is "I published this copy",
      # `is_copy = 1` is "I *am* this copy". A `.burl` copy is a
      # `VACUUM INTO` of its source and `Database.mark_as_copy`
      # flips only the newly-minted id, so a copy inherits every
      # `is_copy = 1` row its source already carried. A
      # generation-2 copy therefore claims two lineages — its
      # grandparent's and its parent's — and **both claims are
      # true**.
      #
      # This used to read one row and refuse `ambiguous source` on
      # a second, which was the wrong frame: nothing about the file
      # is ambiguous, and the file is not the one being asked. The
      # question is home's — *which of the lineages you claim did I
      # publish* — and the answer is the join: theirs' `is_copy = 1`
      # rows against **home's `is_copy = 0`** ones. Scoping that
      # second half is #219. A row home holds at `is_copy = 1` is
      # the record of home being somebody else's copy; it is not
      # home's to drain against, and resolving it here made a
      # sibling's drain advance home's own `fork:<copy_id>` pin and
      # stamp `consumed_root` on home's own copy-side row —
      # severing home from the database that published *it*.
      #
      # `main.published_copies` rather than an unqualified name for
      # the same reason the old comment gave: the source's own row
      # is the `t.` half, and a file claiming a lineage is exactly
      # the thing that must not be taken at its word.
      #
      # `ORDER BY` is totality, not policy. At most one row can ever
      # match: a file's `is_copy = 1` set is one id per generation
      # of its own copy chain (each `mark_as_copy` flips exactly
      # one), so two of them being ids *home* minted would put home
      # on two branches at once. The ordering keeps that argument
      # out of the control flow rather than resting on it. It keys
      # on home's own `COALESCE(consumed_at, created_at)` because
      # that is the clock beside the state that becomes the base
      # (`consumed_root || fork_root`, see `.stamped_base`) and
      # because both halves are home's clock — the same reason
      # `.discover_base` orders on home's `created_at`. There is no
      # ancestry to order by instead: `merkle_roots` is a set of
      # named trees with no parent links, so "whose fork root is
      # further along history" is not a question this schema can
      # answer without walking objects, and containment is not
      # sequence.
      copy_id = nil.as(String?)
      claimed = nil.as(String?)
      conn.query(<<-SQL) do |rs|
        SELECT t.copy_id, t.fork_root
        FROM theirs.published_copies t
        JOIN main.published_copies h
          ON h.copy_id = t.copy_id AND h.is_copy = 0
        WHERE t.is_copy = 1
        ORDER BY COALESCE(h.consumed_at, h.created_at) DESC, h.copy_id DESC
        LIMIT 1
        SQL
        rs.each do
          copy_id = rs.read(String)
          claimed = Merkle.hex(rs.read(Bytes))
        end
      end

      theirs_root = Merkle.hex?(conn.query_one?(
        "SELECT hash FROM theirs.merkle_roots WHERE name = 'live'", as: Bytes?)) ||
                    raise Refused.new("the source has no live merkle root to drain")

      # ## Which *file*, once the lineage is settled (#224)
      #
      # The join above answers a question about lineages, and it
      # answers it correctly. It does not answer the one the stamped
      # fast path below actually rests on, which is about a **file**:
      # is this the copy home published, or merely a file that
      # inherited that copy's row? A `.burl` copy is a `VACUUM INTO`
      # of its source and a `cp` is not even that, so *every*
      # descendant of the copy carries the row, the `fork:<copy_id>`
      # pin, and — after a drain — the `consumed_root` home wrote
      # back. Whatever home stamps into a file gets copied along with
      # the file, so **home cannot prove which file it published**.
      # There is no identity to appeal to: two byte-identical `.burl`
      # files are the same file, and `cp` makes two of them.
      #
      # What home *can* prove is which trees a file holds, and that
      # is enough, because the stamp only ever mattered as a claim
      # about trees. So the fast path keeps two gates, one per claim
      # the stamp makes, and failing either is not a refusal — it
      # drops `copy_id` and the drain becomes a discovery, which is
      # the mechanism #195 already built for a file home did not
      # stamp. A `cp` sibling has to keep draining (#195); what must
      # stop is what it does to home's bookkeeping on the way past.
      #
      # **Gate one: theirs must not be provably a descendant of the
      # copy.** Only a copy-out mints a `published_copies` row, and
      # `Database.mark_as_copy` flips exactly the newly-minted one to
      # `is_copy = 1`. So a file saying "I am the copy in lineage X"
      # for an X home holds no row for at all was written by a
      # copy-out that happened *downstream* of home — it is a
      # grandchild, not the child. (Home's own `is_copy = 1` rows
      # count as rows here: a copy inherits those from its source, so
      # the real copy of a home that is itself somebody's copy
      # carries them and must not trip this.) The test is sound in
      # one direction only, which is the honest half of it: a `cp`
      # leaves no trace whatsoever and is caught by gate two, later,
      # or not at all.
      #
      # **Gate two: theirs must *name* the tree home recorded as this
      # lineage's base** (`consumed_root || fork_root`). This is
      # `.discover_base`'s test with a single candidate, and it is
      # sound for exactly the same reason: a tree both files name is
      # a tree both files held, and nothing weaker makes a base
      # honest. Home's record is about a lineage, and since #218 a
      # lineage is a *set* of files — so a root one of them drained
      # from is not a root the others ever held, and using it as
      # their base reads everything the first one contributed as a
      # theirs-side deletion and reverts it. Silently. That is #224.
      #
      # Named and not merely present in `objects`, for the reason
      # `.discover_base` measures at length: a store holds a root for
      # every state it passed *through*, so presence would let an
      # imposter's root pass whenever it happened to coincide with
      # one.
      if copy_id
        recorded = recorded_base(conn, copy_id)
        if recorded.nil? || descendant_of_copy?(conn) ||
           !names_root?(conn, recorded)
          copy_id = nil
          claimed = nil
        end
      end

      discovered = nil.as(String?)
      if copy_id.nil?
        # No lineage home published, so there is no stamp worth
        # anything here and the roots have to answer instead: a copy
        # of a stranger's database, a copy of a copy of *this* one
        # whose only claims are lineages somebody else published,
        # and bytes copied with `cp` all arrive here and are judged
        # the same way — as does, since #224, a file carrying a
        # lineage home *did* publish that cannot stand where home
        # recorded that lineage standing. Since #195 that is the
        # general mechanism and not a fallback of last resort.
        discovered = discover_base(conn, theirs_root, theirs_named_rows(conn))
      end

      pin = copy_id ? Merkle.hex?(conn.query_one?(
        "SELECT hash FROM theirs.merkle_roots WHERE name = :name",
        "fork:#{copy_id}", as: Bytes?)) : nil

      # ADR-0055: an unreadable `skipped_attachments` record refuses the
      # drain here, before the adoption below writes a byte
      # (burl-coordinator, 2026-11-04).
      %w[main theirs].each { |schema| Import.recorded_skips(conn, schema, "") }
      Claims.new(copy_id, claimed, theirs_root, discovered, pin)
    end

    # Theirs' rows, read with theirs attached and after the adoption.
    private def self.source_rows(conn : DB::Connection, claims : Claims, schema : String = "theirs", home : DB::Connection = conn) : Source
      notes = {} of String => TheirNote
      conn.query(<<-SQL) do |rs|
        SELECT n.stable_id, p.stable_id, n.sort_key, n.title, n.format,
               n.extension, n.icon, n.rich_spans, n.archived, n.deleted
        FROM #{schema}.notes n LEFT JOIN #{schema}.notes p ON p.id = n.parent_id
        SQL
        rs.each do
          note = TheirNote.new(
            stable_id: rs.read(String), parent_stable_id: rs.read(String?),
            sort_key: rs.read(String), title: rs.read(String),
            format: rs.read(String), extension: rs.read(String?),
            icon: rs.read(String?), rich_spans: rs.read(String?),
            archived: rs.read(Int64) != 0, deleted: rs.read(Int64) != 0)
          notes[note.stable_id] = note
        end
      end

      blocks = Hash(String, Array(TheirBlock)).new { |h, k| h[k] = [] of TheirBlock }
      conn.query(<<-SQL) do |rs|
        SELECT n.stable_id, b.stable_id, b.ordinal, b.text, b.rich_spans
        FROM #{schema}.blocks b JOIN #{schema}.notes n ON n.id = b.note_id
        ORDER BY b.note_id, b.ordinal
        SQL
        rs.each do
          note_sid = rs.read(String)
          blocks[note_sid] << TheirBlock.new(
            stable_id: rs.read(String), ordinal: rs.read(String),
            text: rs.read(String), rich_spans: rs.read(String?))
        end
      end

      # #525. The blocks query directly above, against the
      # other set. A source written by a build without
      # `guidance_blocks` has no such table, and "no guidance" is the
      # true answer about those bytes -- a drain from an older `.burl`
      # is ordinary and must not be an error, the same reasoning
      # `.parse_note` applies to a v3 object's attachments. In practice
      # the read never sees that case: `.read_source` opens the scratch
      # through `Database.open`, and `Migrate.run` creates a missing
      # `guidance_blocks` first. The guard below is the defensive half,
      # kept so this read does not depend on that ordering.
      #
      # **Asked of the schema, not inferred from an error**, as the
      # annotations read below is (plan 280, lane-guidancedrain). This
      # was a `rescue SQLite3::Exception`, and a table that is present
      # but unreadable read as "no guidance": when the copy had edited
      # a note's guidance, its whole guidance arrived as empty and the
      # three-way merge took that as theirs deleting every line --
      # home's three lines went to none, and the drain returned as if
      # nothing had happened. Every other failure now refuses the drain.
      guidance = Hash(String, Array(TheirBlock)).new { |h, k| h[k] = [] of TheirBlock }
      if conn.query_one?("SELECT 1 FROM #{schema}.sqlite_master WHERE type = 'table' AND name = 'guidance_blocks'", as: Int32)
        conn.query(<<-SQL) do |rs|
          SELECT n.stable_id, g.stable_id, g.ordinal, g.text, g.rich_spans
          FROM #{schema}.guidance_blocks g JOIN #{schema}.notes n ON n.id = g.note_id
          ORDER BY g.note_id, g.ordinal
          SQL
          rs.each do
            note_sid = rs.read(String)
            guidance[note_sid] << TheirBlock.new(
              stable_id: rs.read(String), ordinal: rs.read(String),
              text: rs.read(String), rich_spans: rs.read(String?))
          end
        end
      end

      # ADR-0052: a source written before schema 27 has no `annotations`
      # table, and "no remarks" is the true answer about it. **Asked of
      # the schema, not inferred from an error**, as the guidance read
      # above now is too: the read names the amendment's removal columns, and
      # a failing SELECT taken as "no table" would drain every remark
      # away as if the copy had none (ADR-0052's 2026-10-07 amendment).
      annotations = Hash(String, Array(Annotations::Annotation)).new { |h, k| h[k] = [] of Annotations::Annotation }
      if conn.query_one?("SELECT 1 FROM #{schema}.sqlite_master WHERE type = 'table' AND name = 'annotations'", as: Int32)
        conn.query("SELECT #{Annotations::COLUMNS} FROM #{schema}.annotations") do |rs|
          rs.each { row = Annotations.read_row(rs); annotations[row.note_stable_id] << row }
        end
      end

      Source.new(claims.copy_id, claims.claimed, claims.theirs_root, claims.pin, notes, blocks,
        claims.discovered, guidance, annotations, read_identity(conn, schema, home), Import.attachment_rows(conn, schema),
        FileSettings.rows_on(conn, schema),
        skips: Import.recorded_skips(conn, schema, "", theirs: true),
        drains: Import.unsettled_old_drains(conn, schema, ""),
        answers: WriteConflicts.answers(conn, schema),
        shaders: DecorDrain.shaders_on(conn, schema),
        bindings: DecorDrain.bindings_on(conn, schema))
    end

    # Refuses a source whose identity tables were made under any DDL but
    # this build's (plan 411, ID1-SCHEMA-GUARD). `Migrate#to_v32` creates
    # a table only when it is absent, so a table the source already has
    # keeps whatever DDL made it. A weaker one can hold rows home's CHECKs
    # refuse: the union skips them, `.identity_missing?` counts them
    # missing, and every later drain opens a write window for nothing. An
    # older one lacks columns home reads, and the drain fails on "no such
    # column" (burl-support's Z2 and L1).
    #
    # Read off the raw file before `Database.open`, because migrating such
    # a file can fail first: `#to_v32` builds the writes index over
    # columns an older table lacks. A table the source does not have yet
    # is not refused; the migration creates it as this build defines it.
    # An index is reported under its table, which is what a person can
    # find. The sentence is Paul's pick (question prompt, "Shorter, no
    # blame").
    #
    # The comparison is exact. A file made from schema.sql and one
    # `#to_v32` migrated store the same text, because `<<-SQL` strips the
    # heredoc's indentation (`identity_schema_spec`, "drains a copy whose
    # identity tables were made by migrating it from v31"). If the two
    # spellings drift, every copy made from schema.sql is refused, and
    # each drain example in that file goes red.
    #
    # Three more shapes are refused, each crafted, none reachable from a
    # file burl wrote (burl-support's pass on this guard, G1-G3):
    # - Matching DDL can still hold rows its CHECKs refuse, written with
    #   `PRAGMA ignore_check_constraints`; that is Z2 again. So each table
    #   present must pass `PRAGMA quick_check`, which reports a CHECK a
    #   row breaks.
    # - SQLite names are case-insensitive, so a table named
    #   `Attribution_Writes` is this one, and is looked up as such. Missed,
    #   it makes `#to_v32`'s CREATE fail with "already exists".
    # - `attribution_writes` without its index can hold the same write
    #   twice, and `#to_v32`'s CREATE UNIQUE INDEX then fails. A file burl
    #   wrote has both or neither, because both are made in one step.
    private def self.refuse_foreign_identity!(scratch : String) : Nil
      expected = Migrate::IDENTITY_DDL.to_a.map { |name, ddl| {name, name, ddl} }
      expected << {"attribution_writes_one_statement", "attribution_writes", Migrate::ATTRIBUTION_WRITES_ONE_STATEMENT}
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(scratch))}")
      begin
        present = expected.select do |(name, table, ddl)|
          stored = raw.query_one?("SELECT sql FROM sqlite_schema WHERE name = ? COLLATE NOCASE", name, as: String?)
          refuse_identity!(table) unless stored.nil? || stored == ddl
          !stored.nil?
        end.map(&.[0])
        refuse_identity!("attribution_writes") if present.includes?("attribution_writes") &&
                                                  !present.includes?("attribution_writes_one_statement")
        Migrate::IDENTITY_DDL.each_key do |table|
          next unless present.includes?(table)
          verdict = raw.query_all("PRAGMA quick_check(#{table})", as: String)
          refuse_identity!(table) unless verdict == ["ok"]
        end
      ensure
        raw.close
      end
    end

    private def self.refuse_identity!(table : String) : NoReturn
      raise Refused.new("the source's identity table #{table} is not the one notebook format 32 " \
                        "defines, so nothing was drained")
    end

    # Theirs' rows in the identity tables (plan 411 ID1-SCHEMA), under
    # home's column names. The scratch was opened through `Database.open`,
    # so it has every table; the probe is the defensive half, as the
    # guidance read's is.
    private def self.read_identity(conn : DB::Connection, schema : String = "theirs", home : DB::Connection = conn) : IdentityRows
      rows = IdentityRows.new
      Migrate::IDENTITY_DDL.each_key do |table|
        next unless conn.query_one?("SELECT 1 FROM #{schema}.sqlite_master WHERE type = 'table' AND name = ?", table, as: Int32)
        columns = home.query_all("SELECT name FROM pragma_table_info(?, 'main') ORDER BY cid", table, as: String)
        found = [] of Array(DB::Any)
        # In the order the rows arrived there, so they arrive here in it and
        # the reader can tell which came last (`Attribution.line_author`).
        # A bare scan is rowid order today; this keeps it so if a plan ever
        # reads the key's covering index instead, as a fork's `WHERE` does.
        conn.query("SELECT #{columns.join(", ")} FROM #{schema}.#{table} ORDER BY rowid") do |rs|
          rs.each { found << columns.map { rs.read.as(DB::Any) } }
        end
        rows[table] = {columns, found}
      end
      rows
    end

    # Adds the identity rows home lacks. `INSERT OR IGNORE` against each
    # table's key, which is the whole statement (schema.sql), so a row
    # both files hold stays one row, and a row that differs from home's in
    # anything but its timestamp lands beside it. Nothing is verified
    # here: a reader checks a signature when it uses the row. Returns how
    # many landed.
    def self.union_identity!(conn : DB::Connection, rows : IdentityRows) : Int64
      added = 0_i64
      rows.each do |table, (columns, found)|
        sql = "INSERT OR IGNORE INTO #{table} (#{columns.join(", ")}) " \
              "VALUES (#{Array.new(columns.size, "?").join(", ")})"
        found.each { |row| added += conn.exec(sql, args: row).rows_affected }
      end
      added
    end

    # Whether home lacks any of `rows`, asked before a write window is
    # opened for them. A row is held when one matches it in every column
    # but the timestamp, which is each table's key.
    def self.identity_missing?(conn : DB::Connection, rows : IdentityRows) : Bool
      !identity_missing_rows(conn, rows).empty?
    end

    # What theirs' decoration does at home (plan 1857 FORKDECOR,
    # `DecorDrain`). The base is what home consumed of this fork last time
    # (`decor_base.<copy_id>`), else what the fork records it was written
    # with (its `decor_base`), else none.
    def self.decoration_plan(conn : DB::Connection, source : Source) : DecorDrain::Plan
      consumed = source.copy_id.try do |id|
        conn.query_one?("SELECT value FROM main.file_settings WHERE key = ?", FileSettings.decor_base_key(id), as: String)
      end
      base = DecorDrain::Base.parse(consumed || source.settings["decor_base"]?.try(&.value))
      DecorDrain.plan(base, DecorDrain.shaders_on(conn), source.shaders, DecorDrain.bindings_on(conn), source.bindings)
    end

    # Applies `plan` on `conn`, then records the fork's decoration as home
    # has now consumed it, so the next drain of this fork diffs from here.
    # Raw writes, as the rest of a pass makes: the caller rebuilds or
    # republishes the root. Nothing at all when the plan changes nothing.
    def self.apply_decoration!(conn : DB::Connection, source : Source, plan : DecorDrain::Plan, device : String) : Nil
      return if plan.rows.empty?
      plan.writes.each do |write|
        case write.kind
        when :set_source
          conn.exec("UPDATE main.shaders SET source = ? WHERE name = ?", write.value, write.key)
        when :create
          conn.exec("INSERT INTO main.shaders (name, source, created_at, updated_at) VALUES (?, ?, ?, ?)",
            write.key, write.value, write.created_at, write.updated_at)
        when :delete_shader
          conn.exec("DELETE FROM main.shaders WHERE name = ?", write.key)
        when :bind
          conn.exec(<<-SQL, write.key, write.value, write.created_at, write.updated_at)
            INSERT INTO main.bindings (region, shader, created_at, updated_at) VALUES (?, ?, ?, ?)
            ON CONFLICT(region) DO UPDATE SET shader = excluded.shader
            SQL
        when :unbind
          conn.exec("DELETE FROM main.bindings WHERE region = ?", write.key)
        end
      end
      if id = source.copy_id
        conn.exec(<<-SQL, FileSettings.decor_base_key(id), DecorDrain.base_json(source.shaders, source.bindings), device)
          INSERT INTO main.file_settings (key, value, device) VALUES (?, ?, ?)
          ON CONFLICT(key) DO UPDATE
            SET value = excluded.value, device = excluded.device,
                updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
          SQL
      end
    end

    # How many `recipe_runs` rows of `rows` home lacks (plan 430 slice 6).
    def self.runs_missing(conn : DB::Connection, rows : IdentityRows) : Int32
      identity_missing_rows(conn, rows)["recipe_runs"]?.try { |(_, found)| found.size } || 0
    end

    # `rows` less the ones home holds, per table, in the order given, and
    # no entry for a table with none missing. The one definition of "home
    # lacks it": `.identity_missing?` asks it before a write window opens,
    # and the pass asks it before the union, so what the preview names is
    # what lands.
    def self.identity_missing_rows(conn : DB::Connection, rows : IdentityRows,
                                   keys : Hash(String, Array(String)) = Migrate::IDENTITY_KEYS) : IdentityRows
      missing = IdentityRows.new
      rows.each do |table, (columns, found)|
        # A table that names its key is asked by that key alone (so a
        # `detail` or a clock that differs is the same row); every other
        # table by all its columns but the time ones, as before.
        keyed = if named = keys[table]?
                  named.map { |c| columns.index(c) || raise "#{table} has no key column #{c}" }
                else
                  columns.each_index.reject { |i| columns[i].in?("at", "created_at") }.to_a
                end
        sql = "SELECT 1 FROM #{table} WHERE #{keyed.map { |i| "#{columns[i]} IS ?" }.join(" AND ")}"
        lacking = found.select { |row| conn.query_one?(sql, args: keyed.map { |i| row[i] }, as: Int64).nil? }
        missing[table] = {columns, lacking} unless lacking.empty?
      end
      missing
    end

    # The preview's row for each of `halves` (cross_signatures rows as
    # read): the signer's name as the machine picker shows it, and whether
    # the reciprocal half is in `conn`. Asked after the union, over the
    # file the half landed in. A name of "(no name)" means no root key
    # under the signer's fingerprint is held.
    def self.identity_links(conn : DB::Connection, halves : {Array(String), Array(Array(DB::Any))}) : Array(IdentityLink)
      columns, found = halves
      signer = columns.index!("signer_fingerprint")
      signed = columns.index!("signed_fingerprint")
      found.map do |row|
        name = conn.query_one?("SELECT name FROM identity_keys WHERE fingerprint = ? AND kind = 'root' ORDER BY name LIMIT 1",
          row[signer].as(String), as: String)
        completes = !conn.query_one?(
          "SELECT 1 FROM cross_signatures WHERE signer_fingerprint = ? AND signed_fingerprint = ? LIMIT 1",
          row[signed].as(String), row[signer].as(String), as: Int64).nil?
        IdentityLink.new(Identity::Link.display_name(name || ""), completes)
      end
    end

    # `halves` as read, split into the ones that count and the ones whose
    # key is ended in `conn` (plan 411 F4b): a half by a key that is ended,
    # or over one. Asked after the union, so a revocation that came in the
    # same drain sets aside the halves that came with it.
    def self.split_ended_halves(conn : DB::Connection, halves : HalfRows) : {HalfRows, HalfRows}
      columns, found = halves
      signer = columns.index!("signer_fingerprint")
      signed = columns.index!("signed_fingerprint")
      kept, links = found.partition do |row|
        Identity::Link.revoked?(conn, row[signer].as(String)) || Identity::Link.revoked?(conn, row[signed].as(String))
      end
      {({columns, links}), ({columns, kept})}
    end

    # The preview's row for each half set aside (`f4b-p3`): the name of the
    # key that is ended, the signer's when both are.
    def self.identity_kept(conn : DB::Connection, halves : {Array(String), Array(Array(DB::Any))}) : Array(IdentityKept)
      columns, found = halves
      signer = columns.index!("signer_fingerprint")
      signed = columns.index!("signed_fingerprint")
      found.map do |row|
        ended = Identity::Link.revoked?(conn, row[signer].as(String)) ? row[signer].as(String) : row[signed].as(String)
        IdentityKept.new(Identity::Link.display_name(Identity.root_name(conn, ended) || ""))
      end
    end

    # The preview's row for each revocation that would end a key (`f4b-p1`
    # and `f4b-p2`), asked after the union over the file it landed in. The
    # key is this machine's own when it is the root this file's identity
    # store names for it.
    def self.identity_revocations(conn : DB::Connection, rows : {Array(String), Array(Array(DB::Any))}) : Array(IdentityRevocation)
      columns, found = rows
      revoker = columns.index!("revoker_fingerprint")
      revoked = columns.index!("revoked_fingerprint")
      signature = columns.index!("signature")
      home = Attribution.identity.try(&.for_file(Attribution.file_of(conn))).try(&.fingerprint)
      found.compact_map do |row|
        by = row[revoker].as(String)
        ended = row[revoked].as(String)
        next unless Identity::Link.valid_revocation?(conn, by, ended, row[signature].as(Bytes))
        IdentityRevocation.new(Identity::Link.display_name(Identity.root_name(conn, ended) || ""), ended == home,
          Identity::Link.display_name(Identity.root_name(conn, by) || ""))
      end
    end

    # Everything the adoption in `.read_source` would write, checked
    # before it writes any of it (#432). Raises `Refused`, naming the
    # first thing wrong; nothing is written either way.
    #
    # Adoption is `INSERT OR IGNORE`, so a row home already holds is never
    # overwritten, and what lands is exactly two populations:
    #
    # - **Objects home does not hold.** Each one's hash must be the
    #   digest of its body and edges, and its kind's parser must read it
    #   whole (`Merkle.check_object!`). Every reader after this one looks
    #   objects up by hash and trusts what comes back, and
    #   `Merkle::Diff.between_roots` decides the whole merge that way, so
    #   the key has to be checked here or nowhere. Each edge one names
    #   must be an object one of the two files holds. A list stored as a
    #   delta is resolved first (`EdgeLists.resolve`), so the digest is
    #   over the list the object hashes over, and a delta that breaks a
    #   writer's rule is refused as damage before it is read.
    #
    # Only objects home lacks are hashed, so a drain pays for what the
    # copy wrote since the two last met, not for the whole store. Edges
    # under an object home holds are never compared with home's: two files
    # can store one hash in different forms, a full list in one and a
    # delta in the other (ADR-0063). Instead home never takes the source's
    # rows for an object home holds, which `.adopt!` makes true under the
    # write lock, and `.source_object` reads home's rows for such an object.
    #
    # Then the tree being drained must name each note once
    # (`.refuse_twice_named_notes!`). That one walks the whole tree,
    # because a note can be named twice by a new object and a held one.
    private def self.validate_adoption!(conn : DB::Connection, theirs_root : String) : Nil
      scope_adoption!(conn, theirs_root)
      refuse_missing_children!(conn)
      check_new_objects!(conn)
      refuse_twice_named_notes!(conn, theirs_root)
    end

    # A copy's tree that names one note twice -- at the top and under
    # another note, say -- with every object valid on its own. burl's
    # writer never makes one; a damaged or forged upload can. Before this
    # (plan 280, lane-twicenamed) such a copy drained with no error and no
    # conflict: `Merkle::Diff` paired the first placement it met and
    # dropped the other, so which one survived was a property of the walk
    # (measured on 0bb3d6fe). Refused here, before adoption, naming the
    # note by title and stable id, since a copy's note ids are not home's.
    #
    # Run after the per-object checks, so every object it parses is either
    # checked or home's own, and an object neither file holds was already
    # refused. A home object that does not parse is named as
    # `Merkle#note_object` names it (`Merkle::UnreadableNote`), because
    # this walk now meets it before `Merkle::Diff` does (burl-support's
    # break pass).
    private def self.refuse_twice_named_notes!(conn : DB::Connection, theirs_root : String) : Nil
      body, edges = source_object(conn, theirs_root)
      queue = Merkle.parse_root_object(body, edges).children
      seen = Set(String).new
      store = Merkle.new(conn)
      while hash = queue.pop?
        body, edges = source_object(conn, hash)
        note = begin
          Merkle.parse_note(hash, body, edges)
        rescue ex : Merkle::Error
          raise store.unreadable_note(hash) || ex
        end
        unless seen.add?(note.stable_id)
          damaged!("its tree names note #{note.title.inspect} (#{note.stable_id}) twice")
        end
        queue.concat(note.children)
      end
    end

    # An object's body and edges as the drain will see them after
    # adoption: home's row when home holds it, since `INSERT OR IGNORE`
    # keeps home's row, and the source's otherwise.
    private def self.source_object(conn : DB::Connection, hash : String) : {String, Array(String)}
      key = Merkle.bin(hash)
      {"main", "theirs"}.each do |file|
        body = conn.query_one?("SELECT body FROM #{file}.objects WHERE hash = ?", key, as: String) || next
        return {body, resolved(conn, key, file).map { |b| Merkle.hex(b) }}
      end
      damaged!("its tree names #{hash}, which neither file holds")
    end

    # `hash`'s list in `file`, with a list that breaks a writer's rule
    # refused as the drain's damage.
    private def self.resolved(conn : DB::Connection, hash : Bytes, file : String) : Array(Bytes)
      EdgeLists.resolve(conn, hash, file)
    rescue ex : EdgeLists::Damaged
      damaged!(ex.message.to_s)
    end

    # The objects of the source's live tree that home lacks, the only ones
    # adoption copies and the only ones whose edges `.refuse_missing_children!`
    # reads: on a drain that is what the copy wrote since the two last
    # met, 50 objects of 192,642 in plan 1509's measurement. Dropped with
    # the `ATTACH` in `.read_source`'s `ensure`.
    #
    # **Every statement that reads it starts from it, by `CROSS JOIN`.**
    # SQLite treats `CROSS JOIN` as a fixed join order, and without one
    # the planner, which has no statistics here (burl never runs
    # `ANALYZE`), puts `theirs.object_edges` outside and probes this
    # table once per edge: a scan of every edge in the store, 2.37 s on
    # 3,063,306 edges against 0.003 s. `import_adoption_scope_spec.cr`
    # asks each statement's plan.
    #
    # `OR IGNORE`, because it runs twice (`.adopt!`) and because the
    # attached file's own `objects` key is not this code's to trust
    # (burl-support2).
    #
    # **Only the tree being drained** (plan 247, FORKCLOSURE): the objects
    # theirs' live root reaches, not every object theirs holds. A drain
    # copies none of theirs' `merkle_roots` into home, so an object only
    # theirs' checkpoints, history or garbage reach would be unreachable
    # at home the moment it landed. Adopting the whole store did exactly
    # that: one phone drain after a compaction brought back 911,521 edge
    # rows, every one unreachable (measured on a copy of burl.burl,
    # 2026-11-27). The base is in home already (`fork:<copy_id>` or a
    # root both files name), and a queued conflict's theirs side is in
    # this tree. The walk does not stop at objects home holds, so an
    # object home lost after the first fill is still found under the
    # write lock (`.adopt!`).
    # The tables whose rows the drain reads only inside this scope, so the
    # source's foreign-key check leaves them out (`.read_source`).
    SCOPE_CHECKED_EDGE_TABLES = ["object_edges", "edge_copies"]

    ADOPT_SCOPE_SQL = <<-SQL
      WITH RECURSIVE tree(hash) AS (
          SELECT :root
          UNION
          SELECT e.child_hash FROM tree t CROSS JOIN theirs.object_edges e ON e.parent_hash = t.hash
      )
      INSERT OR IGNORE INTO temp.burl_adopt (hash)
      SELECT o.hash FROM tree t CROSS JOIN theirs.objects o ON o.hash = t.hash
       WHERE NOT EXISTS (SELECT 1 FROM main.objects m WHERE m.hash = o.hash)
      SQL

    ADOPT_OBJECTS_SQL = <<-SQL
      INSERT OR IGNORE INTO objects (hash, kind, size, body)
      SELECT o.hash, o.kind, o.size, o.body
        FROM temp.burl_adopt a CROSS JOIN theirs.objects o ON o.hash = a.hash
      SQL

    ADOPT_EDGES_SQL = <<-SQL
      INSERT OR IGNORE INTO object_edges (parent_hash, seq, child_hash)
      SELECT e.parent_hash, e.seq, e.child_hash
        FROM temp.burl_adopt a CROSS JOIN theirs.object_edges e ON e.parent_hash = a.hash
      SQL

    # A delta's copied runs (ADR-0063), beside its `object_edges` rows.
    ADOPT_COPIES_SQL = <<-SQL
      INSERT OR IGNORE INTO edge_copies (parent_hash, seq, base_seq, len)
      SELECT c.parent_hash, c.seq, c.base_seq, c.len
        FROM temp.burl_adopt a CROSS JOIN theirs.edge_copies c ON c.parent_hash = a.hash
      SQL

    MISSING_CHILDREN_SQL = <<-SQL
      SELECT e.parent_hash, e.seq, e.child_hash
        FROM temp.burl_adopt a CROSS JOIN theirs.object_edges e ON e.parent_hash = a.hash
       WHERE NOT EXISTS (SELECT 1 FROM theirs.objects t WHERE t.hash = e.child_hash)
         AND NOT EXISTS (SELECT 1 FROM main.objects m WHERE m.hash = e.child_hash)
       LIMIT 1
      SQL

    # The statements that read `temp.burl_adopt`, by name, for the spec.
    ADOPTION_SCOPED_SQL = {
      "adopt objects"    => ADOPT_OBJECTS_SQL,
      "adopt edges"      => ADOPT_EDGES_SQL,
      "adopt copies"     => ADOPT_COPIES_SQL,
      "missing children" => MISSING_CHILDREN_SQL,
    }

    # Fills `temp.burl_adopt` on `conn`, where `theirs` is attached, from
    # `theirs_root`, the live root being drained.
    def self.scope_adoption!(conn : DB::Connection, theirs_root : String) : Nil
      conn.exec "DROP TABLE IF EXISTS temp.burl_adopt"
      conn.exec "CREATE TEMP TABLE burl_adopt (hash BLOB PRIMARY KEY) WITHOUT ROWID"
      conn.exec ADOPT_SCOPE_SQL, Merkle.bin(theirs_root)
    end

    # The foreign-key check above sees only the keys a table declares, and
    # the schema check (`SchemaKnowledge.unknown_objects_for`) reports only
    # what is extra, never a key that is missing. So a source whose
    # `object_edges` was created without `REFERENCES objects(hash)` passes
    # both while holding edges whose parent no file holds. The adoption is
    # scoped to the objects home lacks, so such an edge is never read:
    # the copy would drain, with it left behind, where copying the whole
    # store failed on home's own foreign key (burl-support2's D1, plan
    # 1509). The key is asked for by name, which costs nothing.
    private def self.refuse_undeclared_edge_parent!(db : DB::Database) : Nil
      declared = false
      db.query("PRAGMA foreign_key_list(object_edges)") do |rs|
        rs.each do
          rs.read # id
          rs.read # seq
          table = rs.read(String)
          from = rs.read(String)
          to = rs.read(String?)
          declared = true if table == "objects" && from == "parent_hash" && to == "hash"
        end
      end
      return if declared
      raise Refused.new("the source cannot be opened, so nothing was drained -- its object_edges " \
                        "table does not declare its parent_hash a reference to objects, so its " \
                        "edges cannot be checked")
    end

    # Copies the scope into home in one `BEGIN IMMEDIATE`: objects, then
    # their edges, so `object_edges.parent_hash`'s foreign key always has
    # its target. Content-addressed, so `OR IGNORE` is exact.
    #
    # **The scope is filled again first, under the write lock.** It was
    # filled before the checks, seconds earlier on a large store, and
    # nothing serializes a drain against another process's
    # `Merkle#gc!` or `#squash_note!` but SQLite's own lock. An object
    # home held then, unreachable, can be collected in between, and the
    # copy's tree may name it (a note edited back to old text). Adopting
    # the whole store re-landed it; the scope has to see that home no
    # longer holds it, or the merged tree names an object home lacks
    # (burl-support2, read off source). The refill is the 0.06 s query,
    # and `OR IGNORE` keeps what the first fill found.
    #
    # **Then every hash home holds now leaves the scope.** Home may have
    # stored one in the gap, and its form can differ from the source's: a
    # full list at home, a delta in the source (ADR-0063). Copying the
    # source's rows beside home's would leave home's object reading as a
    # broken delta. So only hashes home lacks under this lock get rows.
    #
    # **And what the refill added is checked here.** Home held those
    # objects during the checks, so `.check_new_objects!` never saw them,
    # and home's collection removed them since. They are checked the same
    # way, inside the lock.
    def self.adopt!(conn : DB::Connection, theirs_root : String) : Nil
      conn.exec "BEGIN IMMEDIATE"
      begin
        conn.exec "DROP TABLE IF EXISTS temp.burl_adopt_checked"
        conn.exec "CREATE TEMP TABLE burl_adopt_checked (hash BLOB PRIMARY KEY) WITHOUT ROWID"
        conn.exec "INSERT INTO temp.burl_adopt_checked SELECT hash FROM temp.burl_adopt"
        conn.exec ADOPT_SCOPE_SQL, Merkle.bin(theirs_root)
        conn.exec "DELETE FROM temp.burl_adopt WHERE hash IN (SELECT hash FROM main.objects)"
        conn.query_all("SELECT hash FROM temp.burl_adopt WHERE hash NOT IN (SELECT hash FROM temp.burl_adopt_checked)",
          as: Bytes).each { |hash| check_one!(conn, hash) }
        conn.exec ADOPT_OBJECTS_SQL
        conn.exec ADOPT_EDGES_SQL
        conn.exec ADOPT_COPIES_SQL
        conn.exec "COMMIT"
      rescue ex
        begin
          conn.exec "ROLLBACK"
        rescue
        end
        raise ex
      end
    end

    # An edge of an object home lacks must name an object one of the two
    # files holds.
    private def self.refuse_missing_children!(conn : DB::Connection) : Nil
      conn.query(MISSING_CHILDREN_SQL) do |rs|
        rs.each do
          parent = Merkle.hex(rs.read(Bytes))
          seq = rs.read(Int64)
          damaged!("object #{parent} names #{Merkle.hex(rs.read(Bytes))} at edge #{seq}, " \
                   "which neither file holds")
        end
      end
    end

    # The first population, one object at a time, its edges beside it in
    # `seq` order, so memory holds one object rather than the copy's
    # whole store. A child's kind is home's when home holds it: adoption
    # keeps home's row, and the source's row for that hash is never
    # checked. A list stored as a delta starts with its base row
    # (`seq = -1`); its rows are not its list, so it is set aside and
    # checked after the stream, from its resolved list (`.check_one!`).
    private def self.check_new_objects!(conn : DB::Connection) : Nil
      current = nil.as({String, String, Int64, String}?)
      edges = [] of String
      edge_kinds = [] of String?
      deltas = [] of Bytes
      delta = false
      conn.query(<<-SQL) do |rs|
        SELECT o.hash, o.kind, o.size, o.body, e.seq, e.child_hash,
               COALESCE((SELECT m.kind FROM main.objects m WHERE m.hash = e.child_hash),
                        (SELECT t.kind FROM theirs.objects t WHERE t.hash = e.child_hash))
          FROM theirs.objects o LEFT JOIN theirs.object_edges e ON e.parent_hash = o.hash
         WHERE NOT EXISTS (SELECT 1 FROM main.objects m WHERE m.hash = o.hash)
         ORDER BY o.hash, e.seq
        SQL
        rs.each do
          hash = Merkle.hex(rs.read(Bytes))
          kind = rs.read(String)
          size = rs.read(Int64)
          body = rs.read(String)
          seq = rs.read(Int64?)
          child = rs.read(Bytes?)
          child_kind = rs.read(String?)
          unless current.try(&.[0]) == hash
            check_adopted!(current, edges, edge_kinds) unless delta
            current = {hash, kind, size, body}
            edges = [] of String
            edge_kinds = [] of String?
            delta = false
          end
          next unless seq && child
          if seq == -1
            delta = true
            deltas << Merkle.bin(hash)
          end
          next if delta
          unless seq == edges.size
            damaged!("object #{hash}'s edges are numbered #{seq} where #{edges.size} belongs")
          end
          edges << Merkle.hex(child)
          edge_kinds << child_kind
        end
      end
      check_adopted!(current, edges, edge_kinds) unless delta
      deltas.each { |hash| check_one!(conn, hash) }
    end

    # One object the source holds and home lacks, checked as
    # `.check_new_objects!` checks each: its list resolved from the source,
    # each child's kind home's when home holds it.
    private def self.check_one!(conn : DB::Connection, hash : Bytes) : Nil
      row = conn.query_one?("SELECT kind, size, body FROM theirs.objects WHERE hash = ?", hash,
        as: {String, Int64, String})
      damaged!("its tree names #{Merkle.hex(hash)}, which neither file holds") unless row
      kind, size, body = row
      list = resolved(conn, hash, "theirs")
      kinds = list.map do |child|
        conn.query_one?("SELECT kind FROM main.objects WHERE hash = ?", child, as: String) ||
          conn.query_one?("SELECT kind FROM theirs.objects WHERE hash = ?", child, as: String)
      end
      check_adopted!({Merkle.hex(hash), kind, size, body}, list.map { |b| Merkle.hex(b) }, kinds)
    end

    private def self.check_adopted!(object : {String, String, Int64, String}?,
                                    edges : Array(String), edge_kinds : Array(String?)) : Nil
      return unless object
      hash, kind, size, body = object
      Merkle.check_object!(hash, kind, size, body, edges, edge_kinds)
    rescue ex : Merkle::FromTheFuture
      newer!
    rescue ex : Merkle::Error
      damaged!(ex.message.to_s)
    end

    # A source holding an object in a tag newer than this build knows is
    # not damaged: it was written by a newer burl, and this one is old
    # (`Merkle::FromTheFuture`'s own header says so). Before this it was
    # rescued as `Merkle::Error` above and refused as "the source's object
    # store is damaged", which put the wrong word first on every drain path
    # (measured for ADR-0056, 2026-11-18: report, apply and serve's
    # /receive alike).
    private def self.newer! : NoReturn
      raise Refused.new("the source was written by a NEWER burl than this one, so nothing was drained. " \
                        "Your notes and the source are fine; this build is old. Upgrade burl, or restart " \
                        "a long-running burl-mcp so it picks up the current build, then drain again")
    end

    private def self.damaged!(detail : String) : NoReturn
      raise Refused.new("the source's object store is damaged, so nothing was drained -- #{detail}")
    end

    # Home's own record of where a lineage stands: the state the last
    # drain consumed, or the fork point if there has not been one.
    #
    # `AND is_copy = 0` is #219's scope — home's row for a lineage can be
    # its own `is_copy = 1` row, whose `fork_root`/`consumed_root`
    # describe the *other* side. `.stamped_base` computes the identical
    # `consumed_root || fork_root` from the same row and deliberately
    # reads the two columns apart, because it needs to know *which* of
    # them answered: the first drain's verbatim pin gate applies only
    # when `consumed_root` is still null. The two must agree, and the
    # `COALESCE` here is written to be read next to that one.
    private def self.recorded_base(conn : DB::Connection, copy_id : String) : String?
      Merkle.hex?(conn.query_one?(<<-SQL, copy_id, as: Bytes?))
        SELECT COALESCE(consumed_root, fork_root) FROM main.published_copies
        WHERE copy_id = :copy_id AND is_copy = 0
        SQL
    end

    # Does the attached source claim to *be* the copy in a lineage this
    # database holds no row for at all? (#224, gate one.)
    #
    # Only a copy-out mints a `published_copies` row, and
    # `Database.mark_as_copy` flips exactly the newly-minted id to
    # `is_copy = 1` inside the bytes it just wrote. So an `is_copy = 1`
    # row for an id home has never seen was minted by a copy-out that
    # happened somewhere downstream of home — the file in front of us is
    # a descendant of the copy home published, not that copy.
    #
    # `NOT EXISTS` over *all* of home's rows rather than the `is_copy = 0`
    # ones: a copy inherits its source's whole table, so the real copy of
    # a home that is itself somebody else's copy carries home's own
    # `is_copy = 1` rows and would trip a narrower test.
    #
    # True is proof; false is not. `cp` mints nothing and leaves nothing
    # to find, which is why this is one of two gates and not the fix.
    private def self.descendant_of_copy?(conn : DB::Connection) : Bool
      !conn.query_one?(<<-SQL, as: Int64).nil?
        SELECT 1 FROM theirs.published_copies t
        WHERE t.is_copy = 1
          AND NOT EXISTS (
            SELECT 1 FROM main.published_copies h WHERE h.copy_id = t.copy_id)
        LIMIT 1
        SQL
    end

    # Does the attached source **name** this tree? (#224, gate two — and
    # `.discover_base`'s whole test, narrowed to one candidate.) Named
    # rather than held in `objects`, for the reason measured under
    # `.discover_base`.
    private def self.names_root?(conn : DB::Connection, hash : String) : Bool
      !conn.query_one?(
        "SELECT 1 FROM theirs.merkle_roots WHERE hash = :hash LIMIT 1",
        Merkle.bin(hash), as: Int64).nil?
    end

    # The base for a source burl never stamped: the newest tree this
    # database and `theirs.` **both name** (#195).
    #
    # ## Why a shared name and not a shared object
    #
    # `objects` is content-addressed and never forgets: every `touch!`
    # on the way to a save stores the intermediate root it computed, so
    # a store holds a root object for every state it passed *through*,
    # not just the states it stood at. Measured on a four-note fixture —
    # seed Alpha, Beta, Parent, Child; `cp`; delete Child on the copy —
    # the copy's new live root was already in home's `objects`, because
    # deleting Child lands on exactly the tree home held after creating
    # Parent and before creating Child. Had presence-in-`objects` been
    # the test, that drain would have picked the copy's own live root as
    # the base, concluded `nothing_to_do`, and silently dropped the
    # delete.
    #
    # A row in `merkle_roots` is a different claim: a tree a side
    # deliberately *named* — its live root, a fork pin, a retention
    # snapshot. Both sides naming the same non-trivial tree is shared
    # history, because a note's hash covers its stable id and those are
    # UUIDs; two databases do not arrive at one by coincidence.
    #
    # ## The one tree they can share by coincidence
    #
    # The empty forest. Every `.burl` passes through it, its hash is the
    # same in every file that ever existed, and a copy-out *pins* it —
    # so two unrelated databases that were each copied while empty both
    # name it for good (measured: `eaf2756442d3e863…` in both). Taking
    # it as a base would union two strangers' files without a word, so
    # it is skipped, and if it was the only thing shared the refusal
    # says so in those terms rather than claiming no root was found.
    #
    # ## Ordering
    #
    # Newest first by *home's* clock, which is `Merkle#named_trees`'
    # order. Home's, not theirs': the two files agree on `created_at`
    # only for rows that existed when the bytes were copied — a
    # retention snapshot each side takes of the same tree afterwards is
    # a different row with a different random name and its own clock —
    # so there is no shared timestamp to appeal to, and home's own
    # record of when it came to hold a tree is the half this database
    # can vouch for.
    #
    # **`named_trees` and not `roots`, and that is a correctness fix,
    # not a tidying (#430).** This paragraph used to say the choice was
    # a quality one — every candidate is a tree both files genuinely
    # held, so an older base costs a bigger diff and more conflicts,
    # "never a wrong merge" — and named the conflicted import's
    # `import:<id>:base` pin as the way to pick badly, since `#pin!`
    # restamps `created_at` and that pin carries the *import's* clock
    # over an *older* tree. The sentence was false and the pin was the
    # counterexample to it. Deletion-loses-to-edit is decided against
    # the base at both tiers (`Plan#plan`'s `.removed?` branch, and
    # `#merge_blocks`' last `else`), so an older base makes every note
    # home touched in between read as "mine changed since base", and a
    # deletion the other side made of one of them is discarded — no
    # conflict queued, nothing said. `import_spec.cr`'s "430:" example
    # builds that sequence and is what stops it coming back.
    #
    # `named_trees` ranks a tree by the newest row naming it with that
    # one pin not voting; its own comment carries why the two
    # alternatives are worse -- ranking a hash by its *earliest* row
    # breaks on trees that recur, and ranking home-authored kinds above
    # pins re-opens this through a different door -- and what the
    # same-millisecond tie does.
    #
    # ## A tree one side went back to is not a base (BUG BASEREVERT)
    #
    # Ranking by home's newest row has one more way to pick badly. A side
    # that reverts after the copy, say home deleting the line it had just
    # added, returns to a tree the copy also names, from before the copy.
    # Home's revert writes a new row naming that old tree, so the old tree
    # ranks newest. Taken as the base, home's deletion reads as never made
    # and the copy's line comes back (measured on master 9cd0dfa7, 2026-11-20;
    # `base_revert_spec.cr`).
    #
    # The rows the copy took with it settle it. A row both files hold
    # verbatim (same name, tree and `created_at`) was in home when the
    # bytes were copied. The fork point is the newest of them, chosen by
    # `named_trees`' own rules: a merge-base pin doesn't vote (it carries a
    # drain's clock over an older tree, #430), and a same-millisecond tie
    # goes to home's newer rowid. Without those, a snapshot taken straight
    # after a drain could take the drain's pre-import `history` row as the
    # fork, and the copy's deletion of a note that drain changed would be
    # dropped (burl-support2's break pass on b8ca577f; `base_revert_spec`).
    #
    # A row only one file holds is after the fork only if it is also newer
    # than the fork: thinning prunes old checkpoints on each side alone, so
    # a pre-copy row can be missing from one file. Both kinds of row carry
    # home's clock up to the copy, so that comparison is home's clock
    # against home's. A row the copy wrote later carries its machine's
    # clock; one running behind home's by more than the time since the copy
    # loses a convergence candidate, and the drain falls back to the fork:
    # an older base, with #430's cost for notes both sides changed since
    # (burl-support2). Rare, since it needs that much clock skew.
    #
    # So a base is the fork point's tree, or a tree **both** sides named in
    # rows written after it (they converged on it). A tree only one side
    # went back to doesn't qualify. Among those that do, home's order
    # decides. When the files share a verbatim row but no tree qualifies,
    # the drain refuses rather than fall back to the rule that would pick
    # the excluded tree. With no verbatim row at all, the old rule stands.
    #
    # Refuses rather than returning nil, so the two empty answers keep
    # their own sentences: "you have no history in common" and "the only
    # thing you have in common is the tree every database starts at" are
    # different situations and want different next steps.
    #
    # `theirs_rows` is theirs' named roots as (name, hash, created_at):
    # `.theirs_named_rows` for a file, the rows sent with it for a drain
    # from objects.
    #
    # Home's pins on an upload in flight (`SyncExchange::UP_PIN_PREFIX`)
    # are left out. Each names the sender's live tree, so counted here it
    # is a tree both sides name, and the base would be theirs' own root:
    # a drain with nothing to do (sync_up_spec, the base example).
    private def self.discover_base(conn : DB::Connection, theirs_root : String,
                                   theirs_rows : Array({String, String, String})) : String
      named = theirs_rows.map(&.[1]).to_set
      store = Merkle.new(conn)
      # By hash, not by `named_trees`' name: it keeps one root per tree,
      # and a tree a real row names too stays shared.
      home_with_rowid = named_rows(conn, "main").reject { |row| row[0].starts_with?(SyncExchange::UP_PIN_PREFIX) } # rule:uppinbase
      kept = home_with_rowid.map(&.[1]).to_set
      shared = store.named_trees.map(&.hash).select { |hash| named.includes?(hash) && kept.includes?(hash) }
      home_rows = home_with_rowid.map { |(name, hash, at, _)| {name, hash, at} }
      held_at_copy = theirs_rows.to_set & home_rows.to_set
      rowid_of = home_with_rowid.to_h { |(name, _, _, rowid)| {name, rowid} }
      voters = held_at_copy.reject { |row| Merkle.merge_base_pin?(row[0]) }
      # As `named_trees` does: a tree whose only shared rows are base pins
      # still counts, so pins stand in when nothing else is shared verbatim
      # (pins outlive checkpoint thinning), rather than the old rule.
      voters = held_at_copy if voters.empty?
      if fork = voters.max_by? { |row| {row[2], rowid_of[row[0]]? || 0_i64} }                                  # rule:forkorder
        home_after = (home_rows.to_set - held_at_copy).select { |row| row[2] > fork[2] }.map(&.[1]).to_set     # rule:aftertime
        theirs_after = (theirs_rows.to_set - held_at_copy).select { |row| row[2] > fork[2] }.map(&.[1]).to_set # rule:aftertheirs
        since_fork = shared.select do |hash|
          hash == fork[1] || (home_after.includes?(hash) && theirs_after.includes?(hash)) # rule:baserevert
        end
        if base = since_fork.find { |hash| !store.root_children(hash).empty? }
          return base
        end
        # The fork's tree is the empty forest and nothing since converged:
        # the old rule would only find a tree from before the copy.
        raise NoCommonRoot.new(
          "no common root: the only tree in common since the copy is the empty one, " \
          "which every database passes through")
      end
      if base = shared.find { |hash| !store.root_children(hash).empty? }
        return base
      end
      # **Both of these are written to a length budget**, which is not
      # fussiness. They are drawn in the file browser's hint line; that
      # line wraps to `HINT_MAX_LINES` and then truncates; and a refusal
      # cut mid-sentence loses exactly the half that says what to do
      # instead, which is the bug #197 exists for. The frame
      # `import-refusal-wrapped` caught the first drafts of these doing
      # it again -- ending "agreed on t..".
      #
      # Two lines hold about 140 characters at the panel's inner width,
      # and `.apply!` prefixes "could not use <basename>: " before
      # anyone reads it. So keep these near 100 and let a long filename
      # spend the rest.
      #
      # This budget is no longer only a comment: since #200 the render
      # harness compares the hint's *drawn* lines against the whole
      # string on every frame that opens the browser, so a refusal
      # rewritten past it fails `nix flake check` and names itself. The
      # budget is still the thing to respect -- the rule tells you the
      # message no longer fits, not what it should have said.
      unless shared.empty?
        raise NoCommonRoot.new(
          "no common root: the only tree in common is the empty one, " \
          "which every database passes through")
      end
      raise NoCommonRoot.new(
        "no common root: this database names no tree that file also " \
        "names, so there is nothing to merge from")
    end

    # Theirs' named roots, from the attached file, as `.discover_base`
    # takes them.
    private def self.theirs_named_rows(conn : DB::Connection) : Array({String, String, String})
      named_rows(conn, "theirs").map { |(name, hash, at, _)| {name, hash, at} }
    end

    # Every `merkle_roots` row of `schema` ("main" or "theirs") as
    # {name, tree, created_at, rowid}.
    private def self.named_rows(conn : DB::Connection, schema : String) : Array({String, String, String, Int64})
      rows = [] of {String, String, String, Int64}
      conn.query("SELECT name, hash, created_at, rowid FROM #{schema}.merkle_roots") do |rs|
        rs.each { rows << {rs.read(String), Merkle.hex(rs.read(Bytes)), rs.read(String), rs.read(Int64)} }
      end
      rows
    end

    # The copy-side consumed record, strictly best-effort and strictly
    # after the home side committed: the home record is authoritative
    # (ADR-0026), and a source on read-only media simply keeps its old
    # stamp. On success the copy's own fork pin advances too — so a copy
    # that keeps living re-passes the pin gate on its next drain — and
    # `save` restores the polyglot tail these writes invalidated.
    #
    # The row and the pin are one `WriteTransaction` window (#341,
    # following #347's `stamp_fork!`/`forget_copy!` pattern), not two
    # separately autocommitted writes. Before this they were: a refusal
    # on the pin left `consumed_at` advanced with no pin behind it —
    # exactly the fork-row-with-no-root hole #347 closed one method
    # over, just on the copy's own file instead of home's. `copy` is a
    # `.burl` a person can have open in `burl-ui`/`burl-mcp` at the same
    # time this runs (ADR-0015), so the contention this guards against
    # is real, not hypothetical the way it is for `.apply_schema_to` or
    # `.report_on`.
    private def self.record_consumption_on_copy(source_path : String,
                                                copy_id : String,
                                                consumed_root : String) : Nil
      # Asked before opening, not discovered by failing: SQLite gives a
      # WAL database it cannot write `-shm`/`-wal` sidecars that inherit
      # the file's read-only permissions and outlive the attempt — left
      # beside the copy, they wedge the next *writable* open. Skipping
      # is the documented behaviour anyway.
      return unless File::Info.writable?(source_path)
      copy = Database.open(source_path)
      begin
        WriteTransaction.open(copy.db) do |conn|
          # `AND is_copy = 1` — the mirror of the home-side scope in
          # `.apply!` (#219). This writes into somebody else's file, so
          # the statement says which side of the lineage it means rather
          # than trusting that `.read_source` picked a row that is the
          # copy's own; the row it means is the one that made this file a
          # copy in the first place.
          conn.exec(<<-SQL, Merkle.bin(consumed_root), copy_id)
            UPDATE published_copies
            SET consumed_at = #{NOW_SQL}, consumed_root = :consumed_root
            WHERE copy_id = :copy_id AND is_copy = 1
            SQL
          # `#347`'s `on_connection`: puts the pin inside this same
          # window rather than letting `Merkle#pin!` check out a second
          # connection and ask it for the write lock this one already
          # holds.
          copy.merkle.on_connection(conn) { copy.merkle.pin!("fork:#{copy_id}", consumed_root) }
        end
        copy.save
      ensure
        copy.close
      end
    rescue
      # Read-only, locked, or gone between the drain and here: all
      # fine — the home-side record above is the authoritative one. This
      # also catches `WriteRefused` (the window found the file locked by
      # the copy's other writer) exactly the way it already caught a bare
      # `SQLite3::Exception` -- `WriteRefused` subclasses it.
    end

    # One drain's working state: the classification of every theirs-side
    # change, then its application in `checkout.cr`'s proven order —
    # creates parents-first, scalar updates, survivor re-parenting,
    # deletes, then blocks in a file-wide two-phase, then the queue.
    private class Pass
      getter conflicts = [] of Conflict

      # Notes whose theirs-side reordering this drain declined, because
      # mine had reordered the same note too (#357). Not conflicts —
      # nothing queues and nothing needs resolving — but not nothing
      # either: theirs' ordering is being dropped, and the whole of #357
      # is that a drop nobody is told about is worse than a question.
      # `#adopt_theirs_order?` argues why this is a rule rather than a
      # row in `merge_conflicts`.
      getter declined_reorders = [] of String
      # Linked notes theirs deleted that stay at home, because home has
      # notes under them the fork never carried (`#uncarried_children?`).
      getter kept_linked = [] of String
      # ADR-0040 §6: the base root's pinned pairs, set by `.plan`, and the
      # keys `#merge_settings` changed at home with their new values (nil
      # for an unpin).
      property settings_base = {} of String => String
      getter settings_changes = [] of {String, String?}
      # Plan 1857 FORKDECOR: the decoration plan `#apply!` applied.
      getter decoration = DecorDrain::Plan.new([] of DecorDrain::Write, [] of String)
      # The link halves `#apply!` unioned in (plan 412 F4a).
      getter identity_links = [] of IdentityLink
      # The `recipe_runs` rows it unioned in (plan 430 slice 6).
      getter runs_carried : Int32 = 0
      # The key revocations it unioned that would end a key, how many
      # arrived in all, and the halves it set aside because their key is
      # ended (plan 411 F4b).
      getter identity_revocations = [] of IdentityRevocation
      getter revocations_arrived = 0
      getter identity_kept = [] of IdentityKept

      def settings_carried : Int32
        settings_changes.size
      end

      # Notes theirs deleted that stay, with everything under them, because
      # home changed something there (`#keep_folders_home_edited`), each
      # with the reason the preview gives.
      getter kept_whole = {} of String => String

      # stable id -> rowid for every home note, kept current as creates
      # mint rows.
      @ids = {} of String => Int64
      # notes to insert wholesale from theirs: theirs-added, plus
      # mine-deleted-but-theirs-edited resurrections.
      @creates = [] of String
      @created = Set(String).new
      # sid -> field -> the theirs-side value to write.
      @updates = {} of String => Hash(String, String?)
      # sids whose home row is to be deleted.
      @delete_set = Set(String).new
      # Every note theirs deleted, whatever mine did to it, so
      # `#keep_subtrees_whole!` can find the folder a home edit sits in.
      @theirs_removed = Set(String).new
      # sid -> the full block row set the note ends up with.
      @rewrites = {} of String => Array(BlockRow)
      # #525: the same, for the note's guidance. A separate map
      # rather than a discriminated one because the two are written to
      # different tables and a note can have one rewritten without the
      # other -- a guidance edit alone leaves `@rewrites` untouched, and
      # that is the case this exists to carry.
      @guidance_rewrites = {} of String => Array(BlockRow)
      # ADR-0052: notes whose remarks theirs moved, with base's anchors
      # (remark id -> line id) for the three-way anchor merge. Resolved
      # in `#write_annotations`, after the blocks, because "the line
      # exists in the merged body" is only answerable then.
      @annotation_notes = {} of String => Hash(String, String)
      # sid -> the two note objects a scalar plan was computed from:
      # base's (nil only when both sides created the same id, which has
      # no common ancestor) and theirs'.
      #
      # Recorded by the two planners that write `@updates`, and read by
      # exactly one caller: `#update`'s cycle branch (#358). That branch
      # queues a row from inside the *apply*, where the
      # `Merkle::Diff::Change` the plan came from is long out of scope --
      # and a queued row's hashes have to be note objects, because
      # `Conflicts` reads a row whose two stable ids are equal by handing
      # all three to `Merkle#note_object`.
      @scalar_sides = {} of String => Tuple(String?, String)
      # Lines `TableRemap` put into a moved table's column order before
      # merging, whose three sides are therefore not in the store yet:
      # `#queue_block` writes them before it queues one.
      @remapped = Set(String).new
      # Body lines this drain built from both sides' edits, which neither
      # side wrote: `#write_blocks` gives each one `client = 'import'` row
      # (plan 411, ID1-NAMES). A line taken whole keeps its side's rows.
      @merged_lines = Set(String).new

      def initialize(@conn : DB::Connection, @store : Merkle, @source : Source,
                     @device : String, @import_id : String,
                     @mine_by_sid : Hash(String, Merkle::Diff::Change),
                     @theirs_from_home : String? = nil, @shape : ForkShape = ForkShape.none)
        @conn.query("SELECT stable_id, id FROM notes") do |rs|
          rs.each { @ids[rs.read(String)] = rs.read(Int64) }
        end
      end

      # The fork this plan identified, for the apply's `fork-written:` pin.
      def shape : ForkShape
        @shape
      end

      # The notes whose block rows this plan would rewrite. Asked by
      # `.report_on` between planning and applying, which is the only
      # window in which the answer is "the notes whose bodies change"
      # rather than "those, plus every note arriving whole".
      def rewritten_notes : Array(String)
        @rewrites.keys
      end

      # The notes this plan writes theirs' title onto, asked by
      # `Import.rename_before` before the apply, while home's titles are
      # still the ones its links were written against (BUG
      # DRAINRENAMELINKS).
      def retitled : Array(String)
        @updates.select { |_, fields| fields.has_key?("title") }.keys
      end

      # Classify one theirs-side change against what mine did to the
      # same note. Every branch here is one line of the tier table in
      # the module comment.
      def plan(change : Merkle::Diff::Change) : Nil
        sid = change.stable_id
        mine = @mine_by_sid[sid]?
        case change.kind
        in .added?
          if mine.nil?
            @creates << sid
            @created << sid
          else
            # Both sides created one stable id — only reachable through
            # something re-planting ids, but the generic per-field merge
            # with an empty base answers it without a special case.
            plan_both_modified(sid, nil, mine.other.not_nil!, change.other.not_nil!)
          end
        in .removed?
          @theirs_removed << sid
          # Mine only moved or reordered it: not an edit, so theirs'
          # deletion wins (Paul, 2026-10-31: "Deletion wins").
          untouched = mine.nil? || (mine.placement_only? && !phantom_placement?(mine))
          if untouched && uncarried_children?(sid)
            @kept_linked << sid
          elsif untouched
            @delete_set << sid
          end
          # mine removed it too: already gone. mine edited it:
          # deletion loses to edit, theirs' delete drops on the floor.
        in .modified?
          if mine.nil?
            take_theirs(sid, change)
          elsif mine.kind.removed?
            # Deletion loses to edit in the other direction: theirs
            # edited what mine deleted, so theirs' version comes back
            # whole. Theirs only moving or reordering it is not an edit,
            # and mine's deletion stands.
            unless change.placement_only?
              @creates << sid
              @created << sid
            end
          else
            plan_both_modified(sid, change.base, mine.other.not_nil!, change.other.not_nil!)
          end
        end
      end

      # A folder deleted on one side and edited on the other comes back
      # whole: every note under it, where it was (Paul, 2026-10-31, on
      # REVIEW 1024 item 2: "Whole folder comes back"). `#plan` decides
      # note by note, and an edit there saves only the edited note, so the
      # notes beside it were lost with nothing said. Asked once, after
      # every change is planned, because the folder is found by walking
      # up from the edit. A note the editing side deleted itself stays
      # deleted, and a folder nobody edited under is deleted as before.
      def keep_subtrees_whole! : Nil
        bring_back_deleted_folders
        keep_folders_home_edited
      end

      # Home deleted the folder; theirs edited or added something in it
      # (a move or reorder alone is not an edit: `#plan` brings nothing
      # back for one). Each note `#plan` brings back, and each note
      # theirs added, finds the highest note above it, along theirs'
      # tree, that home deleted. Everything under that note in theirs' tree comes back
      # with it; `#create` leaves a note home still holds where home has it.
      private def bring_back_deleted_folders : Nil
        deleted_here = @mine_by_sid.select { |_, change| change.kind.removed? }.keys.to_set
        # A fork's *Linked from home* folder is in the fork's base and never
        # at home, so it reads as a note home deleted. It never comes home
        # (Paul, plan 412 item 1); a note made in it lands under the
        # forked note instead (`#resolve_parent`).
        @shape.folder.try { |folder| deleted_here.delete(folder) }
        return if deleted_here.empty?
        children = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
        @source.notes.each_value { |note| note.parent_stable_id.try { |p| children[p] << note.stable_id } }
        @creates.dup.each do |sid|
          top = highest_in(deleted_here, sid) { |at| @source.notes[at]?.try(&.parent_stable_id) }
          each_below(top, children) { |below| @creates << below if @created.add?(below) }
        end
      end

      # Theirs deleted the folder; home edited or added something in it.
      # Each note home changed finds the highest note above it, in home's
      # tree, that theirs deleted, and nothing under that note is
      # deleted.
      private def keep_folders_home_edited : Nil
        return if @theirs_removed.empty?
        parents = {} of String => String?
        children = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
        @conn.query("SELECT n.stable_id, p.stable_id FROM notes n LEFT JOIN notes p ON p.id = n.parent_id") do |rs|
          rs.each do
            sid, parent = rs.read(String), rs.read(String?)
            parents[sid] = parent
            parent.try { |p| children[p] << sid }
          end
        end
        saved = Set(String).new
        reasons = {} of String => String
        @mine_by_sid.each do |sid, change|
          # A move or reorder under the folder is not a change to it.
          next if change.placement_only?
          top = highest_in(@theirs_removed, sid) { |at| parents[at]? } || next
          each_below(top, children) { |below| saved << top if @delete_set.delete(below) }
          # A real change under the folder outranks a note the fork never
          # carried, whichever the diff happens to list first.
          reasons[top] = kept_reason(change) if reasons[top]?.in?(nil, NEVER_SAW)
        end
        saved.each { |top| @kept_whole[top] = reasons[top] }
      end

      NEVER_SAW = "has notes under it the fork never saw"

      # Why the preview says a note theirs deleted was kept. A fork's base
      # holds only what the fork carried, so a home note it did not carry
      # reads as added at home even when nobody touched it; that keep is
      # worded as F2b words it for a linked note (`#uncarried_children?`).
      private def kept_reason(change : Merkle::Diff::Change) : String
        if @shape.forked && change.kind.added? && !@shape.carried.includes?(change.stable_id)
          NEVER_SAW
        else
          "#{@shape.forked ? "the fork" : "the copy"} deleted it; something under it changed here"
        end
      end

      # The highest note in `set` on the way up from `sid`, itself
      # included, going up by the block; nil when none is.
      private def highest_in(set : Set(String), sid : String, & : String -> String?) : String?
        top = nil.as(String?)
        at = sid.as(String?)
        while at
          top = at if set.includes?(at)
          at = yield at
        end
        top
      end

      # `top` and every note under it, by `children`. Nothing for nil.
      private def each_below(top : String?, children : Hash(String, Array(String)), & : String ->) : Nil
        queue = top ? [top] : [] of String
        while sid = queue.pop?
          yield sid
          queue.concat(children[sid]? || [] of String)
        end
      end

      # ----------------------------------------------------------------
      # Planning
      # ----------------------------------------------------------------

      # Theirs changed it, mine did not: theirs' changed fields apply
      # as-is, and a changed body is theirs' block rows wholesale.
      private def take_theirs(sid : String, change : Merkle::Diff::Change) : Nil
        fields = @updates[sid] ||= {} of String => String?
        theirs_obj = change.other.not_nil!
        @scalar_sides[sid] = {change.base.try(&.hash), theirs_obj.hash}
        change.fields.each do |field|
          next if field == "body"
          # #525, and `body`'s treatment one line up rather than a
          # new idea: a block-structured field has no scalar to write
          # into `notes`, and `#field_of` raises on anything outside
          # `SCALAR_FIELDS` -- which is the backstop that would have
          # caught this being forgotten.
          next if field == "guidance"
          next if field == "annotations"
          next if field == "attachments"
          fields[field] = field_of(theirs_obj, field)
        end
        @rewrites[sid] = theirs_rows(sid) if change.fields.includes?("body")
        # Theirs changed guidance and mine did not, so theirs' rows land
        # wholesale -- the body's `#theirs_rows` case for its reason.
        @guidance_rewrites[sid] = theirs_guidance_rows(sid) if change.fields.includes?("guidance") && guidance_writable?(sid)
        plan_annotations(sid, change.base) if change.fields.includes?("annotations")
        plan_attachments(sid, change.base, theirs_obj) if change.fields.includes?("attachments")
      end

      # A placement home never made: a fork whose *Linked from home*
      # folder could not be identified (`ForkShape#unidentified`) has its
      # linked notes in a folder home does not hold, so each reads as a
      # note home moved out of it. Their placement stays an edit, and a
      # fork's deletion of one stays out, as before F2b. It also catches a
      # carried note home moved out of a folder and then deleted that
      # folder: its base parent is gone from home too, so that move still
      # beats the fork's deletion. Rare, and keeping is the safe side.
      private def phantom_placement?(mine : Merkle::Diff::Change) : Bool
        return false unless @shape.unidentified
        parent = mine.base.try(&.parent_stable_id) || return false
        !@ids.has_key?(parent)
      end

      # A linked note that has a note under it at home the fork never
      # carried: the fork deleted something it held only in part, so the
      # deletion stays out and the report says so (`#kept_linked`). A fork
      # carries a linked note without its children (`Fork.write!`), so
      # deleting it would otherwise delete it at home and lift those
      # children to its parent. Paul ruled it on plan 412's item-3
      # follow-up, 2026-10-31: "Keep it at home".
      private def uncarried_children?(sid : String) : Bool
        return false unless @shape.linked.includes?(sid)
        id = @ids[sid]? || return false
        uncarried = false
        @conn.query("SELECT stable_id FROM notes WHERE parent_id = :id", id) do |rs|
          rs.each do
            child = rs.read(String)
            uncarried ||= !@shape.carried.includes?(child)
          end
        end
        uncarried
      end

      # Both sides changed the note: merge field by field, then the body
      # block by block. Scalars that collide keep mine and queue the
      # note itself under its own stable id.
      # Whose placement a fork's note keeps when both sides changed it:
      # `Import.unplace`'s rule, for the arm that merges from the objects.
      # Mine's for the forked note, and for a linked note the fork left in
      # its folder; theirs' for a linked note the fork moved out of it.
      # Nil for every other note. Without it a home edit plus a fork move
      # of the forked note queued a "parent" row whose only right answer
      # was home's (burl-support, F2a re-read).
      private def fork_placement(sid : String, base_obj : Merkle::NoteObject?,
                                 theirs_obj : Merkle::NoteObject) : Side?
        base_obj || return nil
        if sid == @shape.forked
          base_obj.parent_stable_id.nil? ? Side::Mine : nil
        elsif @shape.linked.includes?(sid) && base_obj.parent_stable_id == @shape.folder
          theirs_obj.parent_stable_id == @shape.folder ? Side::Mine : Side::Theirs
        end
      end

      enum Side
        Mine
        Theirs
      end

      private def plan_both_modified(sid : String, base_obj : Merkle::NoteObject?,
                                     mine_obj : Merkle::NoteObject,
                                     theirs_obj : Merkle::NoteObject) : Nil
        fields = @updates[sid] ||= {} of String => String?
        @scalar_sides[sid] = {base_obj.try(&.hash), theirs_obj.hash}
        colliding = [] of String
        placement = fork_placement(sid, base_obj, theirs_obj)
        SCALAR_FIELDS.each do |field|
          mine_v = field_of(mine_obj, field)
          theirs_v = field_of(theirs_obj, field)
          if placement && FORK_PLACEMENT.includes?(field)
            fields[field] = theirs_v if placement.theirs? && mine_v != theirs_v
            next
          end
          next if mine_v == theirs_v
          base_v = base_obj.try { |b| field_of(b, field) }
          if base_obj && base_v == mine_v
            fields[field] = theirs_v
          elsif base_obj && base_v == theirs_v
            # mine's edit stands, theirs never moved this field
          else
            colliding << field
          end
        end
        unless colliding.empty?
          # The preview names the fields rather than quoting a value: a
          # note object is not one string, which is the same reason
          # `Conflicts` *renders* a scalar row instead of storing text.
          queue(sid, sid, base_obj.try(&.hash), mine_obj.hash, theirs_obj.hash,
            colliding.join(", "))
        end

        # #525, and **above the early `return` that follows**,
        # which is the whole of why it is here rather than appended.
        # That `return` fires when theirs' *body* did not move, and
        # guidance is a separate field on the same note: a drain
        # carrying a guidance edit and no body edit would otherwise be
        # planned as nothing at all -- precisely the case a guidance drain
        # has to handle.
        theirs_guidance = base_obj.nil? || base_obj.guidance != theirs_obj.guidance
        if theirs_guidance
          mine_guidance = base_obj.nil? || base_obj.guidance != mine_obj.guidance
          if mine_guidance
            merge_guidance(sid, base_obj)
          else
            @guidance_rewrites[sid] = theirs_guidance_rows(sid) if guidance_writable?(sid)
          end
        end

        # ADR-0052, above the early `return` for guidance's reason.
        if base_obj.nil? || base_obj.annotations != theirs_obj.annotations
          plan_annotations(sid, base_obj)
        end

        if base_obj.nil? || base_obj.attached != theirs_obj.attached
          plan_attachments(sid, base_obj, theirs_obj)
        end

        theirs_body = base_obj.nil? || base_obj.blocks != theirs_obj.blocks
        return unless theirs_body
        mine_body = base_obj.nil? || base_obj.blocks != mine_obj.blocks
        if mine_body
          merge_blocks(sid, base_obj)
        else
          @rewrites[sid] = theirs_rows(sid)
        end
      end

      # The block tiers, over one note both sides edited. Theirs-new
      # blocks arrive with theirs' ordinals — device-suffixed fractional
      # keys interleave deterministically, and the one same-device
      # collision that can still happen is re-keyed below rather than
      # left to the UNIQUE constraint to veto.
      #
      # A block **both sides still hold** keeps the ordinal
      # `#adopt_theirs_order?` picks. That used to be mine's,
      # unconditionally, and #357 is what that cost: a reorder on theirs
      # racing a text edit at home reported `conflicts=0` and was thrown
      # away. Text and order are now decided separately here, because
      # they are separate changes — the branches below are the text, the
      # `here` they all write is the order.
      private def merge_blocks(sid : String, base_obj : Merkle::NoteObject?) : Nil
        base_by = {} of String => Merkle::BlockObject
        base_order = [] of String
        base_obj.try &.blocks.each do |hash|
          block = @store.block_object(hash)
          base_by[block.stable_id] = block
          base_order << block.stable_id
        end
        mine_rows = [] of BlockRow
        # A smart view's blocks are clauses, and a clause changed on both
        # sides queues, full stop (Paul, 2026-09-10; `Burl::SmartView`'s
        # header): the second tier below composes disjoint character edits
        # on one line, which for a structured value gives a filter nobody
        # authored -- `find:burl` against `find:burl notes` parses and is
        # still a query nobody typed. So the tier is skipped for that
        # format, on the rich-spans carve-out's reasoning: no text merge
        # can produce the right clause, so it is not attempted.
        clauses = false
        if id = @ids[sid]?
          clauses = @conn.query_one?("SELECT format FROM notes WHERE id = :id", id, as: String) == Note::VIEW_FORMAT
          @conn.query(<<-SQL, id) do |rs|
            SELECT stable_id, ordinal, text, rich_spans FROM blocks
            WHERE note_id = :id ORDER BY ordinal
            SQL
            rs.each do
              mine_rows << BlockRow.new(rs.read(String), rs.read(String),
                rs.read(String), rs.read(String?))
            end
          end
        end
        @rewrites[sid] = merge_rows(sid, base_by, base_order, mine_rows,
          @source.blocks[sid]? || [] of TheirBlock, clauses, GUIDANCE_SET_BODY)
      end

      # Which block set a merge is running over (#525). The two
      # differ in **where the rows live and what a conflict means**, and
      # in nothing else, which is the finding that let one merge serve
      # both.
      GUIDANCE_SET_BODY     = "body"
      GUIDANCE_SET_GUIDANCE = "guidance"

      # #525. `#merge_blocks` for the *other* set: same tiers, same
      # ordering question, same `Diff3`, different rows in and different
      # rows out.
      #
      # `clauses` is false unconditionally and that is a statement rather
      # than a stub: the smart-view carve-out exists because a *clause*
      # is a structured value no text merge can compose, and guidance is
      # prose for a model. It is the case the carve-out was written to
      # exclude.
      # A fork's guidance from home is read-only (plan 412; Paul, F1 review
      # item 1), so a drain INTO the fork keeps it as it is, plans no
      # rewrite of it and queues nothing about it: a queued row would be a
      # way to edit it through the resolver. Asked at every arm that plans
      # a guidance rewrite.
      #
      # The other direction, a fork draining home: the note theirs pins as
      # `guidance_from_home` carries home's cascade flattened, which never
      # drains back (Paul, 2026-10-11), even when a burl older than F1
      # let it be edited in the fork. Home's guidance there stays home's.
      private def guidance_writable?(sid : String) : Bool
        return false if sid == @theirs_from_home
        @conn.query_one?(<<-SQL, sid, as: Int64).nil?
          SELECT 1 FROM file_settings WHERE key = 'guidance_from_home' AND value = :sid
          SQL
      end

      private def merge_guidance(sid : String, base_obj : Merkle::NoteObject?) : Nil
        return unless guidance_writable?(sid)
        base_by = {} of String => Merkle::BlockObject
        base_order = [] of String
        base_obj.try &.guidance.try do |guidance_hash|
          @store.guidance_object(guidance_hash).blocks.each do |hash|
            block = @store.block_object(hash)
            base_by[block.stable_id] = block
            base_order << block.stable_id
          end
        end
        mine_rows = [] of BlockRow
        if id = @ids[sid]?
          @conn.query(<<-SQL, id) do |rs|
            SELECT stable_id, ordinal, text, rich_spans FROM guidance_blocks
            WHERE note_id = :id ORDER BY ordinal
            SQL
            rs.each do
              mine_rows << BlockRow.new(rs.read(String), rs.read(String),
                rs.read(String), rs.read(String?))
            end
          end
        end
        @guidance_rewrites[sid] = merge_rows(sid, base_by, base_order, mine_rows,
          @source.guidance[sid]? || [] of TheirBlock, false, GUIDANCE_SET_GUIDANCE)
      end

      # The three-way merge itself, over rows rather than over notes
      # (#525 extracted it; the body is unchanged).
      #
      # **What the extraction measured, and the reason one merge serves
      # both sets:** every line below is pure over `BlockRow`,
      # `TheirBlock` and `Merkle::BlockObject`. The note-specific parts
      # were all at the edges -- which table the rows come from, which
      # table they go back to, and whether the note is a smart view --
      # and they are now the callers' business. Nothing in the tiers had
      # to change to serve a second set.
      private def merge_rows(sid : String,
                             base_by : Hash(String, Merkle::BlockObject),
                             base_order : Array(String),
                             mine_rows : Array(BlockRow),
                             their_rows : Array(TheirBlock),
                             clauses : Bool,
                             set : String) : Array(BlockRow)
        if set == GUIDANCE_SET_BODY && !clauses
          base_by, mine_rows, their_rows = remap_tables(sid, base_by, base_order, mine_rows, their_rows)
          mine_rows, their_rows = merge_boards(sid, base_by, base_order, mine_rows, their_rows)
        end
        theirs_by = their_rows.index_by(&.stable_id)
        mine_by = mine_rows.index_by(&.stable_id)

        adopt = adopt_theirs_order?(sid, base_order, mine_rows, their_rows)

        table_rows = table_rows_on_every_side(set, clauses, base_by, base_order, mine_rows, their_rows)
        # Rows a removed column's text was written into skip the text merge below
        # and are asked about whole (TABLE-REMAP-REMOVED).
        removed_cells = removed_cell_rows(set, clauses, base_by, base_order, mine_rows, their_rows)

        kept = [] of BlockRow
        mine_rows.each do |mine|
          base = base_by[mine.stable_id]?
          if theirs = theirs_by[mine.stable_id]?
            # Where this row sits, decided once for the whole note and
            # applied to every text tier below. `mine.ordinal` in every
            # branch is what #357 was.
            here = adopt ? theirs.ordinal : mine.ordinal
            if mine.text == theirs.text && mine.rich_spans == theirs.rich_spans
              kept << mine.copy_with(ordinal: here)
            elsif base && base.text == mine.text && base.rich_spans == mine.rich_spans
              kept << BlockRow.new(mine.stable_id, here, theirs.text, theirs.rich_spans)
            elsif base && base.text == theirs.text && base.rich_spans == theirs.rich_spans
              kept << mine.copy_with(ordinal: here)
            elsif mine.rich_spans || theirs.rich_spans
              # The carve-out: formatting on either side skips the text
              # merge entirely — no span survives a merge it cannot see.
              # The *ordinal* is unaffected by that: a sort key is not an
              # offset into anything.
              queue_block(sid, mine.stable_id, base, mine, theirs, set)
              kept << mine.copy_with(ordinal: here)
            elsif base && (table_row = table_rows[mine.stable_id]?) &&
                  (cells = TableCells.merge(base.text, mine.text, theirs.text))
              # Each cell both copies changed is its own conflict, with
              # home's value kept until it is answered (R3a).
              kept << BlockRow.new(mine.stable_id, here, cells.text, nil)
              @merged_lines << mine.stable_id unless cells.from_theirs.empty?
              cells.conflicts.each do |cell|
                queue_block(sid, mine.stable_id, base, mine, theirs, set,
                  cell: cell, preview: TableCells.label(table_row, cell))
              end
            elsif base && !clauses && !removed_cells.includes?(mine.stable_id) && (merged = Diff3.merge(base.text, mine.text, theirs.text))
              kept << BlockRow.new(mine.stable_id, here, merged, nil)
              @merged_lines << mine.stable_id if set == GUIDANCE_SET_BODY
            else
              queue_block(sid, mine.stable_id, base, mine, theirs, set)
              kept << mine.copy_with(ordinal: here)
            end
          elsif base.nil?
            kept << mine # mine added it, theirs never saw it
          elsif mine.text == base.text && mine.rich_spans == base.rich_spans
            # theirs deleted an untouched block: the delete wins
          else
            kept << mine # deletion loses to edit
          end
        end
        their_rows.each do |theirs|
          next if mine_by.has_key?(theirs.stable_id)
          base = base_by[theirs.stable_id]?
          if base.nil? || base.text != theirs.text || base.rich_spans != theirs.rich_spans
            # theirs added it, or edited what mine deleted (edit wins).
            kept << BlockRow.new(theirs.stable_id, theirs.ordinal, theirs.text, theirs.rich_spans)
          end
        end
        rekey_collisions(kept)
      end

      # The lines that are a body row of a table on all three sides, which
      # `#merge_rows` merges cell by cell (`TableCells`), each with home's
      # reading of its row to name its cells by. Body only, for
      # `#remap_tables`' reason.
      private def table_rows_on_every_side(set : String, clauses : Bool,
                                           base_by : Hash(String, Merkle::BlockObject), base_order : Array(String),
                                           mine_rows : Array(BlockRow), their_rows : Array(TheirBlock)) : Hash(String, TableCells::Row)
        found = {} of String => TableCells::Row
        return found if set != GUIDANCE_SET_BODY || clauses
        base_rows = TableCells.rows(base_order.map { |id| {id, base_by[id].text} })
        their_table_rows = TableCells.rows(their_rows.map { |r| {r.stable_id, r.text} })
        TableCells.rows(mine_rows.map { |r| {r.stable_id, r.text} }).each do |id, row|
          found[id] = row if base_rows.has_key?(id) && their_table_rows.has_key?(id)
        end
        found
      end

      # The body rows of a table on every side that one copy removed a
      # column from while the other changed the row's cell in it
      # (`TableCells.removed_cell_written?`). Body only, as above.
      private def removed_cell_rows(set : String, clauses : Bool,
                                    base_by : Hash(String, Merkle::BlockObject), base_order : Array(String),
                                    mine_rows : Array(BlockRow), their_rows : Array(TheirBlock)) : Set(String)
        found = Set(String).new
        return found if set != GUIDANCE_SET_BODY || clauses
        base_rows = TableCells.rows(base_order.map { |id| {id, base_by[id].text} })
        their_table_rows = TableCells.rows(their_rows.map { |r| {r.stable_id, r.text} })
        theirs_by = their_rows.index_by(&.stable_id)
        mine_table_rows = TableCells.rows(mine_rows.map { |r| {r.stable_id, r.text} })
        mine_rows.each do |mine|
          id = mine.stable_id
          next unless (b = base_rows[id]?) && (m = mine_table_rows[id]?) && (t = their_table_rows[id]?)
          base = base_by[id]
          theirs = theirs_by[id]
          next if mine.rich_spans || theirs.rich_spans
          next if mine.text == theirs.text || mine.text == base.text || theirs.text == base.text
          found << id if TableCells.removed_cell_written?(base.text, mine.text, theirs.text, b.header, m.header, t.header)
        end
        found
      end

      # A table whose columns a copy moved: its lines on base and both
      # copies laid out in one column order by column identity, so the
      # tiers in `#merge_rows` merge cell with cell (plan 1009, TABLE-REMAP
      # and TABLE-REMAP-GUARD; `TableRemap` says which tables and lines).
      # Home's column order kept over the copy's is reported with the
      # declined line orders, once per note. Body only:
      # a smart view's clauses are not tables, and guidance is prose for
      # a model, merged as it was.
      private def remap_tables(sid : String, base_by : Hash(String, Merkle::BlockObject), base_order : Array(String),
                               mine_rows : Array(BlockRow), their_rows : Array(TheirBlock))
        plan = TableRemap.plan(
          base_order.map { |id| b = base_by[id]; {id, b.text, b.rich_spans} },
          mine_rows.map { |r| {r.stable_id, r.text, r.rich_spans} },
          their_rows.map { |r| {r.stable_id, r.text, r.rich_spans} })
        @declined_reorders << sid if plan.declined && !@declined_reorders.includes?(sid)
        queue_held_cells(sid, plan)
        return {base_by, mine_rows, their_rows} if plan.empty?
        @remapped.concat(plan.base.keys).concat(plan.mine.keys).concat(plan.theirs.keys)
        theirs = their_rows.reject { |r| plan.dropped.includes?(r.stable_id) }
          .map { |r| plan.theirs[r.stable_id]?.try { |t| r.copy_with(text: t) } || r }
        theirs.concat(kept_apart_rows(plan, mine_rows))
        {
          base_by.to_h { |id, b| {id, plan.base[id]?.try { |t| b.copy_with(text: t) } || b} },
          mine_rows.map { |r| plan.mine[r.stable_id]?.try { |t| r.copy_with(text: t) } || r },
          theirs,
        }
      end

      # The plain lines a table kept apart puts after home's last line of
      # it (question 1087, A), as lines the copy wrote, keyed between that
      # line and the one after it in home. The lines a first import wrote
      # are the ones home already holds on the next, so they merge as equal
      # and none is added twice; a row the copy adds since goes after the
      # last of them.
      private def kept_apart_rows(plan : TableRemap::Plan, mine_rows : Array(BlockRow)) : Array(TheirBlock)
        rows = [] of TheirBlock
        plan.kept.each do |kept|
          held = kept.held
          at = mine_rows.rindex { |r| held.includes?(r.stable_id) } || mine_rows.index! { |r| r.stable_id == kept.after }
          previous = mine_rows[at].ordinal
          following = mine_rows[at + 1]?.try(&.ordinal)
          kept.rows.each do |(line_sid, text, _)|
            previous = SortKey.key_between(previous, following, @device)
            rows << TheirBlock.new(line_sid, previous, text, nil)
            @remapped << line_sid
          end
        end
        rows
      end

      # An added row with text in a column the other copy removed went into
      # the table without it; each such cell is one cell conflict (plan 1009,
      # TABLE-REMAP-REMOVED; review 1823, N1 and N2). `TableCells::Held` says
      # how the two sides are stored.
      private def queue_held_cells(note_sid : String, plan : TableRemap::Plan) : Nil
        plan.held.each do |line_sid, held|
          laid = (held.side == :mine ? plan.mine : plan.theirs)[line_sid]
          label = BurlMd::TableSource.cell(laid, 0) || ""
          laid_hash = @store.store_block!(line_sid, laid, nil).hash
          held.cells.each do |(index, column, text)|
            text_hash = @store.store_block!(line_sid, TableCells::Held.encode(column, text), nil).hash
            mine_hash, theirs_hash = held.side == :mine ? {text_hash, laid_hash} : {laid_hash, text_hash}
            queue(note_sid, line_sid, nil, mine_hash, theirs_hash, "row #{label}: #{column}",
              GUIDANCE_SET_BODY, cell: index)
          end
        end
      end

      # A headings board both copies rearranged, merged card by card and
      # lane by lane (plan 1009, BOARD-MOVE-MERGE; `BoardMerge` says when
      # it applies). The merged order is written onto both sides as one
      # set of sort keys, so `#adopt_theirs_order?` finds the two sides
      # agreeing and neither reports nor drops a move.
      #
      # A card both copies moved to different lanes stays in home's lane
      # and is queued as a lane conflict: a row on the card's line whose
      # three objects are the card's own line, three equal hashes. A move
      # edits no text, so the line is the same on every side, and a build
      # that does not know lane rows can only write that same text back,
      # which changes nothing. `Conflicts` tells a lane row by those equal
      # hashes together with the line being a card on a board, and reads
      # the lanes from the trees when it is asked. A card whose text also
      # differs between the sides cannot be queued that way, so it keeps
      # home's lane and the note is reported as declined.
      private def merge_boards(sid : String, base_by : Hash(String, Merkle::BlockObject), base_order : Array(String),
                               mine_rows : Array(BlockRow), their_rows : Array(TheirBlock))
        plan = BoardMerge.plan(
          base_order.map { |id| {id, base_by[id].text} },
          mine_rows.map { |r| {r.stable_id, r.text} },
          their_rows.map { |r| {r.stable_id, r.text} })
        order = plan.order
        return {mine_rows, their_rows} unless order
        @declined_reorders << sid if plan.declined && !@declined_reorders.includes?(sid)
        mine_by = mine_rows.index_by(&.stable_id)
        theirs_by = their_rows.index_by(&.stable_id)
        plan.conflicts.each do |conflict|
          card = conflict.card
          base = base_by[card]?
          mine = mine_by[card]?
          theirs = theirs_by[card]?
          if base && mine && theirs && mine.text == base.text && theirs.text == base.text &&
             mine.rich_spans == base.rich_spans && theirs.rich_spans == base.rich_spans
            queue(sid, card, base.hash,
              Merkle.digest(Merkle.serialize_block(card, mine.text, mine.rich_spans)),
              Merkle.digest(Merkle.serialize_block(card, theirs.text, theirs.rich_spans)),
              theirs.text)
          elsif !@declined_reorders.includes?(sid)
            @declined_reorders << sid
          end
        end
        keys = {} of String => String
        previous = nil
        order.each { |id| keys[id] = previous = SortKey.key_between(previous, nil, @device) }
        {
          mine_rows.map { |r| r.copy_with(ordinal: keys[r.stable_id]) }.sort_by!(&.ordinal),
          their_rows.map { |r| r.copy_with(ordinal: keys[r.stable_id]) }.sort_by!(&.ordinal),
        }
      end

      # Whose ordering the blocks both sides still hold end up with —
      # the same three-way question `#plan_both_modified` asks of a
      # scalar, asked of the one structural field that was never asking
      # it (#357).
      #
      # ## The base has no ordinals, and does not need to
      #
      # A `Merkle::BlockObject` is a stable id, text and spans:
      # deliberately no sort key, so there is no `base.ordinal` to
      # compare mine's and theirs' against. What the base *does* carry is
      # the **order** — a note object's block hash list is a sequence,
      # which is exactly why a pure reorder changes the note's hash at
      # all and how this drain came to be running. A sequence is enough,
      # because the question is not "what key did this block have" but
      # "did this side move anything".
      #
      # Restricted to the ids all three sides still hold. A block one
      # side added or deleted moves every id after it in that side's
      # sequence without anybody having reordered anything, and comparing
      # the unrestricted sequences would read every insertion as a
      # reorder.
      #
      # ## The four answers
      #
      # - **theirs' order matches base** — theirs did not reorder, so
      #   there is nothing to adopt and mine's keys stand. Every drain
      #   that predates #357 lands here, which is why this fix moves no
      #   existing behaviour.
      # - **theirs moved, mine did not** — theirs' ordinals, whole. The
      #   ticket's case, and safe to take wholesale: mine never touched
      #   the order, so mine's key for a block theirs did *not* move is
      #   the base key, which is the key theirs has too.
      # - **both moved, to the same order** — mine's keys stand and
      #   nothing is declined, because nothing is lost: the two sides
      #   agree about the sequence and only the fractional values differ.
      #   Reporting this one would be crying wolf, which costs the report
      #   the thing it is for.
      # - **both moved, differently** — mine's order stands, and `sid`
      #   goes on `#declined_reorders` so the drain can say what it
      #   declined.
      #
      # ## Why the last one is a rule and not a queued row
      #
      # It would have to be a lie. A `merge_conflicts` row's three sides
      # are *objects*: a block object carries text and spans and no key,
      # so a row queued for an ordinal-only divergence resolves to the
      # same string on both sides and would show a person two identical
      # paragraphs to choose between. Nor could either answer act:
      # `Conflicts.resolve!`'s `Theirs` branch writes text through
      # `Blocks#set_text` and never an ordinal, so resolving it either
      # way would change nothing. The honest options were a deterministic
      # rule or a new conflict shape carried through the table, the
      # resolver, the MCP surface and ADR-0027's pane — and that is a
      # ticket, not a line in this method.
      #
      # So: mine's order stands, which is what every other collision in
      # this engine does (colliding scalars keep mine, an unmergeable
      # block keeps mine), and the drain **reports** it rather than
      # dropping it silently — `Result#reorders_declined` and a
      # `"declined"` row in the dry run. #357's bar is that a change is
      # applied or flagged, never quietly discarded, and a rule nobody is
      # told about would fail it just as the old behaviour did.
      #
      # ## Why the note and not the block
      #
      # An ordering is a statement about a sequence, not about a row.
      # Deciding per block would mean naming which blocks "moved", and
      # nothing distinguishes moving one line up from moving every other
      # line down — any per-block answer is an LCS heuristic that can
      # interleave two orderings into a third neither side wrote. The
      # note-wide test asks the one question with a definite answer.
      #
      # `Import.reordered` does run exactly such a heuristic, and the
      # difference is the point: it *describes* a move that has already
      # happened, for somebody reading a preview, where a wrong guess
      # costs a confusing line. Choosing one would cost somebody's text.
      private def adopt_theirs_order?(sid : String, base_order : Array(String),
                                      mine_rows : Array(BlockRow),
                                      their_rows : Array(TheirBlock)) : Bool
        return false if base_order.empty?
        shared = base_order.to_set & mine_rows.map(&.stable_id).to_set &
                 their_rows.map(&.stable_id).to_set
        return false if shared.size < 2 # nothing two rows can disagree about

        base_seq = base_order.select { |id| shared.includes?(id) }
        theirs_seq = their_rows.map(&.stable_id).select { |id| shared.includes?(id) }
        return false if theirs_seq == base_seq

        mine_seq = mine_rows.map(&.stable_id).select { |id| shared.includes?(id) }
        return true if mine_seq == base_seq
        return false if mine_seq == theirs_seq

        @declined_reorders << sid unless @declined_reorders.includes?(sid)
        false
      end

      private def theirs_rows(sid : String) : Array(BlockRow)
        (@source.blocks[sid]? || [] of TheirBlock).map do |block|
          BlockRow.new(block.stable_id, block.ordinal, block.text, block.rich_spans)
        end
      end

      # #525: `#theirs_rows` against the other set.
      private def theirs_guidance_rows(sid : String) : Array(BlockRow)
        (@source.guidance[sid]? || [] of TheirBlock).map do |block|
          BlockRow.new(block.stable_id, block.ordinal, block.text, block.rich_spans)
        end
      end

      # Two files edited by the *same* device can mint the same
      # fractional key for two different new blocks (`key_between` is
      # deterministic on purpose). `blocks` holds `UNIQUE (note_id,
      # ordinal)`, so a duplicate is re-keyed just after its twin rather
      # than left to abort the whole apply.
      private def rekey_collisions(rows : Array(BlockRow)) : Array(BlockRow)
        sorted = rows.sort_by { |row| {row.ordinal, row.stable_id} }
        seen = Set(String).new
        sorted.map_with_index do |row, index|
          if seen.includes?(row.ordinal)
            following = sorted[index + 1..].find { |other| other.ordinal != row.ordinal }
            fresh = SortKey.key_between(row.ordinal, following.try(&.ordinal), @device)
            seen << fresh
            BlockRow.new(row.stable_id, fresh, row.text, row.rich_spans)
          else
            seen << row.ordinal
            row
          end
        end
      end

      private def queue_block(note_sid : String, block_sid : String,
                              base : Merkle::BlockObject?, mine : BlockRow,
                              theirs : TheirBlock, set : String = GUIDANCE_SET_BODY,
                              cell : Int32? = nil, preview : String? = nil) : Nil
        # #525. A guidance line and a body block are both `BLOCK_TAG`
        # objects, so `.assert_conflict_kinds!` finds either row
        # well-formed -- it checks `objects.kind`, and the kind genuinely
        # is `block` for both. The kind is therefore NOT what tells a
        # resolver which table to write, and `set` is: it rides to
        # `merge_conflicts.block_set` through `#queue` and
        # `#insert_conflicts`, and `Conflicts.resolve!` reads it back to
        # choose between `Blocks#set_text` and `Guidance#set_line`.
        #
        # **This method used to REFUSE a guidance row here** (the raise
        # was #525's previous slice, and deliberately temporary). Without
        # a column the queued row was well-formed and about the wrong
        # table, which is not a bad row but a broken resolver: read off
        # `Blocks#note_id_of`, `Theirs` and `Edited` raised
        # `no block <id>` on a person's click -- `Blocks::Error` is in
        # neither `app_conflicts.cr`'s rescue list nor `cli.cr`'s, and
        # `ui.cr`'s main loop has no rescue at all, so it reached
        # `at_exit` and took the window -- while `Mine` took no write
        # path and silently stamped the row resolved. Fail-safe,
        # asymmetric, and repeatable, since the row survived unresolved.
        #
        # `guidance_spec.cr`'s "REFUSES a guidance conflict rather than
        # queueing one it cannot resolve" is that raise's pin, and it
        # flipping is how this column is known to have taken the path
        # over rather than to be sitting beside it.
        #
        # A line `TableRemap` reordered is queued as the merge saw it, all
        # three sides in the new column order, so the base and theirs a
        # person is shown line up with the header, and taking theirs
        # writes the new order. Those objects are written here, because
        # no note holds them yet.
        #
        # A table cell's row (`cell` set) stores the same three whole
        # lines, so the row is well-formed as any line's is; `Conflicts`
        # reads the one cell out of each. `preview` names the cell.
        if @remapped.includes?(block_sid)
          base = base.try { |b| @store.store_block!(block_sid, b.text, b.rich_spans) }
          @store.store_block!(block_sid, mine.text, mine.rich_spans)
          @store.store_block!(block_sid, theirs.text, theirs.rich_spans)
        end
        queue(note_sid, block_sid,
          base.try(&.hash),
          Merkle.digest(Merkle.serialize_block(block_sid, mine.text, mine.rich_spans)),
          Merkle.digest(Merkle.serialize_block(block_sid, theirs.text, theirs.rich_spans)),
          # Theirs', not mine's: mine is what stays in the note and can
          # be read there, and the queued row exists to carry the side
          # that did *not* land.
          preview || theirs.text, set, cell: cell)
      end

      # Every row this pass queues, from all three call sites: the scalar
      # collision in `#plan_both_modified`, the two block tiers through
      # `#queue_block`, and `#update`'s cycle branch.
      #
      # The guard fires **here** rather than in `#insert_conflicts`, and
      # the two were a real choice (#377). Both see every row -- nothing
      # reaches the table except through this method -- and the batch
      # buys nothing, because each row's kinds are decided independently
      # of its neighbours. What only this one has is the planner that
      # composed the hashes still on the stack, so the exception names
      # which branch authored the bad row instead of naming the loop that
      # was writing it out. That backtrace is the entire value of the
      # guard for the case it exists for: a call site added later, whose
      # mistake is invisible where it is made.
      private def queue(note_sid : String, key_sid : String, base_hash : String?,
                        mine_hash : String?, theirs_hash : String,
                        preview : String, set : String = GUIDANCE_SET_BODY,
                        kind : String? = nil, attachment : String? = nil,
                        cell : Int32? = nil) : Nil
        Import.assert_conflict_kinds!(@store, note_sid, key_sid, base_hash,
          mine_hash, theirs_hash, attachment: !attachment.nil?)
        conflicts << Conflict.new(note_sid, key_sid, base_hash, mine_hash,
          theirs_hash, preview, set, kind, attachment, cell)
      end

      # ----------------------------------------------------------------
      # Application
      # ----------------------------------------------------------------

      def apply! : Nil
        @creates.each { |sid| create(sid) }
        @updates.each { |sid, fields| update(sid, fields) }
        survivors = reparent_survivors
        @delete_set.each do |sid|
          if id = @ids[sid]?
            @conn.exec "DELETE FROM notes WHERE id = :id", id
          end
        end
        settle_archive(survivors)
        write_blocks
        write_annotations
        write_attachments
        insert_conflicts
        # The halves home lacks are read before the union lands them, and
        # named after it, so a signer is found whether its key came in
        # this drain or was already here.
        missing = Import.identity_missing_rows(@conn, @source.identity)
        arrived = missing["cross_signatures"]?
        arrived_revocations = missing["key_revocations"]?
        @runs_carried = Import.runs_missing(@conn, @source.identity)
        Import.union_identity!(@conn, @source.identity)
        if arrived
          links, kept = Import.split_ended_halves(@conn, arrived)
          @identity_links = Import.identity_links(@conn, links)
          @identity_kept = Import.identity_kept(@conn, kept)
        end
        if arrived_revocations
          @revocations_arrived = arrived_revocations[1].size
          @identity_revocations = Import.identity_revocations(@conn, arrived_revocations)
        end
        merge_settings
        # After the pins, so the decoration base written here is not
        # rewritten by `FileSettings.write_all!`.
        @decoration = Import.decoration_plan(@conn, @source)
        Import.apply_decoration!(@conn, @source, @decoration, @device)
      end

      # ADR-0040 §6: the file's pins, per key against the base, after the
      # note writes and before the caller's rebuild, so the merged root
      # names the merged pins. Here rather than beside the Pass because
      # `Import.report_on` runs this same `apply!` on a mirror.
      private def merge_settings : Nil
        mine = FileSettings.rows_on(@conn)
        merged = FileSettings.after_merge(@settings_base, mine, @source.settings,
          FileSettings.merge(@settings_base, mine, @source.settings), Keys::Keymap.default)
        @settings_changes = merged.carried.map { |key| {key, merged.rows[key]?.try(&.value)} }
        FileSettings.write_all!(@conn, merged.rows) unless merged.carried.empty?
      end

      # Every note this pass created, or whose `parent` or `archived` it
      # wrote, and everything under each, gets the flag its place says:
      # archived inside the Archive, live outside (plan 280,
      # CASCADEDRAIN; `Archive.misplaced`). A note home added under a
      # folder the copy archived is flagged (D6), and one home moved out
      # of it is cleared (D3, Paul: "The place wins"). Only touched notes:
      # a file archived before #564 keeps the live children it has under
      # archived folders until a drain moves them. Raw writes, like the
      # rest of the pass, which rehashes the whole tree after.
      #
      # `survivors` are the notes `#reparent_survivors` climbed out of a
      # deleted parent: in a file archived before #564 home's surviving
      # ancestor can be an archived folder (burl-support's pass).
      private def settle_archive(survivors : Array(String)) : Nil
        touched = @creates + survivors + @updates.select { |_, f| f.has_key?("parent") || f.has_key?("archived") }.keys
        touched.uniq.each do |sid|
          next if @delete_set.includes?(sid)
          id = @ids[sid]? || next
          Archive.misplaced(@conn, id).each do |(note_id, archived)|
            @conn.exec "UPDATE notes SET archived = :archived WHERE id = :id", archived ? 1 : 0, note_id
          end
        end
      end

      # Insert one theirs note (and, through `resolve_parent`, any of
      # its ancestors that are also being created), body empty — the
      # block pass fills it and the materialising triggers do the rest.
      private def create(sid : String) : Int64
        if id = @ids[sid]?
          return id
        end
        note = @source.notes[sid]? ||
               raise Error.new("theirs' tree names #{sid} but its rows do not carry it")
        parent_id = resolve_parent(note.parent_stable_id)
        @conn.exec(<<-SQL, parent_id, note.sort_key, Notes.fold_title(note.title), note.icon, note.format, note.extension, note.rich_spans, sid, note.archived ? 1 : 0, note.deleted ? 1 : 0)
          INSERT INTO notes (parent_id, sort_key, title, body, icon, format, extension, rich_spans, stable_id, archived, deleted)
          VALUES (:parent_id, :sort_key, :title, '', :icon, :format, :extension, :rich_spans, :stable_id, :archived, :deleted)
          SQL
        id = @conn.scalar("SELECT last_insert_rowid()").as(Int64)
        @ids[sid] = id
        @rewrites[sid] = theirs_rows(sid) unless @rewrites.has_key?(sid)
        # #525, and the line above's argument applied to the other
        # set: a note arriving **whole** arrives with everything it has,
        # and guidance dropped here would be lost silently -- the note
        # would land looking complete, with no conflict, no declined
        # reorder and nothing in the report to read.
        @guidance_rewrites[sid] = theirs_guidance_rows(sid) if !@guidance_rewrites.has_key?(sid) && guidance_writable?(sid)
        # ADR-0052, the same argument: a note arriving whole arrives with
        # its margin.
        @annotation_notes[sid] ||= {} of String => String
        # A note that arrives brings all of theirs' attachments: there is no
        # home side for them to merge with.
        @attachment_notes[sid] = {nil, nil}
        id
      end

      # A theirs-side parent, as a home rowid: the parent itself when it
      # survives here, else the nearest ancestor along *theirs'* chain
      # that does — a note theirs filed under something mine deleted
      # (and whose deletion stands) climbs out rather than dying with
      # it, mirroring the survivor rule `reparent_survivors` applies to
      # mine's notes.
      private def resolve_parent(parent_sid : String?) : Int64?
        # A note the fork made or moved into its folder lands under the
        # forked note: the folder never comes home (Paul, item 1).
        parent_sid = @shape.forked if parent_sid && parent_sid == @shape.folder
        while parent_sid
          return create(parent_sid) if @created.includes?(parent_sid)
          if !@delete_set.includes?(parent_sid) && (id = @ids[parent_sid]?)
            return id
          end
          parent_sid = @source.notes[parent_sid]?.try(&.parent_stable_id)
        end
        nil
      end

      private def update(sid : String, fields : Hash(String, String?)) : Nil
        id = @ids[sid]? || return
        # Mine as it was before this note's fields are written (#402): read
        # once, here, so a cycle row names the pre-drain note whatever
        # order `fields` holds -- a theirs-only field written before
        # `parent` must not be in "mine". It read `@store.hash_of(id)` at
        # the cycle, mid-loop, and was right only because `note_hashes`
        # is not rehashed until `Merkle#rebuild!` after the pass.
        mine_hash = @store.hash_of(id)
        fields.each do |field, value|
          if field == "parent"
            parent_id = resolve_parent(value)
            if creates_cycle?(id, parent_id)
              # Mine moved an ancestor under this note while theirs
              # moved this note under that ancestor: no tree holds both.
              # Mine's move stands and theirs queues, exactly as any
              # other scalar collision does -- and in exactly the same
              # *row shape*, which is what #358 is about.
              #
              # This used to park `@source.theirs_root` in `theirs_hash`
              # for want of a note object on this path. A row whose two
              # stable ids are equal is a note-scalar row, so
              # `Conflicts.pending` read that root back through
              # `Merkle#note_object` and raised `is not a burl-note-v3
              # object (tag "burl-tree-v1")` -- on the panel the app
              # opens on the very next line after a conflicted drain.
              # The row was malformed at queue time, not misread at read
              # time.
              #
              # So the planners record what they merged from and this
              # names theirs' *note*: base is the fork point's object,
              # mine is the live one this apply has not rehashed yet
              # (`Merkle#rebuild!` runs after the whole pass), theirs is
              # the object whose `parent` could not be applied. All
              # three stay reachable -- base and theirs under the two
              # `import:<id>:` pins a conflicted drain writes, mine
              # under the `history:` root the apply retains.
              base_hash, theirs_hash = @scalar_sides[sid]? ||
                                       raise Error.new("no planned note objects for #{sid}")
              queue(sid, sid, base_hash, mine_hash, theirs_hash, "parent")
            else
              @conn.exec "UPDATE notes SET parent_id = :parent_id WHERE id = :id", parent_id, id
            end
          else
            column = SCALAR_FIELDS.includes?(field) ? field : raise Error.new("unknown field #{field.inspect}")
            # Folding theirs' title makes ours differ from base, so a later rename
            # by theirs can conflict over a change ours never made (rare: only a
            # peer that writes control characters).
            value = value.try { |v| Notes.fold_title(v) } if field == "title"
            @conn.exec "UPDATE notes SET #{column} = :value WHERE id = :id", value, id
          end
        end
      end

      # Would putting `id` under `parent_id` make `id` its own ancestor?
      # Walked over live rows, because earlier updates this apply
      # already made may be part of the loop.
      private def creates_cycle?(id : Int64, parent_id : Int64?) : Bool
        current = parent_id
        while current
          return true if current == id
          current = @conn.query_one?("SELECT parent_id FROM notes WHERE id = :id", current, as: Int64?)
        end
        false
      end

      # A home note that survives (mine created or edited it) but whose
      # parent is going away climbs to its nearest surviving ancestor
      # *before* the deletes run, so the `ON DELETE CASCADE` can only
      # ever reach notes that are themselves condemned — the same
      # ordering argument `Checkout.apply!` makes. Returns the notes it
      # moved, which `#settle_archive` settles.
      private def reparent_survivors : Array(String)
        moved = [] of String
        @delete_set.each do |sid|
          doomed_id = @ids[sid]? || next
          children = [] of {Int64, String}
          @conn.query("SELECT id, stable_id FROM notes WHERE parent_id = :id", doomed_id) do |rs|
            rs.each { children << {rs.read(Int64), rs.read(String)} }
          end
          children.each do |(child_id, child_sid)|
            next if @delete_set.includes?(child_sid)
            @conn.exec("UPDATE notes SET parent_id = :parent_id WHERE id = :id",
              surviving_ancestor(sid), child_id)
            moved << child_sid
          end
        end
        moved
      end

      private def surviving_ancestor(sid : String) : Int64?
        current = sid.as(String?)
        while current
          if !@delete_set.includes?(current) && (id = @ids[current]?)
            return id
          end
          id = @ids[current]? || return nil
          current = @conn.query_one?(<<-SQL, id, as: String?)
            SELECT p.stable_id FROM notes n LEFT JOIN notes p ON p.id = n.parent_id
            WHERE n.id = :id
            SQL
        end
        nil
      end

      # Blocks land in two phases across every rewritten note, never
      # note by note: `blocks.stable_id` is UNIQUE file-wide, and a
      # block that moved between two rewritten notes would collide with
      # its old row if inserts started before every delete had run — the
      # trap `Checkout.apply!` documents, met here for the same reason.
      # The lines this drain merged from both sides, as one
      # `Attribution.record_import!` write.
      private def attribute_merged_lines : Nil
        merged = @rewrites.values.flatten.compact_map do |row|
          {row.stable_id, row.text, row.rich_spans} if @merged_lines.includes?(row.stable_id)
        end
        Attribution.record_import!(@conn, @import_id, merged)
      end

      private def write_blocks : Nil
        # Inside the `blocks_deferred` window, and each body materialized
        # once at the end, as `Checkout` does. Outside it every block
        # delete and insert re-materializes the whole body and
        # `notes_fts_au` re-indexes it, so a rewritten note costs the
        # square of its length: two thirds of a 100-135 s report or merge
        # of two lines in a 3,647-line note (measured 2026-11-28 on
        # `.backup` copies of burl.burl; `import_materialise_spec.cr`).
        # The window's rows go with the transaction if anything raises.
        @rewrites.each_key do |sid|
          next unless id = @ids[sid]?
          @conn.exec "INSERT OR IGNORE INTO blocks_deferred (note_id) VALUES (:id)", id # rule:deferblocks
        end
        @rewrites.each_key do |sid|
          next unless id = @ids[sid]?
          @conn.exec "DELETE FROM blocks WHERE note_id = :id", id
        end
        @rewrites.each do |sid, rows|
          next unless id = @ids[sid]?
          rows.each do |row|
            @conn.exec(<<-SQL, id, row.ordinal, row.text, row.rich_spans, row.stable_id)
              INSERT INTO blocks (note_id, ordinal, text, rich_spans, stable_id)
              VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
              SQL
          end
        end
        materializer = Blocks.new(@conn, merkle: @store)
        @rewrites.each_key do |sid|
          next unless id = @ids[sid]?
          @conn.exec "DELETE FROM blocks_deferred WHERE note_id = :id", id
          materializer.materialise!(@conn, id)
        end
        attribute_merged_lines
        # #525: the same two phases over the other set, and a
        # separate pair of loops rather than one interleaved with the
        # blocks above -- `guidance_blocks.stable_id` is UNIQUE file-wide
        # on its own, so its deletes have to all precede its inserts,
        # and nothing requires the two sets to be ordered against each
        # other.
        @guidance_rewrites.each_key do |sid|
          next unless id = @ids[sid]?
          @conn.exec "DELETE FROM guidance_blocks WHERE note_id = :id", id
        end
        @guidance_rewrites.each do |sid, rows|
          next unless id = @ids[sid]?
          rows.each do |row|
            @conn.exec(<<-SQL, id, row.ordinal, row.text, row.rich_spans, row.stable_id)
              INSERT INTO guidance_blocks (note_id, ordinal, text, rich_spans, stable_id)
              VALUES (:note_id, :ordinal, :text, :rich_spans, :stable_id)
              SQL
          end
        end
      end

      # ADR-0052 decision 6, ruled by the coordinator 2026-10-05: **no
      # conflict kind**. Every field of a remark but its anchor is
      # immutable -- no slice of plan 185 has an edit verb -- so a drain
      # merges remarks by rule and queues nothing:
      #
      # - **Union by id.** A remark on either side lands; none is ever
      #   dropped, which is ruling D's "never deleted".
      # - **The anchor merges three ways.** One side moved it: that side.
      #   Both moved it apart: the one whose line is in the merged body,
      #   mine when both are, mine when neither is (and the row is then
      #   retired by `Annotations.write`).
      # - **Any other field differs: refuse the drain.** No burl writer
      #   produces that; a hand-edited file does. The apply is one
      #   transaction, so home is left as it was.
      #
      # E's scalar conflict on `text` is the shape for the day an edit
      # verb is ruled, starting with widening `merge_conflicts.block_set`.
      private def plan_annotations(sid : String, base_obj : Merkle::NoteObject?) : Nil
        anchors = @annotation_notes[sid] ||= {} of String => String
        base_obj.try do |base|
          @store.annotations_of(base).each { |a| anchors[a.stable_id] = a.line_stable_id }
        end
      end

      private def write_annotations : Nil
        @annotation_notes.each do |sid, base_anchors|
          mine = {} of String => Annotations::Annotation
          @conn.query("SELECT #{Annotations::COLUMNS} FROM annotations WHERE note_stable_id = ?", sid) do |rs|
            rs.each { row = Annotations.read_row(rs); mine[row.stable_id] = row }
          end
          (@source.annotations[sid]? || [] of Annotations::Annotation).each do |theirs|
            ours = mine[theirs.stable_id]?
            unless ours
              Annotations.write(@conn, theirs)
              next
            end
            unless Import.same_remark?(ours, theirs)
              raise Error.new("annotation #{theirs.stable_id} on note #{sid} differs between the two " \
                              "copies in a field burl never changes -- the drain is not allowed")
            end
            anchor = merged_anchor(ours, theirs, base_anchors[theirs.stable_id]?)
            merged = Import.merge_removal(ours, theirs).copy_with(line_stable_id: anchor)
            next if merged == ours
            Annotations.write(@conn, merged)
          end
        end
      end

      # Decision 6's three-way anchor merge, unchanged: the side that moved
      # it wins; both moved, the anchor whose line is here wins, mine if
      # both or neither are.
      private def merged_anchor(ours : Annotations::Annotation, theirs : Annotations::Annotation,
                                base : String?) : String
        return ours.line_stable_id if ours.line_stable_id == theirs.line_stable_id
        if base == ours.line_stable_id
          theirs.line_stable_id
        elsif base == theirs.line_stable_id
          ours.line_stable_id
        elsif !line?(ours.line_stable_id) && line?(theirs.line_stable_id)
          theirs.line_stable_id
        else
          ours.line_stable_id
        end
      end

      private def line?(stable_id : String) : Bool
        !@conn.query_one?("SELECT 1 FROM blocks WHERE stable_id = ?", stable_id, as: Int64).nil?
      end

      # `OR IGNORE` against `merge_conflicts_one_per_cell`: one import
      # queues one row per block, or per cell of a table row, and a note
      # that hit both the scalar and the cycle path must not abort the
      # apply over saying so twice.
      private def insert_conflicts : Nil
        sql = <<-SQL
          INSERT OR IGNORE INTO merge_conflicts
            (import_id, note_stable_id, block_stable_id, base_hash, mine_hash, theirs_hash,
             block_set, kind, attachment, cell)
          VALUES (:import_id, :note_stable_id, :block_stable_id, :base_hash, :mine_hash, :theirs_hash,
                  :block_set, :kind, :attachment, :cell)
          SQL
        conflicts.each do |conflict|
          @conn.exec(sql, @import_id, conflict.note_stable_id, conflict.block_stable_id,
            Merkle.bin?(conflict.base_hash), Merkle.bin?(conflict.mine_hash),
            Merkle.bin(conflict.theirs_hash), conflict.block_set, conflict.kind, conflict.attachment,
            conflict.cell)
        end
      end

      private def field_of(note : Merkle::NoteObject, field : String) : String?
        case field
        when "parent"     then note.parent_stable_id
        when "sort_key"   then note.sort_key
        when "title"      then note.title
        when "format"     then note.format
        when "extension"  then note.extension
        when "icon"       then note.icon
        when "rich_spans" then note.rich_spans
          # `"0"`/`"1"`, which is what the column holds and what the
          # `UPDATE` below writes back. A `String?` map over a `Bool` field
          # is the shape this method already is; the conversion belongs at
          # the one place that knows the column is INTEGER.
        when "archived" then note.archived ? "1" : "0"
        when "deleted"  then note.deleted ? "1" : "0"
        else                 raise Error.new("unknown scalar field #{field.inspect}")
        end
      end
    end
  end
end

# The file drain reads a copy through these (plan 2184 STORE-1).
require "./import_file"
