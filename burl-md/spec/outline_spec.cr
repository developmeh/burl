require "./spec_helper"

# Epic RECIPES 2 (note 2883), slice 1: what a note holds, as a recipe finds
# it (SPEC 2, *Finding things in a note*).

private def outlined(kind : BurlMd::Thing::Kind, *lines : String) : Array({Int32, Int32, String, Array(String)})
  BurlMd.outline(body(*lines)).select(&.kind.== kind).map { |t| {t.line, t.last, t.text, t.above.map(&.text)} }
end

describe BurlMd::Outline do
  it "gives each heading its words, its mark left off, and the headings it is under, nearest first" do
    outlined(BurlMd::Thing::Kind::Heading, "# Plan", "## Costs {board}", "### Old", "## Log")
      .should eq [{0, 0, "Plan", [] of String}, {1, 1, "Costs", ["Plan"]}, {2, 2, "Old", ["Costs", "Plan"]}, {3, 3, "Log", ["Plan"]}]
  end

  it "finds nothing inside a code fence but the block itself" do
    lines = {"# Plan", "```sh", "# not a heading", "ls", "```", "after"}
    outlined(BurlMd::Thing::Kind::Code, *lines).should eq [{1, 4, "# not a heading\nls", ["Plan"]}]
    outlined(BurlMd::Thing::Kind::Heading, *lines).size.should eq 1
    outlined(BurlMd::Thing::Kind::Line, *lines).map(&.[2]).should eq ["# Plan", "after"]
    BurlMd.outline(body(*lines)).find!(&.kind.code?).language.should eq "sh"
  end

  it "gives a table its lines, and a heading's own line is not under it" do
    lines = {"## Costs", "| a |", "|---|", "| 1 |", "", "end"}
    outlined(BurlMd::Thing::Kind::Table, *lines).should eq [{1, 3, "", ["Costs"]}]
    outlined(BurlMd::Thing::Kind::Line, *lines).first.should eq({0, 0, "## Costs", [] of String})
  end

  # Predicted: the block has no language, and ends at its last line that is
  # not blank; a heading written in it is not one (note 2877).
  it "reads an indented block as a code block with no language" do
    lines = {"a", "", "    ls", "", "    # not a heading", "", "", "end"}
    outlined(BurlMd::Thing::Kind::Code, *lines).should eq [{2, 4, "ls\n\n# not a heading", [] of String}]
    outlined(BurlMd::Thing::Kind::Line, *lines).map(&.[2]).should eq ["a", "end"]
    BurlMd.outline(body(*lines)).find!(&.kind.code?).language.should eq ""
  end
end
