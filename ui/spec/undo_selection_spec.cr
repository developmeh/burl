require "./spec_helper"
require "../src/burl_ui/*"
require "./support/app_helpers"

# Plan 285, ruled by Paul (2026-10-14, relayed by the coordinator):
# after create, Esc and undo, the tree's selection returns to the row it
# was on before the create. Before lane-busy2 it stayed at its index,
# which after the undo is the next note down, so a Delete straight after
# the undo deleted a note the person never touched.
class Burl::UI::App
  def us_selected : Int64?
    @tree.selected_row.try(&.item.id)
  end
end

private def us_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        yield db, Burl::Notes.new(db.db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "undoing a create (plan 285, Paul 2026-10-14)" do
  {"create-sibling", "create-child"}.each do |verb|
    it "#{verb}, Esc, undo: the selection is back on the row it was on, and Delete deletes that note" do
      us_app do |db, notes|
        a = notes.create(nil, "A", "")
        b = notes.create(nil, "B", "")
        c = notes.create(nil, "C", "")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.spec_select!(b.id)

        app.spec_step(verb)
        created = app.us_selected
        # The fixture fired: the create moved the selection to a new note.
        created.should_not be_nil
        [a.id, b.id, c.id].should_not contain(created)
        app.spec_step("escape")
        app.spec_step("undo")
        notes.find(created.not_nil!).should be_nil

        app.us_selected.should eq(b.id)
        app.spec_step("delete")
        Burl::Deleted.deleted?(notes, b.id).should be_true
        notes.find(a.id).should_not be_nil
        notes.find(c.id).should_not be_nil
      end
    end
  end
end
