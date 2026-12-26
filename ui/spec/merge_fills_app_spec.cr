require "./spec_helper"
require "../src/burl_ui/*"

# A merge in the window takes the bytes a copy carries for a record this
# notebook holds empty, though the copy changes no note. The window asks the
# preview first and merges nothing when that says there is nothing to do.
# Helpers are prefixed, since every ui spec shares one binary.
class Burl::UI::App
  def mf_action!(name : String) : Nil
    @actions[name].call
  end
end

private MF_APP_BYTES = "bytes only the copy still has".to_slice

describe "a merge in the window of a copy that only holds more bytes" do
  it "shows the preview, and applying it fills the empty record" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      with_test_db do |home|
        note = Burl::Notes.new(home.db).create(nil, "Files", body: "f")
        attachments = Burl::Attachments.new(home.db)
        attachments.add_chunked(note.id, "a.txt", MF_APP_BYTES)
        home.save
        copy = File.join(dir, "copy.burl")
        home.publish_copy_to(copy)
        home.db.exec "DELETE FROM file_chunks"
        home.db.exec "UPDATE files SET size_stored = 0"
        app = Burl::UI::App.new(Burl::Notes.new(home.db), home)

        app.mf_action!("import-copy")
        app.preview_copy!(copy)
        app.apply_merge_preview!

        File.delete(copy)
        attachments.open_bytes(attachments.list(note.id).first).should eq(MF_APP_BYTES)
      end
    end
  ensure
    previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
  end
end
