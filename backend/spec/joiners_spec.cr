require "./spec_helper"

# REVIEW JOINERS (Paul, 2026-12-24, option A): U+200C and U+200D are kept
# only where they change the writing, between emoji, inside a joining
# script or after a virama (RFC 5892 appendix A for the last two), and
# dropped everywhere else as before. Matching is exact.

private ZWNJ = "\u200C"
private ZWJ  = "\u200D"

private def with_notes(&)
  with_test_db { |db| yield Burl::Notes.new(db.db) }
end

private KEPT = {
  "a family emoji"                      => "\u{1F468}#{ZWJ}\u{1F469}#{ZWJ}\u{1F467}",
  "a skin tone before the joiner"       => "\u{1F469}\u{1F3FD}#{ZWJ}\u{1F4BB}",
  "a variation selector before it"      => "\u{1F3F3}\uFE0F#{ZWJ}\u{1F308}",
  "a gender sign after it"              => "\u{1F3C3}#{ZWJ}\u2640\uFE0F",
  "a Persian word"                      => "\u0645\u06CC#{ZWNJ}\u062E\u0648\u0627\u0647\u0645",
  "a mark between the letter and it"    => "\u0628\u064E#{ZWNJ}\u0647\u0627",
  "after a Devanagari virama, joiner"   => "\u0915\u094D#{ZWJ}\u0937",
  "after a Devanagari virama, non-join" => "\u0915\u094D#{ZWNJ}\u0937",
  "after the Sinhala al-lakuna"         => "\u0DC1\u0DCA#{ZWJ}\u0DBB\u0DD3",
  "after a virama at the end of a word" => "\u0915\u094D#{ZWJ}",
}

private DROPPED = {
  "between Latin letters"                => {"In#{ZWNJ}voice", "Invoice"},
  "a joiner between Latin letters"       => {"In#{ZWJ}voice", "Invoice"},
  "at the start"                         => {"#{ZWJ}Invoice", "Invoice"},
  "at the end"                           => {"Invoice#{ZWNJ}", "Invoice"},
  "after an emoji with none following"   => {"\u{1F468}#{ZWJ} x", "\u{1F468} x"},
  "a non-joiner between emoji"           => {"\u{1F468}#{ZWNJ}\u{1F469}", "\u{1F468}\u{1F469}"},
  "after a letter that joins no further" => {"\u062F#{ZWNJ}\u0628", "\u062F\u0628"},
  "a joiner in Arabic without a virama"  => {"\u0647#{ZWJ} x", "\u0647 x"},
  "two in a row"                         => {"\u0645\u06CC#{ZWNJ}#{ZWNJ}\u062E", "\u0645\u06CC#{ZWNJ}\u062E"},
}

describe Burl::Joiners do
  KEPT.each do |what, text|
    it "keeps #{what}" do
      Burl::Joiners.tidy(text).should eq text
    end
  end

  DROPPED.each do |what, (text, tidy)|
    it "drops #{what}" do
      Burl::Joiners.tidy(text).should eq tidy
    end
  end

  it "gives the same text when asked again" do
    DROPPED.values.each do |(text, _)|
      once = Burl::Joiners.tidy(text)
      Burl::Joiners.tidy(once).should eq once
    end
  end
end

describe "joiners in names (REVIEW JOINERS)" do
  it "stores a title with the joiners that do something, and matches it exactly" do
    with_notes do |notes|
      title = "\u{1F468}#{ZWJ}\u{1F469} In#{ZWNJ}voice"
      note = notes.create(nil, title)
      note.title.should eq "\u{1F468}#{ZWJ}\u{1F469} Invoice"
      Burl::Notes.fold_title(note.title).should eq note.title
    end
  end

  it "drops the other invisible characters as before" do
    Burl::Notes.fold_title("a\u200Bb\u200Ec\u202Ed\uFEFFe").should eq "abcde"
  end

  it "takes an attachment name with them, and refuses a stray one as before" do
    Burl::Attachments.check_new_filename!("\u{1F468}#{ZWJ}\u{1F469}.png")
    Burl::Attachments.check_new_filename!("\u0645\u06CC#{ZWNJ}\u062E.txt")
    expect_raises(Burl::Attachments::Refused) { Burl::Attachments.check_new_filename!("in#{ZWNJ}voice.txt") }
  end

  it "keeps them in an exported file name" do
    family = "\u{1F468}#{ZWJ}\u{1F469}"
    Burl::HtmlExport.clean_file_name("#{family} In#{ZWNJ}voice.png").should eq "#{family} Invoice.png"
    with_notes do |notes|
      note = notes.create(nil, "#{family} trip")
      Burl::HtmlExport.filename_for(note).should eq "#{note.id}-#{family} trip.html"
    end
  end

  it "keeps them in a person's name" do
    name = "\u0645\u06CC#{ZWNJ}\u062E \u{1F468}#{ZWJ}\u{1F469}"
    Burl::Identity::Link.display_name(name).should eq name
    Burl::Identity::Link.display_name("Sam#{ZWJ}uel").should eq "Samuel"
  end
end
