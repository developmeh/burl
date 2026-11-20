require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 1509: after a body flush the tree re-reads the one note written
# (`TreeView#replace_item`) instead of every note (`@notes.all`, 22-38 ms
# a flush on 5,000 notes). That is the same tree only if two things hold,
# and this file checks both after every flush of a long random run:
#
# 1. **The tree equals a full re-read.** After each flush, the tree's
#    sibling lists (every field of every note), its visible rows and its
#    selection are compared with the same tree after the old
#    `replace_items(@notes.all)`.
# 2. **The flush wrote no other note's row.** The tree holds notes rows
#    alone, so (1) can only break if a flush writes some other row of
#    `notes`. WriteAudit's update hook collects every rowid written
#    during the flush, from statements and triggers alike, and the set
#    must be the flushed note's own. This is what fails first if a later
#    change makes a flush write another note, from any call site.
#
# The run includes resync steps: another handle deletes a line that other
# notes embed (`![[...::id]]`), and the app, still holding that line,
# edits it. The flush brings the line back under its old id, and
# `resync_id_referrers!` restores the embedders' links. That is the one
# place a flush reaches other notes, and it writes `links` only. The run
# counts these steps and checks that the links really changed in each.

class RaylibWidgets::TreeView(T)
  def spec_lists
    @children.to_a.reject { |(_, list)| list.empty? }
      .sort_by { |(parent, _)| parent || -1_i64 }
      .map { |(parent, list)| {parent, list.dup} }
  end
end

class Burl::UI::App
  def spec_tree_state
    {@tree.spec_lists, @tree.visible_rows.dup, @tree.selected}
  end

  def spec_full_reread! : Nil
    @tree.replace_items(@notes.all)
  end

  def spec_line_ids : Array(String?)
    @body_editor.line_ids
  end

  def spec_line_count : Int32
    @body_editor.line_count
  end

  def spec_type_on_row(row : Int32, text : String) : Nil
    @body_editor.move_to(RaylibWidgets::TextEditor::Pos.new(row, @body_editor.line(row).size))
    @body_editor.insert_text(text)
    @body_autosaver.edited
  end

  def spec_type_at_end(text : String) : Nil
    spec_type_on_row(@body_editor.line_count - 1, text)
  end

  def spec_delete_row(row : Int32) : Nil
    from = RaylibWidgets::TextEditor::Pos.new(row - 1, @body_editor.line(row - 1).size)
    to = RaylibWidgets::TextEditor::Pos.new(row, @body_editor.line(row).size)
    @body_editor.move_to(from)
    @body_editor.move_to(to, extending: true)
    @body_editor.delete_selection
    @body_autosaver.edited
  end
end

private def with_flush_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  audit = Burl::WriteAudit.enabled = true
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      Burl::WriteAudit.enabled = false if audit
    end
  end
end

private def links_into(db : Burl::Database, id : Int64) : Array({Int64, String})
  db.db.query_all("SELECT src_id, kind FROM links WHERE dst_id = ? ORDER BY src_id, kind", id,
    as: {Int64, String})
end

describe "the tree after a body flush (plan 1509: one note re-read, not all)" do
  it "equals a full re-read after every flush of a random run, and no flush writes another note's row" do
    with_flush_app do |db, notes|
      rng = Random.new(1509)
      # Four notes at the root, the ones edited, each twelve lines long.
      targets = (1..4).map do |t|
        notes.create(nil, "Target #{t}", (1..12).map { |l| "line #{l} of target #{t}" }.join("\n"))
      end
      # Notes that embed lines of the targets, and plain notes, nested at
      # random under the targets and under each other.
      made = targets.dup
      embedded = Hash(Int64, Array(String)).new { |h, k| h[k] = [] of String }
      24.times do |i|
        parent = made[rng.rand(made.size)]
        if i % 3 == 0
          target = targets[rng.rand(targets.size)]
          line = notes.blocks.of(target.id)[rng.rand(12)].stable_id
          embedded[target.id] << line
          made << notes.create(parent.id, "Embedder #{i}", "Quoting ![[#{target.title}::#{line}]] here.")
        else
          made << notes.create(parent.id, "Note #{i}", "plain #{i}")
        end
      end
      app = Burl::UI::App.new(notes, db)
      outside_db = Burl::Database.open(db.path)
      outside = Burl::Notes.new(outside_db.db)
      steps = 0
      edits = 0
      resyncs = 0
      begin
        120.times do |step|
          target = targets[rng.rand(targets.size)]
          app.spec_select!(target.id)
          app.spec_step("edit-body")
          kind = rng.rand(10)
          resync_links = nil.as(Array({Int64, String})?)
          case kind
          when 0, 1
            # A resync step: a line others embed, deleted by another
            # handle, then edited here, where the buffer still holds it.
            held = app.spec_line_ids
            candidates = embedded[target.id].select { |line| held.includes?(line) }
            line = candidates.empty? ? nil : candidates.sample(rng)
            if line && (row = held.index(line))
              blocks = outside.blocks.of(target.id).reject { |b| b.stable_id == line }
              outside.set_body_lines(target.id, blocks.map { |b| {b.stable_id.as(String?), b.text} })
              resync_links = links_into(db, target.id)
              app.spec_type_on_row(row, " revived #{step}")
              edits += 1
            end
          when 2, 3, 4, 5
            app.spec_type_on_row(rng.rand(app.spec_line_count), " w#{step}")
            edits += 1
          when 6, 7
            app.spec_type_at_end("\nadded #{step}")
            edits += 1
          when 8
            if app.spec_line_count > 4
              app.spec_delete_row(1 + rng.rand(app.spec_line_count - 1))
              edits += 1
            end
          end
          written = Burl::WriteAudit.rows_written { app.spec_step("escape") }
          notes_rows = written["notes"]? || Set(Int64).new
          # No other note's row, ever; and an edit does write its own,
          # so the hook is shown to be collecting.
          {step, (notes_rows - Set{target.id}).to_a}.should eq({step, [] of Int64})
          {step, notes_rows.includes?(target.id)}.should eq({step, true}) if written["blocks"]?

          if before = resync_links
            after = links_into(db, target.id)
            {step, after != before}.should eq({step, true})
            resyncs += 1
          end

          actual = app.spec_tree_state
          app.spec_full_reread!
          {step, actual}.should eq({step, app.spec_tree_state})
          steps += 1
        end
      ensure
        outside_db.close
      end
      # The run did what it says: every step compared, and enough edits
      # and resyncs to mean something.
      steps.should eq(120)
      edits.should be > 80
      resyncs.should be >= 5
    end
  end

  it "falls back to a full re-read when the flushed note has moved under another parent" do
    with_flush_app do |db, notes|
      a = notes.create(nil, "A", "one\ntwo")
      b = notes.create(nil, "B", "")
      app = Burl::UI::App.new(notes, db)
      app.spec_select!(a.id)
      app.spec_step("edit-body")
      app.spec_type_at_end(" more")
      # Another handle moves A under B while the editor is open.
      outside_db = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(outside_db.db).move(a.id, b.id, "m")
      ensure
        outside_db.close
      end
      app.spec_step("escape")
      actual = app.spec_tree_state
      app.spec_full_reread!
      actual.should eq(app.spec_tree_state)
      actual[0].find { |(parent, _)| parent == b.id }.should_not be_nil
    end
  end
end
