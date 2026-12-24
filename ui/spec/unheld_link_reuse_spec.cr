require "./spec_helper"
require "./support/app_helpers"

# A `burl://note/` link that no window and no recent notebook holds opens one
# empty window. A later such link goes to that window instead of opening
# another (plan 187, slice LINKHOME part 2): the sender asks for it with
# `unheld` after the link, and only that window takes it.

private UL_LINK = "burl://note/0de00000000000000000000000000000"

private def ul_app(path : String? = nil, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    db = Burl::Database.create(File.join(dir, "n.burl"))
    begin
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.open_log = IO::Memory.new
      yield app, db
    ensure
      db.close
    end
  end
ensure
  previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
end

describe "a later link that nothing holds" do
  it "is taken only by the empty window such a link opened" do
    ul_app do |_, db|
      line = "note #{UL_LINK}#{Burl::UI::NoteRef::UNHELD_SUFFIX}"
      Burl::UI::NoteRef.handoff_accepts?(line, db.db).should be_false
      Burl::UI::NoteRef.handoff_accepts?(line, db.db, unheld: true).should be_true
    end
  end

  it "leaves that window taking no other link for a note it does not have" do
    ul_app do |_, db|
      Burl::UI::NoteRef.handoff_accepts?("note #{UL_LINK}", db.db, unheld: true).should be_false
    end
  end

  it "is taken up by the window that takes it, with nothing in its footer" do
    ul_app do |app, _|
      app.follow_handoff_link!(UL_LINK + Burl::UI::NoteRef::UNHELD_SUFFIX).should be_true
      app.link_search.try(&.url).should eq(UL_LINK)
      app.link_notice.should be_nil
    end
  end
end
