require "./spec_helper"

# D7 (ticket #1): `links` rows of kind `ref` are derived from note
# bodies. These are the specs for the derivation staying true as either
# side moves -- the body that writes the link, and the title that
# receives it.
describe Burl::Notes do
  describe "wikilinks" do
    it "writes a link row when a body names an existing note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Storage engine")
        source = notes.create(nil, "Design", body: "as in [[Storage engine]]")

        notes.links_out(source.id).map(&.title).should eq(["Storage engine"])
        notes.backlinks(target.id).map(&.title).should eq(["Design"])
      end
    end

    it "follows the body as it is edited" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        a = notes.create(nil, "A")
        b = notes.create(nil, "B")
        source = notes.create(nil, "Source", body: "[[A]]")
        notes.links_out(source.id).map(&.title).should eq(["A"])

        notes.set_body(source.id, "[[A]] and [[B]]")
        notes.links_out(source.id).map(&.title).should eq(["A", "B"])

        notes.set_body(source.id, "[[B]] only")
        notes.links_out(source.id).map(&.title).should eq(["B"])
        notes.backlinks(a.id).should be_empty
        notes.backlinks(b.id).map(&.title).should eq(["Source"])

        notes.set_body(source.id, "no links at all")
        notes.links_out(source.id).should be_empty
      end
    end

    it "leaves an unchanged link alone rather than rewriting it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Target")
        source = notes.create(nil, "Source", body: "[[Target]]")

        created_at = db.db.scalar("SELECT created_at FROM links WHERE src_id = ?", source.id).as(String)
        # Every body flush calls this; a delete-all/insert-all
        # reconciler would reset `created_at` on each autosave, which is
        # the observable difference between diffing and rewriting.
        notes.set_body(source.id, "[[Target]] with more prose after it")
        db.db.scalar("SELECT created_at FROM links WHERE src_id = ?", source.id).as(String)
          .should eq(created_at)
      end
    end

    it "resolves a link written before its target existed" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # Mention it, then make it -- the order people actually write in.
        source = notes.create(nil, "Source", body: "see [[Ideas]]")
        notes.links_out(source.id).should be_empty

        ideas = notes.create(nil, "Ideas")
        notes.links_out(source.id).map(&.title).should eq(["Ideas"])
        notes.backlinks(ideas.id).map(&.title).should eq(["Source"])
      end
    end

    it "re-resolves both sides of a rename" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Old name")
        source = notes.create(nil, "Source", body: "[[Old name]] and [[New name]]")
        notes.links_out(source.id).map(&.title).should eq(["Old name"])

        notes.rename(target.id, "New name")

        # The text still says both; only one of them names a note now,
        # and it is not the one it was.
        notes.links_out(source.id).map(&.title).should eq(["New name"])
        notes.find(source.id).not_nil!.body.should eq("[[Old name]] and [[New name]]")
      end
    end

    it "matches titles case-insensitively" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Storage Engine")
        source = notes.create(nil, "Source", body: "[[storage engine]]")
        notes.links_out(source.id).map(&.title).should eq(["Storage Engine"])
      end
    end

    it "breaks a duplicate-title tie by lowest id, deterministically" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        first = notes.create(nil, "Notes")
        second = notes.create(nil, "Notes")
        source = notes.create(nil, "Source", body: "[[Notes]]")

        notes.links_out(source.id).map(&.id).should eq([first.id])
        notes.backlinks(second.id).should be_empty
      end
    end

    it "ignores a note linking to itself" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        # schema.sql's CHECK (src_id <> dst_id) would raise out of an
        # autosave; dropping it is what keeps `[[This note]]` an
        # ordinary thing to type.
        note = notes.create(nil, "This note", body: "about [[This note]] itself")
        notes.links_out(note.id).should be_empty
        notes.backlinks(note.id).should be_empty
      end
    end

    it "writes one row for a target named twice" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        target = notes.create(nil, "Target")
        source = notes.create(nil, "Source", body: "[[Target]] ... [[Target|again]]")
        notes.links_out(source.id).map(&.title).should eq(["Target"])
        db.db.scalar("SELECT count(*) FROM links WHERE src_id = ?", source.id).should eq(1)
      end
    end

    it "resolves a labelled link by its target, not its label" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Storage engine")
        notes.create(nil, "the notes on it")
        source = notes.create(nil, "Source", body: "[[Storage engine|the notes on it]]")
        notes.links_out(source.id).map(&.title).should eq(["Storage engine"])
      end
    end

    it "resolves a title containing LIKE wildcards" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        source = notes.create(nil, "Source", body: "[[100% done_now]]")
        notes.create(nil, "100% done_now")
        # `%` and `_` are wildcards in the referrer scan; unescaped,
        # this would either match everything or nothing.
        notes.links_out(source.id).map(&.title).should eq(["100% done_now"])
      end
    end

    it "drops the edges when a note is deleted and rebuilds them on restore" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        hub = notes.create(nil, "Hub", body: "points at [[Spoke]]")
        spoke = notes.create(nil, "Spoke", body: "points back at [[Hub]]")
        notes.links_out(hub.id).map(&.title).should eq(["Spoke"])
        notes.backlinks(hub.id).map(&.title).should eq(["Spoke"])

        captured = notes.find(spoke.id).not_nil!
        notes.delete(spoke.id)
        notes.links_out(hub.id).should be_empty
        notes.backlinks(hub.id).should be_empty

        # Ticket #10: undo restores the row, and both directions of its
        # links come back with it -- the outgoing ones from its own
        # body, the incoming ones from everybody else's.
        notes.restore(captured)
        notes.links_out(hub.id).map(&.title).should eq(["Spoke"])
        notes.backlinks(hub.id).map(&.title).should eq(["Spoke"])
      end
    end
  end
end
