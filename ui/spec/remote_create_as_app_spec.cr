require "./spec_helper"
require "../src/burl_ui/*"

# The `remote-create-as:<stable id>:<title>:<body>` script step (plan 280,
# PREVIEWGAPS): the render fixture that makes a top-level note under a
# given id, for a fork file that holds a note home has outside it.

private RCA_ID = "0de000000000000000000000000000aa"

private def rca_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Here", body: "one")
        db.save
        yield Burl::UI::App.new(notes, db), notes, db
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the remote-create-as script step (plan 280, PREVIEWGAPS)" do
  it "creates a top-level note under the given id, with the title and the body's lines" do
    rca_app do |app, notes, _|
      app.run_script("remote-create-as:#{RCA_ID}:Held:first\\nsecond")
      made = notes.all.find! { |n| n.title == "Held" }
      made.stable_id.should eq(RCA_ID)
      made.parent_id.should be_nil
      notes.find(made.id).not_nil!.body.should eq("first\nsecond")
    end
  end

  it "leaves the file's rows and its record of them agreeing" do
    rca_app do |app, _, db|
      app.run_script("remote-create-as:#{RCA_ID}:Held:first")
      db.merkle.consistent?.should be_true
    end
  end

  it "raises and writes nothing when the file already holds a note under the id" do
    rca_app do |app, notes, _|
      taken = notes.all.find! { |n| n.title == "Here" }.stable_id
      expect_raises(ArgumentError, "already holds") do
        app.run_script("remote-create-as:#{taken}:Held:first")
      end
      notes.all.map(&.title).should eq(["Here"])
    end
  end

  it "shows the note in the tree" do
    rca_app do |app, _, _|
      app.run_script("remote-create-as:#{RCA_ID}:Held:first")
      app.tree.rows.map(&.note.title).should contain("Held")
    end
  end
end
