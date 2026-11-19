require "./spec_helper"

# Plan 280 backlog, #414: the two-pending-imports leg of #361. Two copies
# published from one base are each drained into a conflict of its own, so
# two imports' pins are live at once and both rows share the base. One
# import is resolved and `compact!` runs, expiring history the way
# conflicts_spec's #361 example does. The other import's row must still
# read all three sides: retiring the first import's pins, and collecting
# what only it held, must not free an object the second still needs.
describe "Two pending imports from one base (#414)" do
  it "keeps the second import's row readable after the first is resolved and compact! runs" do
    with_test_db do |home|
      with_scratch_path do |path_a|
        with_scratch_path do |path_b|
          notes = Burl::Notes.new(home.db)
          note = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
          home.save
          home.publish_copy_to(path_a)
          home.publish_copy_to(path_b)

          {path_a => {0, "THEIRS A"}, path_b => {2, "THEIRS B"}}.each do |path, (row, text)|
            copy = Burl::Database.open(path)
            begin
              blocks = Burl::Blocks.new(copy.db)
              id = Burl::Notes.new(copy.db).all.find! { |n| n.title == "Alpha" }.id
              blocks.set_text(blocks.of(id)[row].stable_id, text)
            ensure
              copy.save
              copy.close
            end
          end

          blocks = Burl::Blocks.new(home.db)
          lines = blocks.of(note.id)
          blocks.set_text(lines[0].stable_id, "MINE 0")
          blocks.set_text(lines[2].stable_id, "MINE 2")
          home.save

          home.import_from!(path_a).conflict_count.should eq(1)
          home.import_from!(path_b).conflict_count.should eq(1)
          # The fixture fired: two rows, from two imports.
          home.db.scalar("SELECT COUNT(DISTINCT import_id) FROM merge_conflicts WHERE resolved_at IS NULL")
            .as(Int64).should eq(2)

          first = home.pending_conflicts.find! { |r| r.theirs_text == "THEIRS A" }
          second = home.pending_conflicts.find! { |r| r.theirs_text == "THEIRS B" }
          hashes = home.db.query_one(
            "SELECT base_hash, mine_hash, theirs_hash FROM merge_conflicts WHERE id = ?", second.id,
            as: {Bytes, Bytes, Bytes})

          home.resolve_conflict!(first.id, Burl::Conflicts::Resolution::Mine)
          # Home edits the second row's line again, as #361's example does:
          # mine's object leaves the live tree, so once history expires only
          # the pending row holds it. Without this edit the live tree, and
          # each copy's `fork:` pin (which a drain advances to that copy's
          # tree), hold all three sides whatever the pins and the queue do,
          # and this example could not fail (measured: green with both
          # removed).
          blocks.set_text(blocks.of(note.id)[2].stable_id, "Later edit while pending")
          home.save
          3.times do
            home.db.exec("UPDATE merkle_roots SET created_at = '2000-01-01T00:00:00.000Z' " \
                         "WHERE kind IN ('history', 'checkpoint')")
            home.compact!
          end

          row = home.pending_conflicts.find! { |r| r.id == second.id }
          row.base_text.should eq("three")
          row.mine_text.should eq("Later edit while pending")
          home.merkle.block_object(hashes[1].hexstring).text.should eq("MINE 2")
          row.theirs_text.should eq("THEIRS B")
          {hashes[0], hashes[1], hashes[2]}.each do |h|
            home.db.scalar("SELECT COUNT(*) FROM objects WHERE hash = ?", h).as(Int64).should eq(1)
          end
          home.merkle.consistent?.should be_true
        end
      end
    end
  end
end
