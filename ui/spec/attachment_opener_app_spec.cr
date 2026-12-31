require "./spec_helper"
require "./support/app_helpers"

# An attachment the desktop's opener could not be started for says so in the
# footer, in `#open_serve_url!`'s words. Helpers are prefixed `ao_`.

class Burl::UI::App
  def ao_open!(id : Int64) : String?
    @tree.select_item(id)
    open_attachment!(@notes.attachments.list(id).first)
    @link_status
  end
end

describe "opening an attachment" do
  it "says it could not open when the opener will not start" do
    Burl::UI::Platform.launcher = ->(_command : String, _args : Array(String)) do
      raise File::NotFoundError.new("no opener", file: "xdg-open")
    end
    tmpdir = ENV["TMPDIR"]?
    begin
      with_test_dir do |dir|
        # The open extracts a copy under the temp dir and leaves it there.
        ENV["TMPDIR"] = dir
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          note = notes.create(nil, "Host", "text")
          notes.attachments.add(note.id, "map.txt", "hi".to_slice)
          db.save
          app = Burl::UI::App.new(notes, db).spec_without_queue!
          app.ao_open!(note.id).should eq(%(could not open "map.txt"))
        end
      end
    ensure
      tmpdir ? (ENV["TMPDIR"] = tmpdir) : ENV.delete("TMPDIR")
      Burl::UI::Platform.reset_launcher
    end
  end
end
