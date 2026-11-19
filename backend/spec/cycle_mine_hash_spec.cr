require "./spec_helper"

# Plan 280 backlog, #402: a cycle conflict's `mine_hash` must name mine's
# note as it was before the drain. `Import::Pass#update` writes a note's
# planned fields in `SCALAR_FIELDS` order and queues the cycle row when it
# reaches `parent`. It read mine's hash at that moment, so a theirs-only
# field written before `parent` would already be in "mine" -- and it was
# right only because `parent` happens to be listed first.
#
# The fixture is #358's cycle with one theirs-only field riding along
# (`icon`: home never touched it, the copy set it), which is exactly the
# field that would leak, on a note both sides changed (home renamed it).
describe "A cycle conflict's mine hash (#402)" do
  it "names mine's note as it was before the drain, whatever order the fields are written in" do
    with_test_db do |home|
      with_scratch_path do |copy_path|
        notes = Burl::Notes.new(home.db)
        alpha = notes.create(nil, "Alpha", body: "alpha")
        beta = notes.create(nil, "Beta", body: "beta")
        home.save
        home.publish_copy_to(copy_path)

        copy = Burl::Database.open(copy_path)
        begin
          copy_notes = Burl::Notes.new(copy.db)
          copy_alpha = copy_notes.all.find { |n| n.title == "Alpha" }.not_nil!
          copy_beta = copy_notes.all.find { |n| n.title == "Beta" }.not_nil!
          copy_notes.move(copy_alpha.id, copy_beta.id, copy_alpha.sort_key)
          copy_notes.set_icon(copy_alpha.id, "theirs-icon")
        ensure
          copy.save
          copy.close
        end

        notes.move(beta.id, alpha.id, notes.find(beta.id).not_nil!.sort_key)
        # Home changes Alpha too, so both sides changed it and its fields are
        # planned by `plan_both_modified`, in `SCALAR_FIELDS` order. A note
        # only theirs changed goes through `take_theirs`, in the diff's
        # order, which the constant never touched.
        notes.rename(alpha.id, "Alpha at home")
        home.save
        before = home.merkle.hash_of(alpha.id).not_nil!

        home.import_from!(copy_path).conflict_count.should eq(1)
        mine = home.db.query_one("SELECT mine_hash FROM merge_conflicts WHERE note_stable_id = ?",
          alpha.stable_id, as: Bytes)
        # The fixture fired: the drain applied theirs' icon and kept home's
        # title, so this note's fields were planned as both-modified.
        notes.find(alpha.id).not_nil!.icon.should eq("theirs-icon")
        notes.find(alpha.id).not_nil!.title.should eq("Alpha at home")
        Burl::Merkle.hex(mine).should eq(before)
      end
    end
  end
end
