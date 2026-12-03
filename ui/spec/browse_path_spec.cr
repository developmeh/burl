require "./spec_helper"
require "../src/burl_ui/*"

# #248, plan 1607: a directory line too wide for the panel loses its
# leading folders, never the one you are in. One pixel per character, so
# the widths here are the string lengths.
describe Burl::UI::BrowsePath do
  measure = ->(s : String) { s.size }

  it "leaves a path that fits as it is" do
    Burl::UI::BrowsePath.fit("~/notes/work", 12, &measure).should eq("~/notes/work")
  end

  it "drops whole leading folders behind an ellipsis" do
    path = "~/projects/burl-site/drafts/2026/november/work"
    Burl::UI::BrowsePath.fit(path, 36, &measure).should eq(".../drafts/2026/november/work")
    Burl::UI::BrowsePath.fit(path, 29, &measure).should eq(".../drafts/2026/november/work")
    Burl::UI::BrowsePath.fit(path, 28, &measure).should eq(".../2026/november/work")
  end

  it "keeps the end of a last folder that is wider than the room" do
    Burl::UI::BrowsePath.fit("~/a/extraordinarily-long-folder", 12, &measure).should eq("...ng-folder")
  end

  # With less room than an ellipsis and one character, the line is still
  # one character of the folder you are in, wider than the room, rather
  # than an ellipsis naming nothing.
  it "keeps the last character of the folder when even that does not fit" do
    Burl::UI::BrowsePath.fit("~/a/folder", 2, &measure).should eq("...r")
  end
end
