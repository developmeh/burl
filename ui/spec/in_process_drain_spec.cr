require "./spec_helper"
# Everything, for `app_trace_spec.cr`'s reason: `App` is reopened by sixty
# `app_*.cr` files and compiles only whole.
require "../src/burl_ui/*"

# Plan 284, Paul's bug of 2026-10-15: a drain received by `serve` does not
# show in the open burl until reload.
#
# ## What was measured, and which half of it this file holds
#
# On master 7e88ad62, in a private Xvfb, with burl-ui open on a notebook:
# `burl-backend merge` and an external `burl-backend serve --receive` were
# both adopted within a second -- they write on another connection, and
# `PRAGMA data_version` reports another connection's commits. The drain
# that was NOT adopted is the one burl-ui's own Serve panel receives:
# `Serve::Host` is handed the app's own `Database`, the pool is pinned to
# one connection, and the pragma never moves for a connection's own
# commits. The window drew the old tree 10 s after the file held the new
# one.
#
# The panel's whole contribution is `@database.import_from!(spool_path)` on
# the app's handle (`Serve::Host#serve_receive`), so that call on that
# handle is the fixture here, and an HTTP server would add nothing but a
# port. Like `app_trace_spec.cr` this drives `App` with no window: fit for
# "did the poll adopt the rows", not for anything drawn.
class Burl::UI::App
  def spec_detect_external_change! : Nil
    detect_external_change!
  end
end

private def with_app_and_copy(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        plans = notes.create(nil, "Plans")
        notes.create(plans.id, "Active")
        backlog = notes.create(plans.id, "Backlog")
        notes.create(backlog.id, "Bug A", "first line\nsecond line OLD")
        db.save
        copy_path = File.join(dir, "copy.burl")
        db.publish_copy_to(copy_path)
        yield Burl::UI::App.new(notes, db), db, copy_path
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

# The other device's work: a note created under Active, Bug A moved from
# Backlog to Active, and a line of it edited -- the AC's three kinds.
private def edit_the_copy(copy_path : String) : Nil
  copy = Burl::Database.open(copy_path)
  begin
    notes = Burl::Notes.new(copy.db)
    active = notes.all.find! { |n| n.title == "Active" }
    bug = notes.all.find! { |n| n.title == "Bug A" }
    notes.create(active.id, "DRAIN-NEW-PLAN", "made in the copy")
    notes.move(bug.id, active.id, notes.next_sort_key(active.id))
    notes.set_body(bug.id, "first line\nsecond line DRAIN-EDITED")
  ensure
    copy.save
    copy.close
  end
end

private def shown(app : Burl::UI::App, title : String) : Burl::Note?
  app.tree.items.find { |n| n.title == title }
end

describe "a drain received on the app's own Database (plan 284)" do
  it "is adopted by the next poll: the new note, the move and the line edit" do
    with_app_and_copy do |app, db, copy_path|
      edit_the_copy(copy_path)
      app.spec_detect_external_change!
      # Setup control: the copy really carries the change and the app has
      # not seen it yet, so the assertions below cannot pass on a tree that
      # was already current.
      shown(app, "DRAIN-NEW-PLAN").should be_nil
      before = db.data_version
      seen = db.external_changes_seen

      db.import_from!(copy_path).conflict_count.should eq(0)

      # The premise, asserted rather than assumed: this is the write the
      # pragma cannot see. If SQLite or the pool ever changes so that it
      # does, this line fails and the example stops claiming to test the
      # invisible case.
      db.data_version.should eq(before)

      app.spec_detect_external_change!
      # Counted once, which is what makes the `eq(seen)` examples below
      # mean something: the counter this file reads does move for a
      # drain that should be seen.
      db.external_changes_seen.should eq(seen + 1)

      active = shown(app, "Active").not_nil!
      created = shown(app, "DRAIN-NEW-PLAN")
      created.should_not be_nil
      created.not_nil!.parent_id.should eq(active.id)
      bug = shown(app, "Bug A").not_nil!
      bug.parent_id.should eq(active.id)
      bug.body.should eq("first line\nsecond line DRAIN-EDITED")
    end
  end

  # The absence control for the example above: with nothing drained the
  # poll leaves the tree as it was, so "adopted" above is the drain and not
  # a poll that reloads every time.
  it "leaves the tree alone when nothing was drained" do
    with_app_and_copy do |app, db, copy_path|
      edit_the_copy(copy_path)
      app.spec_detect_external_change!
      items = app.tree.items.sort_by(&.id)
      3.times { app.spec_detect_external_change! }
      app.tree.items.sort_by(&.id).should eq(items)
      shown(app, "DRAIN-NEW-PLAN").should be_nil
    end
  end

  # The Import dialog drains on the same handle, and adopts the result
  # itself through `#reset_to!`. That method's baseline has to be
  # `observed_version` too (app.cr, `@db_data_version =`): on
  # `data_version` it would leave the drain's own count unconsumed, and
  # the next poll would report a change from another program that was
  # this app's own, already on screen. burl-ff's P1 (break pass on
  # 421d252c): the example above stays green with that line reverted,
  # and this one does not.
  it "is not seen again after the Import dialog applied it" do
    with_app_and_copy do |app, db, copy_path|
      edit_the_copy(copy_path)
      app.spec_detect_external_change!
      seen = db.external_changes_seen

      app.preview_copy!(copy_path)
      app.apply_merge_preview!
      # Setup control: the dialog's drain landed, and it was counted.
      shown(app, "DRAIN-NEW-PLAN").should_not be_nil
      db.drains_in_process.should eq(1)

      3.times { app.spec_detect_external_change! }
      db.external_changes_seen.should eq(seen)
    end
  end

  # A drain counts only once it has committed (burl-fb's ruling on
  # 421d252c): `external_changes_seen` reaches the crash report and a
  # trace attribute as "something changed", and a refusal changed
  # nothing. burl-ff's P3 and P4, which read a delta of 1 on 421d252c.
  it "does not count a refused drain" do
    with_app_and_copy do |app, db, copy_path|
      app.spec_detect_external_change!
      items = app.tree.items.sort_by(&.id)
      seen = db.external_changes_seen

      expect_raises(Burl::Import::Refused) do
        db.import_from!(copy_path + ".missing")
      end

      db.drains_in_process.should eq(0)
      app.spec_detect_external_change!
      db.external_changes_seen.should eq(seen)
      app.tree.items.sort_by(&.id).should eq(items)
    end
  end

  # The refusal above stops in `check_source_file!`, before anything is
  # written. This one gets further: `.read_source` commits the copy's
  # merkle objects on this handle's connection, and only then does
  # `.stamped_base` refuse, because the fork pin is gone here. A commit
  # happened, and the count must still not move -- it counts the merge's
  # COMMIT, not any commit (burl-ff, re-read of 22a9b870).
  it "does not count a drain refused after its objects were committed" do
    with_app_and_copy do |app, db, copy_path|
      edit_the_copy(copy_path)
      db.db.exec "DELETE FROM merkle_roots WHERE name LIKE 'fork:%'"
      app.spec_detect_external_change!
      items = app.tree.items.sort_by(&.id)
      seen = db.external_changes_seen
      objects = db.db.scalar("SELECT count(*) FROM objects").as(Int64)

      expect_raises(Burl::Import::Refused, /fork pin fork:\S+ is missing here/) do
        db.import_from!(copy_path)
      end

      # Setup control: the refusal came after `.read_source`'s commit, so
      # this is the case the predicate has to tell apart from a merge.
      db.db.scalar("SELECT count(*) FROM objects").as(Int64).should be > objects
      db.drains_in_process.should eq(0)
      app.spec_detect_external_change!
      db.external_changes_seen.should eq(seen)
      app.tree.items.sort_by(&.id).should eq(items)
    end
  end

  it "does not count a drain with nothing to do" do
    with_app_and_copy do |app, db, copy_path|
      edit_the_copy(copy_path)
      db.import_from!(copy_path)
      app.spec_detect_external_change!
      drains = db.drains_in_process
      seen = db.external_changes_seen

      # Setup control: the second drain of the same copy really is the
      # friendly non-event, so the zero below is about counting.
      db.import_from!(copy_path).nothing_to_do.should be_true

      db.drains_in_process.should eq(drains)
      app.spec_detect_external_change!
      db.external_changes_seen.should eq(seen)
    end
  end
end
