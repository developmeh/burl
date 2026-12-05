require "./spec_helper"

private def hs_temp_path(&)
  path = File.tempname("burl-ui-history-settings-spec", ".json")
  begin
    yield path
  ensure
    lock = File.join(File.dirname(path), ".#{File.basename(path)}.lock")
    {path, lock}.each { |f| File.delete(f) if File.exists?(f) }
  end
end

# The history panel's two remembered choices (plan 285 HV2, REVIEW 2138
# items 1 and 4): which side the CONTEXT column shows, and whether
# HISTORY lists the notes under the selected one.
describe "Burl::UI::Settings, the history panel's choices" do
  it "defaults to the CONTEXT side with the notes under it, as a file without the keys loads" do
    hs_temp_path do |path|
      File.write(path, %({"window_width":800,"window_height":450}))
      settings = Burl::UI::Settings.load(path)
      settings.context_side.should eq("context")
      settings.history_with_children.should be_true
    end
  end

  it "keeps the HISTORY side and the switch turned off across a save" do
    hs_temp_path do |path|
      File.write(path, %({}))
      settings = Burl::UI::Settings.load(path)
      settings.set_context_side!("history")
      settings.history_with_children = false
      settings.save(path)

      reloaded = Burl::UI::Settings.load(path)
      reloaded.context_side.should eq("history")
      reloaded.history_with_children.should be_false
    end
  end

  it "reads any other side a hand-edited file names as CONTEXT" do
    hs_temp_path do |path|
      File.write(path, %({"context_side":"sideways"}))
      Burl::UI::Settings.load(path).context_side.should eq("context")
    end
  end
end
