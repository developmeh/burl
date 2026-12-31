require "./spec_helper"
require "../src/burl"

# Plan 188's backlog, the `sync_links!` audit (burl-android, 2026-11-20,
# read off source at 62668a62): no production writer of note text skips
# the link pass. An audit is a snapshot; this keeps it true
# (burl-coordinator). After each public `Notes` writer, the `links` table
# must equal the edges derived from every body as it stands -- derived
# here with the public resolvers alone, by `#reconcile_links!`'s rules:
# each distinct ref, an embed through `#resolve_embed` and anything else
# through `#resolve_ref`, never an edge to itself.
#
# Each case is built so that the writer's own link pass is what makes the
# table right: skipping it leaves the table stale and that case fails by
# the writer's name. And every public method of `Notes` is classified --
# a writer with a case, a step whose caller syncs, or a read -- so a new
# writer added without a case fails `"classifies every public method"`.

# Every edge the bodies say, as `{src, dst}`.
private def gl_derived(notes : Burl::Notes, db : Burl::Database) : Set({Int64, Int64})
  edges = Set({Int64, Int64}).new
  db.db.query_all("SELECT id, body FROM notes", as: {Int64, String}).each do |(id, body)|
    Burl::WikiLinks.distinct(body).each do |ref|
      dst = ref.transclude ? notes.resolve_embed(ref) : notes.resolve_ref(ref)
      edges << {id, dst} if dst && dst != id
    end
  end
  edges
end

private def gl_table(db : Burl::Database) : Set({Int64, Int64})
  db.db.query_all("SELECT src_id, dst_id FROM links WHERE kind = 'ref'", as: {Int64, Int64}).to_set
end

private def gl_guard(notes : Burl::Notes, db : Burl::Database) : Nil
  table = gl_table(db)
  derived = gl_derived(notes, db)
  {missing: derived - table, stale: table - derived}.should eq({missing: Set({Int64, Int64}).new, stale: Set({Int64, Int64}).new})
end

# A notebook with B, and A linking it, synced.
private def gl_pair(notes : Burl::Notes) : {Int64, Int64}
  b = notes.create(nil, "B").id
  a = notes.create(nil, "A", body: "See [[B]].").id
  {a, b}
end

private def gl_lines(notes : Burl::Notes, id : Int64) : Array({String?, String})
  notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
end

# Writers whose own pass keeps `links` true, one case each.
GL_CASES = {
  "create" => ->(notes : Burl::Notes) {
    # Its own links, and a referrer's dangling link the new title resolves.
    notes.create(nil, "Before", body: "Waits for [[Later]].")
    notes.create(nil, "B")
    notes.create(nil, "Later", body: "Points at [[B]].")
    nil
  },
  "restore" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C", body: "Cites [[A]].")
    note = notes.find(a).not_nil!
    blocks = notes.blocks.of(a)
    notes.delete(a)
    notes.restore(note, blocks: blocks)
    nil
  },
  "restore_subtree" => ->(notes : Burl::Notes) {
    notes.create(nil, "B")
    parent = notes.create(nil, "P", body: "[[B]]")
    notes.create(parent.id, "Q", body: "[[B]] and [[P]]")
    # As the undo of a delete captures it (edit_controller.cr): the root, then
    # its subtree, which `#subtree` leaves the root out of.
    rows = [notes.find(parent.id).not_nil!] + notes.subtree(parent.id, 10)
    blocks = notes.subtree_blocks(parent.id).group_by(&.note_id)
    notes.delete(parent.id)
    notes.restore_subtree(rows, blocks)
    nil
  },
  "rename" => ->(notes : Burl::Notes) {
    notes.create(nil, "B", body: "Waits for [[C]].")
    x = notes.create(nil, "X")
    notes.rename(x.id, "C")
    nil
  },
  "set_body" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    notes.set_body(a, "Now [[C]] instead.")
    nil
  },
  "append_body" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    notes.append_body(a, "And [[C]].")
    nil
  },
  "set_body_lines" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    notes.set_body_lines(a, [{nil.as(String?), "Only [[C]] now."}])
    nil
  },
  # Back from "Only [[C]] now." to the "See [[B]]." A was created with.
  "roll_back!" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    created = Burl::NoteLog.entries(notes.session, notes.find(a).not_nil!.stable_id).first.seq
    notes.create(nil, "C")
    notes.set_body(a, "Only [[C]] now.")
    notes.roll_back!(a, created)
    nil
  },
  "merge_body_lines" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    base = notes.blocks.of(a)
    notes.merge_body_lines(a, gl_lines(notes, a) + [{nil.as(String?), "And [[C]]."}], base, Burl::Blocks::Side::Mine)
    nil
  },
  # A write-log entry replayed (WLOG-4): its change adds a link line.
  "replay_kept!" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    base = notes.blocks.of(a)
    change = gl_lines(notes, a) + [{nil.as(String?), "And [[C]]."}]
    stable = notes.find(a).not_nil!.stable_id
    notes.session.exec "INSERT INTO write_log (at, note, kind, base, change, writer) VALUES (?, ?, 'save', ?, ?, 'spec')",
      "2026-12-07T10:00:00.000Z", stable, Burl::WriteLog.base_of(base), change.to_json
    seq = notes.session.scalar("SELECT max(seq) FROM write_log").as(Int64)
    notes.replay_kept!(Burl::WriteLog::Entry.new(seq, "2026-12-07T10:00:00.000Z", stable, "save",
      Burl::WriteLog.base_of(base), change.to_json, nil)).should be_true
    nil
  },
  # A batch of the window's queue landed (ADR-0074): its save adds a link
  # line, and its mark commits with it.
  "land_queued!" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    base = notes.blocks.of(a)
    change = gl_lines(notes, a) + [{nil.as(String?), "And [[C]]."}]
    stable = notes.find(a).not_nil!.stable_id
    entry = Burl::WriteLog::Entry.new(1_i64, "2026-12-19T15:00:00.000Z", stable, "save",
      Burl::WriteLog.base_of(base), change.to_json, nil)
    notes.land_queued!([entry], "queue_applied.spec", 1_i64).should eq(1)
    nil
  },
  # A recipe's list call (note 2897, unit 3): its steps change the lines in
  # memory, and the notes are written once, at its end. The link is moved from
  # A to D, and then changed there, so only the last text counts.
  "paging" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    d = notes.create(nil, "D", body: "Text").id
    notes.atomically do
      notes.paging do
        before = {Burl::Verbs::LineRuns.of(notes, a), Burl::Verbs::LineRuns.of(notes, d)}
        Burl::Verbs::LineRuns.write(notes, d, [{a, before[0], [{nil.as(String?), "Moved"}]}, {d, before[1], before[1] + before[0]}])
        moved = Burl::Verbs::LineRuns.of(notes, d)
        Burl::Verbs::LineRuns.write(notes, d, [{d, moved, [moved[0], {moved[1][0], "See [[C]]."}]}])
      end
    end
    notes.find(d).not_nil!.body.should eq("Text\nSee [[C]].")
    nil
  },
  "force_body_lines" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    notes.force_body_lines(a, gl_lines(notes, a) + [{nil.as(String?), "And [[C]]."}])
    nil
  },
  "force_body" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    notes.force_body(a, notes.find(a).not_nil!.body + "\nAnd [[C]].")
    nil
  },
  "merge_body" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.create(nil, "C")
    notes.merge_body(a, "See [[C]].", notes.blocks.of(a))
    nil
  },
  "archive_section!" => ->(notes : Burl::Notes) {
    notes.create(nil, "B", body: "Waits for [[#{Burl::Archive::SECTION_TITLE}]].")
    notes.archive_section!
    nil
  },
  "deleted_section!" => ->(notes : Burl::Notes) {
    notes.create(nil, "B", body: "Waits for [[#{Burl::Deleted::SECTION_TITLE}]].")
    notes.deleted_section!
    nil
  },
  "unbind!" => ->(notes : Burl::Notes) {
    # Undo of a rename: the rename bound B's link to X, and the undo
    # renames back and unbinds, so nothing called C remains to resolve.
    notes.create(nil, "B", body: "Waits for [[C]].")
    x = notes.create(nil, "X")
    _, bindings = notes.recording_bindings { notes.rename(x.id, "C") }
    notes.rename(x.id, "X")
    notes.unbind!(bindings)
    nil
  },
  "resync_referrers!" => ->(notes : Burl::Notes) {
    b = notes.create(nil, "B", body: "Waits for [[C]].")
    notes.create(nil, "C")
    notes.session.exec "DELETE FROM links WHERE src_id = ?", b.id
    notes.resync_referrers!("C")
    nil
  },
  "sync_links!" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.session.exec "DELETE FROM links WHERE src_id = ?", a
    notes.sync_links!(a, notes.find(a).not_nil!.body)
    nil
  },
  # Writers that change no text and nothing a title resolves by
  # (`#resolve_title` filters on neither archived nor parent), and
  # `#delete`, whose edges cascade: the table stays true without a pass.
  "delete" => ->(notes : Burl::Notes) {
    _, b = gl_pair(notes)
    notes.delete(b)
    nil
  },
  "set_format"           => ->(notes : Burl::Notes) { a, _ = gl_pair(notes); notes.set_format(a, "plain"); nil },
  "set_icon"             => ->(notes : Burl::Notes) { a, _ = gl_pair(notes); notes.set_icon(a, "x"); nil },
  "set_extension"        => ->(notes : Burl::Notes) { a, _ = gl_pair(notes); notes.set_extension(a, "txt"); nil },
  "set_view"             => ->(notes : Burl::Notes) { a, _ = gl_pair(notes); notes.set_view(a, nil); nil },
  "set_rich_spans"       => ->(notes : Burl::Notes) { a, _ = gl_pair(notes); notes.set_rich_spans(a, nil); nil },
  "set_archived"         => ->(notes : Burl::Notes) { _, b = gl_pair(notes); notes.set_archived(b, true); nil },
  "archive_descendants!" => ->(notes : Burl::Notes) {
    _, b = gl_pair(notes)
    notes.create(b, "Child", body: "[[A]]")
    notes.archive_descendants!(b)
    nil
  },
  # The note log (ADR-0067) writes no text; its cases prove that.
  "log!" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.log!(a, "rename")
    nil
  },
  "log_purged!" => ->(notes : Burl::Notes) {
    gl_pair(notes)
    notes.log_purged!(["0000000000000000000000000000beef"])
    nil
  },
  "move" => ->(notes : Burl::Notes) {
    a, b = gl_pair(notes)
    notes.move(a, b, notes.next_sort_key(b))
    nil
  },
  "archive_into!" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    section = notes.archive_section!
    notes.archive_into!(a, section.id, notes.next_sort_key(section.id))
    nil
  },
  # ADR-0066's three: a move into Deleted and the field on and off. None
  # changes text or what a title resolves by.
  "delete_into!" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    section = notes.deleted_section!
    notes.delete_into!(a, section.id, notes.next_sort_key(section.id))
    nil
  },
  "mark_deleted!"  => ->(notes : Burl::Notes) { _, b = gl_pair(notes); notes.mark_deleted!(b); nil },
  "clear_deleted!" => ->(notes : Burl::Notes) { _, b = gl_pair(notes); notes.clear_deleted!([b]); nil },
  "annotate"       => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    notes.annotate(a, notes.blocks.of(a).first.stable_id, "A remark naming [[C]].")
    nil
  },
  "remove_annotation" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    remark = notes.annotate(a, notes.blocks.of(a).first.stable_id, "Remark")
    notes.remove_annotation(remark.stable_id)
    nil
  },
  "restore_annotation" => ->(notes : Burl::Notes) {
    a, _ = gl_pair(notes)
    remark = notes.annotate(a, notes.blocks.of(a).first.stable_id, "Remark")
    notes.remove_annotation(remark.stable_id)
    notes.restore_annotation(remark.stable_id)
    nil
  },
}

# Steps that write text only inside a writer that then syncs, and so are
# not asked to leave the table true alone: the binding steps (inside
# `#rename` :927, `#resync_referrers!` :2466, and the drain's
# `#rebind_renamed_referrers!` before its all-notes pass, import.cr:887
# then :1033), and the wrappers that run a block.
GL_STEPS = %w[bind_link_ids! bind_referrers! bind_after_drain! recording_bindings replaying_kept_moves atomically on_connection relink_all!
  written_by]

# Reads.
GL_READS = %w[all ancestors annotations attachments backlinks blocks blocks_at children count
  count_with_icon create_preview deleted_from find find_with_hash head links_out merkle next_sort_key
  pages previewing ref_links rename_preview rename_referrers resolve_embed resolve_ref resolve_stable_id
  resolve_title search search_like search_regexp search_regexp_totals search_titles_like
  search_titles_like_totals search_totals session sort_key_between subtree subtree_attachments subtree_blocks subtree_guidance
  table_resync_queries tagged_with views working_out would_cycle? write_conflict_lines write_conflict_newest writer]

# Settings of the handle itself, which write no row and no text and answer
# nothing: `show_waiting!` makes this handle's reads list the notes waiting
# in the window's queue (plan 2623 slice 2b). Not a read, since it reads
# nothing, and not a writer, since the file is as it was.
GL_SETTINGS = %w[show_waiting!]

GL_PUBLIC = {{ Burl::Notes.methods.select { |m| m.visibility == :public }.map(&.name.stringify).uniq }}

describe "the links table follows the text, after every Notes writer (plan 188's audit)" do
  it "classifies every public method of Notes as a writer with a case, a step, or a read" do
    unclassified = GL_PUBLIC.to_set - GL_CASES.keys.to_set - GL_STEPS.to_set - GL_READS.to_set - GL_SETTINGS.to_set
    unclassified.should be_empty
    # And nothing classified that no longer exists.
    (GL_CASES.keys.to_set + GL_STEPS.to_set + GL_READS.to_set + GL_SETTINGS.to_set - GL_PUBLIC.to_set).should be_empty
  end

  GL_CASES.each do |name, run|
    it "after #{name}" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        run.call(notes)
        gl_guard(notes, db)
      end
    end
  end

  # The guard can see a stale table: one edge deleted by hand fails it.
  it "fails when the table lacks an edge the text has (the control)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a, _ = gl_pair(notes)
      db.db.exec "DELETE FROM links WHERE src_id = ?", a
      expect_raises(Spec::AssertionFailed) { gl_guard(notes, db) }
    end
  end
end
