require "./spec_helper"

# #576 (plan 188 R2): undoing a delete gives back the edges OTHER notes
# made to the restored note, including those bound by id whose text half no
# longer matches its title. `#restore` used to find referrers by title only
# (`#resync_referrers!`), so `[[Old::<id>]]` after a rename, and any embed
# of one of the note's lines, came back drawn live with no `links` row --
# empty LINKS OUT, missing BACKLINKS -- until the host's own next write.
#
# Every host here has real block rows: a referrer with a body and no blocks
# trips burl-fb's H2 (plan 280) in `#bind_link_ids!` on this base.
describe Burl::Notes do
  describe "#restore's referrers" do
    it "brings back the edge of a link bound by id whose text no longer matches the title" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Second root note]] here.")
        notes.rename(x.id, "Renamed")
        notes.find(host.id).not_nil!.body.should eq("Host [[Second root note::#{x.stable_id}]] here.")
        notes.links_out(host.id).map(&.id).should eq([x.id])

        captured = notes.find(x.id).not_nil!
        blocks = notes.blocks.of(x.id)
        notes.delete(x.id)
        notes.links_out(host.id).should be_empty

        notes.restore(captured, blocks: blocks)
        notes.links_out(host.id).map(&.id).should eq([x.id])
        notes.backlinks(x.id).map(&.id).should eq([host.id])
      end
    end

    it "brings back the edge of an embed of one of the restored note's lines" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "the cited line")
        line_id = notes.blocks.of(source.id).first.stable_id
        # Renamed so the embed's title half cannot be found by title: the
        # title scan looks for `[[Moved`, and the body says `[[Source`.
        notes.rename(source.id, "Moved")
        host = notes.create(nil, "Host", body: "![[Source::#{line_id}|cited]]")
        notes.links_out(host.id).map(&.id).should eq([source.id])

        captured = notes.find(source.id).not_nil!
        blocks = notes.blocks.of(source.id)
        notes.delete(source.id)
        notes.links_out(host.id).should be_empty

        notes.restore(captured, blocks: blocks)
        notes.links_out(host.id).map(&.id).should eq([source.id])
      end
    end

    # #576's second trigger, in a note that was never deleted: a write that
    # names a line the note no longer holds brings it back wearing its old
    # id (MCP `lines`, or an editor buffer that still has it).
    it "brings back the edge of an embed whose line returns with its old id" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "keep\ncited line")
        keep, cited = notes.blocks.of(source.id)
        host = notes.create(nil, "Host", body: "![[Source::#{cited.stable_id}|c]]")
        # The positive control for the probe: the live embed has its edge.
        notes.links_out(host.id).map(&.id).should eq([source.id])

        notes.set_body_lines(source.id, [{keep.stable_id.as(String?), keep.text}])
        notes.links_out(host.id).should be_empty

        notes.set_body_lines(source.id, [{keep.stable_id.as(String?), keep.text},
                                         {cited.stable_id.as(String?), cited.text}])
        notes.blocks.of(source.id).map(&.stable_id).should contain(cited.stable_id)
        notes.links_out(host.id).map(&.id).should eq([source.id])
      end
    end

    it "brings it back through the merging write too" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "keep\ncited line")
        keep, cited = notes.blocks.of(source.id)
        host = notes.create(nil, "Host", body: "![[Source::#{cited.stable_id}|c]]")
        notes.set_body_lines(source.id, [{keep.stable_id.as(String?), keep.text}])
        notes.links_out(host.id).should be_empty

        base = notes.blocks.of(source.id)
        notes.merge_body_lines(source.id, [{keep.stable_id.as(String?), keep.text},
                                           {cited.stable_id.as(String?), cited.text}],
          base, Burl::Blocks::Side::Theirs)
        notes.links_out(host.id).map(&.id).should eq([source.id])
      end
    end

    # More ids than `Notes::ID_SCAN_TERMS`, so the scan takes its broad
    # `'::'` arm rather than one `instr` per id: both arms have to find it.
    it "brings back an embed's edge when the restored note has many lines" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        body = (1..(Burl::Notes::ID_SCAN_TERMS + 4)).map { |i| "line #{i}" }.join("\n")
        source = notes.create(nil, "Source", body: body)
        cited = notes.blocks.of(source.id).last
        notes.rename(source.id, "Moved")
        host = notes.create(nil, "Host", body: "![[Source::#{cited.stable_id}|c]]")

        captured = notes.find(source.id).not_nil!
        blocks = notes.blocks.of(source.id)
        blocks.size.should be > Burl::Notes::ID_SCAN_TERMS
        notes.delete(source.id)
        notes.restore(captured, blocks: blocks)
        notes.links_out(host.id).map(&.id).should eq([source.id])
      end
    end

    it "still brings back a title-matching link (the path that already worked)" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        x = notes.create(nil, "Second root note")
        host = notes.create(nil, "Host", body: "Host [[Second root note]] here.")
        captured = notes.find(x.id).not_nil!
        blocks = notes.blocks.of(x.id)
        notes.delete(x.id)
        notes.restore(captured, blocks: blocks)
        notes.links_out(host.id).map(&.id).should eq([x.id])
      end
    end
  end
end
