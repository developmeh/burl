require "./spec_helper"
require "./support/app_helpers"

# The empty window a link nothing held opened looks for the computer that
# serves its notebook (plan 187, slice LINKHOME part 4).

private LS_NOTE = "burl://note/0de00000000000000000000000000000"

private def ls_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.open_log = IO::Memory.new
      asked = Channel(String).new(4)
      app.notebook_look = ->(hint : String) do
        asked.send(hint)
        Burl::Discovery::NotebookLook::Found.new(true, [] of Burl::Discovery::NotebookLook::Computer)
      end
      yield app, asked
    ensure
      db.close
    end
  end
ensure
  previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
end

describe "a copy fetched for a link" do
  it "is kept when the file's own id begins with the link's eight, and deleted when it does not" do
    with_test_dir do |dir|
      path = File.join(dir, "pulled.burl")
      db = Burl::Database.create(path)
      id = Burl::Identity::Link.notebook_of(db.db).not_nil!
      db.close
      Burl::UI::App.hold_to_hint!(path, nil)
      Burl::UI::App.hold_to_hint!(path, id[0, 8])
      File.exists?(path).should be_true
      other = id.starts_with?("0") ? "11111111" : "00000000"
      expect_raises(Burl::Serve::Client::OtherNotebook) { Burl::UI::App.hold_to_hint!(path, other) }
      File.exists?(path).should be_false
    end
  end
end

describe "the look from a window a link opened" do
  it "asks for the eight characters the link carries" do
    ls_app do |app, asked|
      app.arrive_unheld_note_link!("#{LS_NOTE}0a1b2c3d")
      select
      when hint = asked.receive
        hint.should eq("0a1b2c3d")
      when timeout(5.seconds)
        fail "nothing was asked"
      end
    end
  end

  it "asks nothing for a link that carries none" do
    ls_app do |app, asked|
      app.arrive_unheld_note_link!(LS_NOTE)
      select
      when asked.receive
        fail "a link with no eight characters was looked for"
      when timeout(200.milliseconds)
      end
    end
  end

  it "holds no pull to the link's notebook until Get notebook is pressed" do
    ls_app do |app, _|
      app.arrive_unheld_note_link!("#{LS_NOTE}0a1b2c3d")
      app.pin_link_found!("one")
      app.link_pull_hint_for("http://192.0.2.14:8080").should be_nil
    end
  end
end
