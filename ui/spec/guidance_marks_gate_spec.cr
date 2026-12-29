require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# BUG GUIDEPERF (plan 285, note 736), cause 2: the tree's guidance marks
# are rebuilt only when `App::GuidanceMarksKey` moves, not on every
# frame. burl-ff measured the per-frame rebuild at 57% of the main
# thread on an idle window.
#
# The count is the instrument: `#refresh_guidance_marks!` is wrapped so
# each run is counted, and the frame is `#refresh_from_database!`, the
# frame's own call. Every "no run" example has a "run" twin, so a
# counter that never moves cannot pass them.
class Burl::UI::App
  @gm_runs = 0

  def gm_runs : Int32
    @gm_runs
  end

  private def refresh_guidance_marks!(key : GuidanceMarksKey = guidance_marks_key) : Nil
    @gm_runs += 1
    previous_def(key)
  end

  def gm_frame! : Nil
    refresh_from_database!
  end

  def gm_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def gm_guided : Set(Int64)
    @guided_notes
  end

  def gm_unaccepted : Set(Int64)
    @unaccepted_notes
  end

  def gm_box : GuidanceView?
    guidance_view
  end

  def gm_switch!(notes : Burl::Notes, db : Burl::Database) : Nil
    reset_to!(notes, db)
  end
end

private def with_guided_notes(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        guided = notes.create(nil, "Guided", "body", format: "markdown")
        plain = notes.create(nil, "Plain", "body", format: "markdown")
        Burl::Guidance.new(db.db).set(guided.id, ["Be careful."])
        db.save
        app = Burl::UI::App.new(notes, db)
        app.gm_select!(guided.id)
        # Two frames to settle: the first builds the marks before
        # `#sync_body_to_selection!` sets the body note, which is in the
        # key, so the second builds them once more.
        2.times { app.gm_frame! }
        yield app, db, guided, plain
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# A second connection to the same file: the MCP server, or another
# window, as far as this app can tell.
private def from_outside(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    yield other
  ensure
    other.close
  end
end

describe "the guidance marks' gate (BUG GUIDEPERF, note 736)" do
  it "does not rebuild the marks across 100 idle frames" do
    with_guided_notes do |app, _, guided, _|
      app.gm_guided.should eq(Set{guided.id}) # the first frame built them
      before = app.gm_runs
      100.times { app.gm_frame! }
      (app.gm_runs - before).should eq(0)
    end
  end

  it "rebuilds them after a write from outside, and shows it" do
    with_guided_notes do |app, db, guided, plain|
      from_outside(db) { |other| Burl::Guidance.new(other.db).set(plain.id, ["Also careful."]) }
      before = app.gm_runs
      app.gm_frame!
      (app.gm_runs - before).should eq(1)
      app.gm_guided.should eq(Set{guided.id, plain.id})
      app.gm_unaccepted.should contain(plain.id)
      # ...and is idle again once it has.
      before = app.gm_runs
      10.times { app.gm_frame! }
      (app.gm_runs - before).should eq(0)
    end
  end

  it "rebuilds them after an accept from outside" do
    with_guided_notes do |app, db, guided, _|
      app.gm_unaccepted.should contain(guided.id)
      from_outside(db) { |other| Burl::Guidance.new(other.db).accept!(guided.id) }
      app.gm_frame!
      app.gm_unaccepted.should_not contain(guided.id)
    end
  end

  # The file is only rows: the body stored for an accepted line can be
  # changed there with no guidance write at all. The key moves with any
  # commit from outside, and the rebuild compares the press with the text
  # the file then holds, so the mark and the box are back on the very next
  # frame.
  it "shows an accepted text as not accepted once its stored body is another, from outside" do
    with_guided_notes do |app, db, guided, _|
      app.show_guidance_box!
      app.accept_guidance!
      app.gm_unaccepted.should_not contain(guided.id)
      app.gm_box.not_nil!.own_accepted.should be_true
      from_outside(db) do |other|
        store = Burl::Merkle.new(other.db)
        object = Burl::Guidance.new(other.db).object_for(guided.id).not_nil!
        block = store.block_object(object.blocks.first)
        body = Burl::Merkle.serialize_block(block.stable_id, "Be careless.", block.rich_spans)
        other.db.exec("UPDATE objects SET body = ?, size = ? WHERE hash = ?",
          body, body.bytesize, Burl::Merkle.bin(object.blocks.first))
      end
      before = app.gm_runs
      app.gm_frame!
      (app.gm_runs - before).should eq(1)
      app.gm_unaccepted.should contain(guided.id)
      box = app.gm_box.not_nil!
      box.own_accepted.should be_false
      Burl::Guidance.new(db.db).stored_lines(guided.id).should eq(["Be careless."])
    end
  end

  it "shows an accept made in the window" do
    with_guided_notes do |app, _, guided, _|
      app.gm_unaccepted.should contain(guided.id)
      app.show_guidance_box!
      app.accept_guidance!
      app.gm_unaccepted.should_not contain(guided.id)
      # The accept rebuilt them itself, and stored the key, so the next
      # frame has nothing to do.
      before = app.gm_runs
      app.gm_frame!
      (app.gm_runs - before).should eq(0)
      app.gm_unaccepted.should_not contain(guided.id)
    end
  end

  it "rebuilds them when the selection moves" do
    with_guided_notes do |app, _, _, plain|
      before = app.gm_runs
      app.gm_select!(plain.id)
      app.gm_frame!
      (app.gm_runs - before).should be > 0
    end
  end

  # Another notebook, built to collide with this one on everything but
  # which note carries guidance: the same two notes in the same order, so
  # the same ids, and the same selection afterwards. Two fields of the
  # key move across the switch, each enough alone: `#reset_to!` clears
  # the body note, and it builds a new tree, so the rows' Fingerprint
  # names a new array. Dropping both from the comparison turns this red.
  it "rebuilds them after switching to another notebook" do
    with_guided_notes do |app, _, guided, plain|
      app.gm_guided.should eq(Set{guided.id})
      with_test_db do |other_db|
        other = Burl::Notes.new(other_db.db)
        other.create(nil, "Guided", "body", format: "markdown").id.should eq(guided.id)
        other.create(nil, "Plain", "body", format: "markdown").id.should eq(plain.id)
        Burl::Guidance.new(other_db.db).set(plain.id, ["Only here."])
        other_db.save
        app.gm_switch!(other, other_db)
        app.gm_select!(guided.id)
        2.times { app.gm_frame! }
        app.gm_guided.should eq(Set{plain.id})
      end
    end
  end
end
