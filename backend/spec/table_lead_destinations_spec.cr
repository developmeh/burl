require "./spec_helper"

# TABLE-POSITIONS: a rename rewrites the destinations in text directly
# above a table, and the code reader finds the code spans there.

private TL_UNDER = "\n| a |\n| - |\n| 1 |"

private def tl_rename(body : String) : Burl::AttachmentDestinations::Rewrite
  files = [Burl::Attachment.new(Burl::Attachment::Kind::Sqlar, 1_i64, "shot.png", nil, nil, "")]
  Burl::AttachmentDestinations.rewrite(body, files, files.first, "beach.png")
end

private def tl_code(source : String) : Array(String)
  Burl::MarkdownCode.ranges(source).map { |(a, b)| source[a...b] }
end

describe "text directly above a table" do
  {
    "a picture on its only line"   => "See ![s](shot.png):",
    "a link on its only line"      => "[s](shot.png)",
    "a picture on its second line" => "intro\nsee ![s](shot.png)",
    "two, on two lines"            => "[one](shot.png) here\nand ![two](shot.png)",
  }.each do |what, lead|
    it "is rewritten by a rename: #{what}" do
      r = tl_rename(lead + TL_UNDER)
      r.missed.should be_empty
      r.body.should eq(lead.gsub("](shot.png)", "](beach.png)") + TL_UNDER)
    end
  end

  it "has its code spans found on its only line" do
    tl_code("write `[[x]]` to link" + TL_UNDER).should eq(["[[x]]"])
  end

  it "has its code spans found on later lines" do
    tl_code("a first line of words\nthen `[[x]]`" + TL_UNDER).should eq(["[[x]]"])
  end
end
