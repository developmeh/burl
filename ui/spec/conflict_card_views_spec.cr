require "./spec_helper"

# Plan 2052 S2b: the conflict card is laid out by two views, the source
# editor (as `BodyRows` slots) and the reading view (as rows the producer
# emits). Both build it with `App#conflict_card_lines`, and two render
# scenarios photograph the same long card from each view and assert its
# rows word for word. This holds those two `.rules` files to the same rows,
# so neither view's assertions can be re-recorded away from the other's.
private def conflict_card_rows(name : String) : Array(String)
  path = File.join(__DIR__, "render", "expect", "#{name}.rules")
  File.read_lines(path).select(&.starts_with?("write_conflict_card_row "))
end

describe "the conflict card in both views" do
  it "asserts the same rows, word for word, from the editor and the reading view" do
    editing = conflict_card_rows("write-conflict-card-long")
    reading = conflict_card_rows("write-conflict-card-long-reading")
    editing.size.should be > 3
    reading.should eq editing
  end
end
