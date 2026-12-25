require "./spec_helper"
require "../src/burl/cli"

# Plan 280, BUG BASEREVERT (lane-attachdrain-review, 2026-11-04; measured
# again on master 9cd0dfa7, 2026-11-20): a deletion that returns home's
# tree to an older tree the copy also holds is undone by the next drain.
# The copy is a snapshot (unstamped), so the drain discovers its base from
# the trees both files name. Home's revert writes new rows naming the old
# tree, and ranking by home's newest row picked that old tree as the base,
# so home's deletion read as "never happened" and the copy's older line
# came back.

# A home and an unstamped snapshot of it, with Alpha's history
# "one" -> "one\nadded" before the snapshot. Yields both paths and the
# two note ids.
private def with_snapshot_pair(&)
  with_scratch_path do |home_path|
    with_scratch_path do |copy_path|
      db = Burl::Database.create(home_path)
      alpha = beta = 0_i64
      begin
        notes = Burl::Notes.new(db.db)
        alpha = notes.create(nil, "Alpha", body: "one").id
        beta = notes.create(nil, "Beta", body: "b").id
        db.save
        notes.set_body(alpha, "one\nadded")
        db.save
      ensure
        db.close
      end
      Burl::CLI.run(["snapshot", home_path, copy_path], IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
      yield home_path, copy_path, alpha, beta
    end
  end
end

private def write(path : String, id : Int64, body : String) : Nil
  db = Burl::Database.open(path)
  begin
    Burl::Notes.new(db.db).set_body(id, body)
    db.save
  ensure
    db.close
  end
end

private def drained(home_path : String, copy_path : String, & : Burl::Notes ->) : Nil
  home = Burl::Database.open(home_path)
  begin
    home.import_from!(copy_path)
    yield Burl::Notes.new(home.db)
  ensure
    home.close
  end
end

describe "a drain's discovered base (plan 280, BUG BASEREVERT)" do
  it "keeps a deletion that returned home's tree to one the copy also holds" do
    with_snapshot_pair do |home, copy, alpha, beta|
      write(home, alpha, "one")          # home deletes "added": its tree is the older one again
      write(copy, beta, "b edited in B") # the copy changes something else
      drained(home, copy) do |notes|
        notes.find(alpha).not_nil!.body.should eq("one")
        notes.find(beta).not_nil!.body.should eq("b edited in B")
      end
    end
  end

  # The mirror: the copy is the side that went back. Its deletion arrives.
  it "brings home a deletion the copy made back to an older shared tree" do
    with_snapshot_pair do |home, copy, alpha, beta|
      write(copy, alpha, "one")
      write(home, beta, "b edited at home")
      drained(home, copy) do |notes|
        notes.find(alpha).not_nil!.body.should eq("one")
        notes.find(beta).not_nil!.body.should eq("b edited at home")
      end
    end
  end

  # The control: when the copy really did change Alpha after the snapshot,
  # its edit still arrives.
  it "still brings home an edit the copy made after the snapshot" do
    with_snapshot_pair do |home, copy, alpha, _beta|
      write(copy, alpha, "one\nadded\nmore from B")
      drained(home, copy) do |notes|
        notes.find(alpha).not_nil!.body.should eq("one\nadded\nmore from B")
      end
    end
  end

  # burl-support2's HIGH (break pass on b8ca577f): a snapshot taken straight
  # after a drain holds that drain's rows verbatim -- the pre-import
  # `history` row, `import:<id>:consumed`, and for a conflicted drain
  # `import:<id>:base`, which names the OLD base and must not vote
  # (#430). The fork must be chosen as `named_trees` chooses: newest first,
  # a same-millisecond tie to the newer rowid, the base pin parked. Against
  # a fork from before the drain, home "changed N since base" and the
  # snapshot's deletion of N would be dropped.
  # `order` forces the orderings support2 named, in both files alike so
  # the rows stay verbatim. :as_written leaves the drain's own clock. :tie
  # puts every row the drain wrote (the pre-import `history` row, `live`,
  # the stamped copy's `fork:` pin and any `import:` pins) in one
  # millisecond, as one transaction can, so only the tie rule decides: the
  # `history` row was written first, so the earliest-row tie b8ca577f made
  # picks the tree from before the drain. :base_newest makes the conflicted
  # drain's `import:<id>:base` pin strictly newest, which only parking it
  # keeps out. (A `history` row newer than the drain's pins is not drawn:
  # `retain!` runs first in the same transaction.)
  # :noresult and :noresult_tie are a drain that stored no result (one from
  # before the column, or a result since collected): its pins then vote as
  # they did, also in one millisecond with the `history` row.
  [{false, :as_written}, {false, :tie}, {true, :as_written}, {true, :tie}, {true, :base_newest},
   {false, :noresult}, {false, :noresult_tie}, {true, :noresult}, {true, :noresult_tie}].each do |(conflicted, order)|
    begin
      it "keeps a deletion the snapshot made of a note the drain just changed#{conflicted ? " (conflicted drain)" : ""} (#{order})" do
        with_scratch_path do |home_path|
          with_scratch_path do |fork_path|
            with_scratch_path do |snap_path|
              db = Burl::Database.create(home_path)
              n_sid = c_sid = ""
              begin
                notes = Burl::Notes.new(db.db)
                n = notes.create(nil, "N", body: "n")
                c = notes.create(nil, "C", body: "c")
                n_sid, c_sid = n.stable_id, c.stable_id
                db.save
                db.publish_copy_to(fork_path)
                copy = Burl::Database.open(fork_path)
                begin
                  cn = Burl::Notes.new(copy.db)
                  cn.set_body(cn.resolve_stable_id(n_sid).not_nil!, "n edited in the copy")
                  cn.rename(cn.resolve_stable_id(c_sid).not_nil!, "C as the copy calls it") if conflicted
                  copy.save
                ensure
                  copy.close
                end
                notes.rename(notes.resolve_stable_id(c_sid).not_nil!, "C as home calls it") if conflicted
                db.save
                db.import_from!(fork_path)
                notes.find(notes.resolve_stable_id(n_sid).not_nil!).not_nil!.body.should eq("n edited in the copy")
                db.pending_conflicts.size.should eq(conflicted ? 1 : 0)
              ensure
                db.close
              end
              # Snapshot straight after the drain, before any other save.
              Burl::CLI.run(["snapshot", home_path, snap_path], IO::Memory.new, IO::Memory.new).should eq(Burl::CLI::OK)
              unless order == :as_written
                [home_path, snap_path].each do |path|
                  raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
                  begin
                    if order.in?(:noresult, :noresult_tie)
                      raw.exec "UPDATE imports SET merged_root = NULL"
                      next if order == :noresult
                    end
                    stamp = "2099-01-01T00:00:00.500Z"
                    if order == :noresult_tie
                      stamp = raw.scalar("SELECT created_at FROM merkle_roots WHERE kind = 'history' AND reason LIKE 'import %'").as(String)
                    end
                    raw.exec "UPDATE merkle_roots SET created_at = ? WHERE name LIKE 'history:%' OR name LIKE 'import:%' " \
                             "OR name LIKE 'fork:%' OR name = 'live'", stamp
                    if order == :base_newest
                      raw.exec "UPDATE merkle_roots SET created_at = '2099-01-01T00:00:00.900Z' WHERE name LIKE 'import:%:base'"
                    end
                  ensure
                    raw.close
                  end
                end
              end
              snap = Burl::Database.open(snap_path)
              begin
                sn = Burl::Notes.new(snap.db)
                sn.delete(sn.resolve_stable_id(n_sid).not_nil!)
                snap.save
              ensure
                snap.close
              end
              home = Burl::Database.open(home_path)
              begin
                home.import_from!(snap_path)
                Burl::Notes.new(home.db).resolve_stable_id(n_sid).should be_nil
              ensure
                home.close
              end
            end
          end
        end
      end
    end
  end

  # burl-support2's MEDIUM: thinning can remove a pre-copy checkpoint from
  # one file only, so "a row only one side holds" is not "a row written
  # after the copy". Here home has lost the checkpoint that named "one"
  # before the copy; the snapshot still holds it. A row counts as after
  # the fork only if it is newer than the fork.
  it "keeps the deletion when home has pruned a checkpoint from before the snapshot" do
    with_snapshot_pair do |home, copy, alpha, beta|
      write(home, alpha, "one")
      raw = DB.open("sqlite3://#{URI.encode_path(File.expand_path(home))}")
      begin
        # The checkpoint from before the snapshot that names the tree home
        # has just gone back to ("one"): the snapshot still holds it.
        pre = raw.query_one("SELECT name FROM merkle_roots WHERE kind = 'checkpoint' AND hash = " \
                            "(SELECT hash FROM merkle_roots WHERE name = 'live') ORDER BY created_at, rowid LIMIT 1", as: String)
        raw.exec "DELETE FROM merkle_roots WHERE name = ?", pre
      ensure
        raw.close
      end
      write(copy, beta, "b edited in B")
      drained(home, copy) do |notes|
        notes.find(alpha).not_nil!.body.should eq("one")
      end
    end
  end
end
