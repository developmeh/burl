require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# WLOG-9 (plan 2320, ADR-0070 section 4): a newer window open on a
# notebook picks up what an older window keeps in the write log while both
# are open, when it sees the other process's commit, and shows it.

class Burl::UI::App
  # The body as the window shows it, for this spec alone.
  def wla_body_shown : String
    @body_editor.text
  end
end

private def wla_app(db : Burl::Database, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.action_failure_io = IO::Memory.new
      yield app
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the write log replayed by an open window (WLOG-9)" do
  it "applies an older window's kept save when it sees that commit, and shows it" do
    with_test_dir do |dir|
      path = File.join(dir, "live.burl")
      seed = Burl::Database.create(path)
      note = Burl::Notes.new(seed.db).create(nil, "Alpha", body: "one\ntwo")
      seed.save
      seed.close
      db = Burl::Database.open(path)
      begin
        wla_app(db) do |app|
          app.spec_select!(note.id)
          blocks = Burl::Blocks.new(db.db).of(note.id)
          DB.open("sqlite3://#{URI.encode_path(path)}") do |raw|
            raw.exec "INSERT INTO write_log (at, note, kind, base, change, writer) VALUES (?, ?, 'save', ?, ?, 'older')",
              "2026-12-08T09:00:00.000Z", note.stable_id, Burl::WriteLog.base_of(blocks),
              [{blocks[0].stable_id.as(String?), "ONE"}, {blocks[1].stable_id.as(String?), "two"}].to_json
          end
          app.spec_detect_external_change!
          Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("ONE\ntwo")
          db.db.scalar("SELECT COUNT(*) FROM write_log").as(Int64).should eq(0)
          app.wla_body_shown.should eq("ONE\ntwo")
        end
      ensure
        db.close
      end
    end
  end

  # Plan 2623 (burl-coordinator, 2026-12-21): a kept move under a note
  # since put under the moved one raised out of the replay and ended the
  # window. Now the move is not made, the entry leaves the log, and the
  # window carries on, saying nothing yet (REVIEW 2781 item 2).
  it "does not make an older window's kept move that would be a cycle, and carries on" do
    with_test_dir do |dir|
      path = File.join(dir, "cycle.burl")
      seed = Burl::Database.create(path)
      seeded = Burl::Notes.new(seed.db)
      folder = seeded.create(nil, "Folder", body: "a folder")
      inner = seeded.create(folder.id, "Inner", body: "inside")
      seed.save
      seed.close
      db = Burl::Database.open(path)
      begin
        wla_app(db) do |app|
          DB.open("sqlite3://#{URI.encode_path(path)}") do |raw|
            raw.exec "INSERT INTO write_log (at, note, kind, base, change, from_parent, from_sort_key, writer) " \
                     "VALUES (?, ?, 'move', NULL, ?, NULL, ?, 'older')",
              "2026-12-21T09:00:00.000Z", folder.stable_id,
              Burl::WriteLog::Placed.new(inner.stable_id, "zz").to_json, folder.sort_key
          end
          app.spec_detect_external_change!
          notes = Burl::Notes.new(db.db)
          notes.find(folder.id).not_nil!.parent_id.should be_nil
          notes.find(inner.id).not_nil!.parent_id.should eq(folder.id)
          db.db.scalar("SELECT COUNT(*) FROM write_log").as(Int64).should eq(0)
        end
      ensure
        db.close
      end
    end
  end
end
