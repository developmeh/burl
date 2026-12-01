require "./spec_helper"
require "../src/burl_ui/*"

# REVIEW 1989, I1: compaction drops identity rows that verify against
# nothing, checking a signature per row. burl-ui's autosave compacts on the
# UI thread, so under Product's "Slow is fine; blocking is not" it skips
# that prune (burl-coordinator, 2026-11-30), and burl-ui's compaction on
# close, after the window has gone, runs it. The close is the positive
# control: the same junk row, the same app, and there it goes.

class Burl::UI::App
  def spec_prune_autosave! : Nil
    save_or_compact!
  end
end

# A key under a fingerprint it does not hash to: junk to the prune.
private def prune_plant_junk_key!(db : Burl::Database) : Nil
  db.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES ('SHA256:made-up', ?, 'junk', 'root')",
    Random::Secure.random_bytes(32))
end

private def prune_junk_keys(db : Burl::Database) : Int64
  db.db.scalar("SELECT count(*) FROM identity_keys WHERE fingerprint = 'SHA256:made-up'").as(Int64)
end

# Two megabytes on the freelist, which makes the autosave's gate say
# compact (`Database#needs_compaction?`, walk: false).
private def prune_bloat!(db : Burl::Database) : Nil
  db.db.exec("CREATE TABLE spec_bloat (b BLOB)")
  db.db.exec("INSERT INTO spec_bloat VALUES (zeroblob(2097152))")
  db.db.exec("DROP TABLE spec_bloat")
  db.save
end

describe "burl-ui's autosave compaction and the identity prune (I1)" do
  it "keeps a junk identity row through an autosave compaction, and drops it on close" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      path = File.join(dir, "prune.burl")
      db = Burl::Database.create(path)
      begin
        notes = Burl::Notes.new(db.db)
        app = Burl::UI::App.new(notes, db)
        notes.create(nil, "a note", "a body")
        prune_plant_junk_key!(db)
        prune_bloat!(db)
        db.needs_compaction?(walk: false).should be_true

        app.spec_prune_autosave!

        # It compacted: the freelist is gone. The junk key is not.
        db.db.scalar("PRAGMA freelist_count").as(Int64).should eq(0)
        prune_junk_keys(db).should eq(1)

        prune_bloat!(db)
        app.close_database!
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
      reopened = Burl::Database.open(path)
      begin
        prune_junk_keys(reopened).should eq(0)
      ensure
        reopened.close
      end
    end
  end
end
