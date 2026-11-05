require "./spec_helper"

# ADR-0055 ruling 5: the preview's count line, in the UI and the CLI alike,
# prints its size as the wireframe drew it, "12 MB" (Paul, 2026-11-04), not
# the footer's "12.0 MB". Under 1 KB it is bytes. Above, the largest unit the
# size reaches, to one decimal under 10 and whole from 10, with a ".0"
# dropped; a size that rounds up to 1024 of a unit reads as 1 of the next.
describe "the count line's size (ADR-0055)" do
  it "prints 12 MB as drawn" do
    Burl::Import.attachment_size(12_i64 * 1024 * 1024).should eq "12 MB"
  end

  it "prints bytes under 1 KB" do
    Burl::Import.attachment_size(0_i64).should eq "0 B"
    Burl::Import.attachment_size(51_i64).should eq "51 B"
    Burl::Import.attachment_size(1023_i64).should eq "1023 B"
  end

  it "prints a whole size in a unit without a decimal" do
    Burl::Import.attachment_size(1024_i64).should eq "1 KB"
    Burl::Import.attachment_size(1024_i64 * 1024).should eq "1 MB"
    Burl::Import.attachment_size(3_i64 * 1024 * 1024 * 1024).should eq "3 GB"
  end

  it "keeps one decimal under 10 and rounds to whole from 10" do
    Burl::Import.attachment_size(1536_i64).should eq "1.5 KB"
    Burl::Import.attachment_size((2.26 * 1024 * 1024).to_i64).should eq "2.3 MB"
    Burl::Import.attachment_size((12.4 * 1024 * 1024).to_i64).should eq "12 MB"
    Burl::Import.attachment_size((12.6 * 1024 * 1024).to_i64).should eq "13 MB"
    Burl::Import.attachment_size((9.97 * 1024).to_i64).should eq "10 KB"
  end

  it "carries a size that rounds to 1024 of a unit into the next" do
    Burl::Import.attachment_size(1024_i64 * 1024 - 1).should eq "1 MB"
  end
end
