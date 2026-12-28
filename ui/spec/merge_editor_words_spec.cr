require "./spec_helper"
require "../src/burl_ui/*"

# Two copies that changed one word open the three-way editor with home's word
# in the pane Save takes, never a mix of the two (Paul, 2026-12-28: burl asks
# when both changed the same word). Every `mew_` helper is this file's own.
private def mew_resolution(base : String, here : String, there : String) : String
  previous = ENV["BURL_UI_SETTINGS"]?
  got = ""
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      id = notes.create(nil, "List", base, format: "markdown").id
      home.save
      copy_path = File.join(dir, "copy.burl")
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        blocks = Burl::Blocks.new(copy.db)
        blocks.set_text(blocks.of(id).first.stable_id, there)
        copy.save
      ensure
        copy.close
      end
      notes.blocks.set_text(notes.blocks.of(id).first.stable_id, here)
      home.save
      app = Burl::UI::App.new(Burl::Notes.new(home.db), home)
      app.preview_copy!(copy_path)
      app.apply_merge_preview!
      app.open_conflicts!
      app.open_merge_editor!
      got = app.merge_editor.not_nil!.resolution.text
    end
  end
  got
ensure
  previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
end

describe "the three-way editor on two changes to one word" do
  it "starts from home's word" do
    mew_resolution("2 eggs", "12 eggs", "6 eggs").should eq("12 eggs")
  end

  it "still carries the copy's change to another word" do
    mew_resolution("2 eggs today", "12 eggs today", "6 eggs tonight").should eq("12 eggs tonight")
  end
end
