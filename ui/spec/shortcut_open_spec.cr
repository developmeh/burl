require "./spec_helper"
require "../src/burl_ui/*"

# #420's click half (plan 285, lane-285b): a shortcut is an attachment
# that records a path on this machine and is never stat'ed on list
# (`Attachment`, ADR-0037). Before lane-285b a click on one whose file is
# gone handed the missing path to the OS opener, and said nothing. Now
# the click looks, launches nothing, and names the path in the footer.
class Burl::UI::App
  getter so_launched = [] of String

  # The OS opener, recorded instead of run.
  private def launch_with_default_handler(path : String) : Nil
    @so_launched << path
  end

  def so_open!(attachment : Burl::Attachment) : Nil
    open_attachment!(attachment)
  end

  def so_status : String?
    link_status_text
  end
end

private def so_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Talks", "")
        yield Burl::UI::App.new(notes, db), Burl::Attachments.new(db.db), note.id, dir
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "opening a shortcut (#420, plan 285, lane-285b)" do
  it "launches nothing for a shortcut whose file is gone, and names the path" do
    so_app do |app, attachments, note_id, dir|
      gone = File.join(dir, "moved-away", "talk.pdf")
      shortcut = attachments.add_shortcut(note_id, gone)
      app.so_open!(shortcut)

      app.so_launched.should be_empty
      app.so_status.to_s.should contain(%(could not open "talk.pdf"))
      app.so_status.to_s.should contain(gone)
    end
  end

  # The presence control: a shortcut whose file is there still opens.
  it "opens a shortcut whose file is there" do
    so_app do |app, attachments, note_id, dir|
      here = File.join(dir, "talk.pdf")
      File.write(here, "%PDF")
      app.so_open!(attachments.add_shortcut(note_id, here))

      app.so_launched.should eq([here])
    end
  end
end
