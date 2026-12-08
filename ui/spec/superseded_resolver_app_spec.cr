require "./spec_helper"
require "../src/burl_ui/*"

# Plan 280, MR-PANE (note 1068; Paul, REVIEW 2332 Q1): a copy that arrives
# again while its proposal is open closes the earlier arrival and keeps its
# waiting rows, for a read-only view the proposal pane will draw. Until the
# pane lands, today's resolver must show exactly what it showed before:
# the newer arrival's rows, and none of the closed one's. Helpers are
# prefixed `ssr_`, since every ui spec shares one binary.

class Burl::UI::App
  def ssr_conflicts : Array(Burl::Conflicts::Pending)
    @conflicts
  end
end

private def ssr_set(db : Burl::Database, title : String, index : Int32, text : String) : Nil
  note = Burl::Notes.new(db.db).all.find! { |n| n.title == title }
  Burl::Blocks.new(db.db).set_text(Burl::Blocks.new(db.db).of(note.id)[index].stable_id, text)
end

private def ssr_on_copy(path : String, &)
  copy = Burl::Database.open(path)
  begin
    yield copy
    copy.save
  ensure
    copy.close
  end
end

describe "Today's resolver after a copy arrives again (MR-PANE, 2332 Q1)" do
  it "lists only the newer arrival's rows, never the closed arrival's" do
    with_test_dir do |dir|
      with_test_db do |home|
        Burl::Notes.new(home.db).create(nil, "Alpha", body: "one\ntwo\nthree")
        home.save
        copy_path = File.join(dir, "copy.burl")
        home.publish_copy_to(copy_path)
        ssr_on_copy(copy_path) do |copy|
          ssr_set(copy, "Alpha", 0, "one, the copy's")
          ssr_set(copy, "Alpha", 2, "three, the copy's")
        end
        ssr_set(home, "Alpha", 0, "one, home's")
        ssr_set(home, "Alpha", 2, "three, home's")
        first = home.import_from!(copy_path).import_id.not_nil!
        ssr_on_copy(copy_path) { |copy| ssr_set(copy, "Alpha", 2, "three, the copy's again") }
        second = home.import_from!(copy_path).import_id.not_nil!
        # The fixture fired: the first arrival is closed with two rows kept.
        Burl::Conflicts.closed(home, first).size.should eq(2)

        app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
        app.open_conflicts!
        app.ssr_conflicts.map(&.import_id).uniq.should eq([second])
        app.ssr_conflicts.map(&.theirs_text).sort.should eq(["one, the copy's", "three, the copy's again"])
        home.pending_conflict_count.should eq(2)
      end
    end
  end
end
