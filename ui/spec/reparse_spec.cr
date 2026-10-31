require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# BUG REPARSE (plan 285, note 815): an outside write re-laid out the whole
# open note, whichever note it wrote, and again for the tail save that
# follows every MCP write. Counted on a real display before this change:
# 12 writes to another note, 24 re-parses of a 1080-line open note.
#
# What these count is the reading view's layout memo
# (`#structured_body_lines`): a miss is one whole re-parse and re-layout.
# Each write comes from a second connection, the only kind
# `PRAGMA data_version` sees, and `#detect_external_change!` adopts it as
# the frame would.
class Burl::UI::App
  def rp_select!(id : Int64) : Nil
    @tree.select_item(id)
    sync_body_to_selection!
  end

  def rp_detect! : Nil
    detect_external_change!
  end

  # One frame's layout, and how many re-layouts there have been so far.
  def rp_layout_misses : Int32
    structured_body_lines
    @body_structured_memo.misses
  end

  def rp_body_editor : RaylibWidgets::TextEditor
    @body_editor
  end

  def rp_body_text : String
    body_text
  end

  # A write by this session, which `data_version` never sees: the row
  # first, then the tree rebuilt from the notes, as a rename or a task
  # tick does.
  def rp_local_write!(& : Burl::Notes ->) : Nil
    yield @notes
    @tree.replace_items(@notes.all)
  end

  # How many times each refresh an outside write can trigger has run.
  @rp_seen_runs = 0
  @rp_dangling_runs = 0
  getter rp_seen_runs, rp_dangling_runs

  def refresh_seen! : Nil
    @rp_seen_runs += 1
    previous_def
  end

  def refresh_dangling_links! : Nil
    @rp_dangling_runs += 1
    previous_def
  end
end

private def with_notes(seen : Bool = false, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        other = notes.create(nil, "Other", "other line 1\nother line 2", format: "markdown")
        line = notes.blocks.of(other.id).first.stable_id
        body = (1..40).map { |i| "line #{i} of the open note" }.join("\n")
        open = notes.create(nil, "Open", body, format: "markdown")
        host = notes.create(nil, "Host", "before\n![[Other::#{line}]]\nafter", format: "markdown")
        view = notes.create(nil, "Query", "find:burl", format: Burl::Note::VIEW_FORMAT)
        view_line = notes.blocks.of(view.id).first.stable_id
        view_host = notes.create(nil, "View host", "before\n![[Query::#{view_line}]]\nafter", format: "markdown")
        linker = notes.create(nil, "Linker", "see [[Saved Search]]", format: "markdown")
        Burl::Seen.new(db.db, notes).enable! if seen
        db.save
        yield Burl::UI::App.new(notes, db), db, {open: open.id, other: other.id, host: host.id, linker: linker.id, line: line,
                                                 view_host: view_host.id, view_line: view_line}
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A second connection, as `app_trace_spec.cr`'s helper is, and the
# `data_version` it moves, so each example can show its write landed.
private def from_elsewhere(db : Burl::Database, &) : Nil
  before = db.data_version
  other = Burl::Database.open(db.path)
  begin
    yield Burl::Notes.new(other.db), other
  ensure
    other.close
  end
  db.data_version.should_not eq(before)
end

describe "an outside write re-lays out the open note only when it must (BUG REPARSE)" do
  it "leaves the open note's layout alone when another note is written" do
    with_notes do |app, db, ids|
      app.rp_select!(ids[:open])
      editor = app.rp_body_editor
      misses = app.rp_layout_misses
      from_elsewhere(db) { |notes| notes.set_body(ids[:other], "rewritten elsewhere") }
      app.rp_detect!
      app.rp_layout_misses.should eq(misses)
      app.rp_body_editor.should be(editor)
    end
  end

  # With the seen marks on, the first write to another note adds it to
  # the unseen set. That set bolds the tree's titles; the open note's
  # marks don't change, so neither does its layout.
  it "leaves it alone with the seen marks on, when another note becomes unseen" do
    with_notes(seen: true) do |app, db, ids|
      app.rp_select!(ids[:open])
      app.unseen_note?(ids[:other]).should be_false
      misses = app.rp_layout_misses
      from_elsewhere(db) { |notes| notes.set_body(ids[:other], "rewritten elsewhere") }
      app.rp_detect!
      app.unseen_note?(ids[:other]).should be_true
      app.rp_layout_misses.should eq(misses)
    end
  end

  # The save every MCP write ends with: it rebuilds the lean tail the
  # write left stale, so it commits and `data_version` moves, but no note
  # row changes. (A save with nothing to rebuild commits nothing, which
  # `#from_elsewhere` would refuse, so this one follows a write.)
  it "leaves it alone for a tail save that changed no note" do
    with_notes do |app, db, ids|
      app.rp_select!(ids[:open])
      from_elsewhere(db) { |notes| notes.set_body(ids[:open], "rewritten elsewhere") }
      app.rp_detect!
      editor = app.rp_body_editor
      misses = app.rp_layout_misses
      from_elsewhere(db) { |_, other| other.save }
      app.rp_detect!
      app.rp_layout_misses.should eq(misses)
      app.rp_body_editor.should be(editor)
    end
  end

  # The presence case for the three above: the open note's own write is
  # shown on the next frame, at the cost of exactly one re-layout, and
  # the tail save after it costs none.
  it "re-lays out the open note once when it is written, and not again for its tail save" do
    with_notes do |app, db, ids|
      app.rp_select!(ids[:open])
      misses = app.rp_layout_misses
      from_elsewhere(db) { |notes| notes.set_body(ids[:open], "rewritten elsewhere") }
      app.rp_detect!
      app.rp_body_text.should eq("rewritten elsewhere")
      app.rp_layout_misses.should eq(misses + 1)
      from_elsewhere(db) { |_, other| other.save }
      app.rp_detect!
      app.rp_layout_misses.should eq(misses + 1)
    end
  end

  # A note that embeds a line draws it, so a write to the line's note is
  # a write to what this layout shows (plan note 188). The quoted note's
  # new tree row carries it (`#embed_writes_key`): the outside write no
  # longer bumps the embed generation.
  it "re-lays out a note when a line it embeds is rewritten elsewhere" do
    with_notes do |app, db, ids|
      app.rp_select!(ids[:host])
      misses = app.rp_layout_misses
      from_elsewhere(db) { |notes| notes.blocks.set_text(ids[:line], "embedded line rewritten") }
      app.rp_detect!
      app.rp_layout_misses.should eq(misses + 1)
    end
  end

  # Plan 285's backlog: the key was the identity of the tree's whole row
  # array, so any row change re-laid out a note with a card.
  it "leaves a note with a card alone when a note it does not quote is written elsewhere" do
    with_notes do |app, db, ids|
      app.rp_select!(ids[:host])
      misses = app.rp_layout_misses
      from_elsewhere(db) { |notes| notes.set_body(ids[:open], "rewritten elsewhere") }
      app.rp_detect!
      app.rp_layout_misses.should eq(misses)
    end
  end

  # This session's own writes, which no version bump announces: the
  # quoted line is shown once, and another note costs nothing.
  it "re-lays out a note with a card for this session's write to its quoted line, and not to another note" do
    with_notes do |app, _, ids|
      app.rp_select!(ids[:host])
      misses = app.rp_layout_misses
      app.rp_local_write! { |notes| notes.set_body(ids[:open], "rewritten here") }
      app.rp_layout_misses.should eq(misses)
      app.rp_local_write! { |notes| notes.blocks.set_text(ids[:line], "embedded line rewritten here") }
      app.rp_layout_misses.should eq(misses + 1)
    end
  end

  # The tree holds no views, so a card quoting a view's line is looked up
  # in the views as well (burl-support, V1).
  it "re-lays out a note with a card when the view line it quotes is rewritten elsewhere" do
    with_notes do |app, db, ids|
      app.rp_select!(ids[:view_host])
      misses = app.rp_layout_misses
      from_elsewhere(db) { |notes| notes.blocks.set_text(ids[:view_line], "find:other") }
      app.rp_detect!
      app.rp_layout_misses.should eq(misses + 1)
    end
  end
end

# Plan 285's backlog, after BUG REPARSE: an outside write to the open note
# ran `#refresh_seen!` and `#refresh_dangling_links!` three times, once in
# the body reload and once for each of its two version bumps (the write
# and its tail save).
describe "an outside write runs each refresh once (plan 285)" do
  it "runs seen and the dangling list once for a write to the open note and its tail save" do
    with_notes(seen: true) do |app, db, ids|
      app.rp_select!(ids[:open])
      seen, dangling = app.rp_seen_runs, app.rp_dangling_runs
      from_elsewhere(db) { |notes| notes.set_body(ids[:open], "rewritten elsewhere") }
      app.rp_detect!
      from_elsewhere(db) { |_, other| other.save }
      app.rp_detect!
      app.rp_body_text.should eq("rewritten elsewhere")
      app.rp_seen_runs.should eq(seen + 1)
      app.rp_dangling_runs.should eq(dangling + 1)
    end
  end

  # The gates skip a bump that moved no notes row. These two inputs move
  # without one, and each still shows on its own bump.
  it "unbolds a note on the bump where another process records it seen" do
    with_notes(seen: true) do |app, db, ids|
      app.rp_select!(ids[:open])
      from_elsewhere(db) { |notes| notes.set_body(ids[:other], "rewritten elsewhere") }
      app.rp_detect!
      app.unseen_note?(ids[:other]).should be_true
      from_elsewhere(db) { |notes, other| Burl::Seen.new(other.db, notes).mark!(ids[:other]).should be_true }
      app.rp_detect!
      app.unseen_note?(ids[:other]).should be_false
    end
  end

  # A view inserted as a drain inserts a note it carries (`Import#create`):
  # the row alone, with no referrer rebound. `Notes#create` would rebind
  # the linking note's body, which moves a notes row, and so could not
  # tell the views from the notes.
  it "stops calling a link dangling on the bump where a drain-style insert adds a view it names" do
    with_notes do |app, db, ids|
      app.rp_select!(ids[:linker])
      app.dangling_links.map(&.[1]).should eq(["Saved Search"])
      from_elsewhere(db) do |notes, other|
        other.db.exec(<<-SQL, Burl::Note::VIEW_FORMAT, Burl::Notes.new_stable_id)
          INSERT INTO notes (parent_id, sort_key, title, body, format, stable_id)
          VALUES (NULL, 'zz', 'Saved Search', 'find:burl', ?, ?)
          SQL
        notes.find(ids[:linker]).try(&.body).should eq("see [[Saved Search]]")
      end
      app.rp_detect!
      app.dangling_links.should be_empty
    end
  end
end
