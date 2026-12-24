require "./spec_helper"
require "../src/burl/discovery"

# The name a row shows for a computer. The same cases are in
# android/test/NotebooksTest.kt: the phone lists what the desk lists.

private FLAG     = "\u{1F3F4}"
private SCOTLAND = "#{FLAG}\u{E0067}\u{E0062}\u{E0073}\u{E0063}\u{E0074}\u{E007F}"

# {stated, shown}
private SHOWN = [
  {"\u{1F468}\u200D\u{1F469}\u200D\u{1F467} on mac", "\u{1F468}\u200D\u{1F469}\u200D\u{1F467} on mac"},
  {"\u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645 on mac", "\u0645\u06CC\u200C\u062E\u0648\u0627\u0647\u0645 on mac"},
  {"#{SCOTLAND} on mac", "#{SCOTLAND} on mac"},
  {"#{FLAG}\u{E0068}\u{E0069}\u{E007F} on mac", "#{FLAG} on mac"},
  {"a\u{E0068}\u{E0069}b on mac", "ab on mac"},
  {"no\u202Etes on mac", "notes on mac"},
  {"\u2067notes\u2069 on mac", "notes on mac"},
  {"notes\u200F on mac", "notes on mac"},
  {"no\u200Btes on mac", "notes on mac"},
  {"field\u2028notes on mac", "field notes on mac"},
  {"\u200B notes on mac ", "notes on mac"},
  # A private-use character is somebody's logo, not a hidden one.
  {"\uF8FF notes on mac", "\uF8FF notes on mac"},
  # Nothing left to show: the service's own name.
  {"", "notes on mac (ab12)"},
  {"\u200B\u2029 ", "notes on mac (ab12)"},
]

private def shown(stated : String, instance = "notes on mac (ab12)") : String
  Burl::Discovery::Advert.new(instance, "mac.local", 7373_u16,
    display_name: stated).display_name
end

describe "the name shown for a computer" do
  it "leaves out what cannot be seen, and keeps joined names whole" do
    SHOWN.each { |stated, want| shown(stated).should eq(want) }
  end

  it "says (no name) when neither name has anything to show" do
    shown("\u200B", "\u200E").should eq("(no name)")
  end

  it "refuses a control character and a byte that was not text" do
    ["a\nb", "a\uFFFDb"].each do |stated|
      expect_raises(Burl::Discovery::Refused) { shown(stated) }
    end
  end

  it "advertises a notebook whatever its title holds" do
    advert = Burl::Discovery::Advert.serving("no\u200Btes\u2028\uFFFD", "mac",
      "SHA256:" + "a" * 43, 7373_u16, "192.168.1.5")
    advert.display_name.should eq("notes  on mac")
    advert.instance.should start_with("notes  on mac (")
  end
end
