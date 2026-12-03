require "./spec_helper"
require "../src/burl_ui/external_links"

private def urls(text : String) : Array(String)
  Burl::UI::ExternalLinks.extract(text).map(&.url)
end

# The source view's URL scanner (ticket #156) -- `Burl::WikiLinks`'
# opposite number for the half of the body that cmark never sees.
describe Burl::UI::ExternalLinks do
  describe ".extract" do
    it "finds a bare URL and reports its character offsets" do
      refs = Burl::UI::ExternalLinks.extract("see https://example.com/a now")
      refs.size.should eq 1
      refs[0].url.should eq "https://example.com/a"
      refs[0].start.should eq 4
      refs[0].end_index.should eq 25
      "see https://example.com/a now"[refs[0].start...refs[0].end_index]
        .should eq "https://example.com/a"
    end

    it "finds both schemes, and several on one line" do
      urls("http://a.test and https://b.test").should eq ["http://a.test", "https://b.test"]
    end

    it "matches a scheme in any case, as Platform.openable_url? accepts one" do
      urls("HTTPS://EXAMPLE.COM/x").should eq ["HTTPS://EXAMPLE.COM/x"]
    end

    # Offsets are in *characters*, because that is what a caret position
    # and a click offset are -- `TextEditor` counts characters and a
    # byte offset would put the run a few columns off on any line with a
    # non-ASCII glyph before it.
    it "counts in characters, not bytes" do
      refs = Burl::UI::ExternalLinks.extract("café https://x.test")
      refs[0].start.should eq 5
      refs[0].url.should eq "https://x.test"
    end

    # Without this, `mailto:http://x` scans as a link -- taking a scheme
    # burl refuses and finding an allowed one inside it.
    it "requires the scheme to start a word" do
      urls("xhttps://nope.test").should be_empty
      urls("mailto:http://x.test").should be_empty
      urls("a.https://x.test").should be_empty
    end

    # `+` and `-` spell scheme names (RFC 3986 §3.1), so an allowed scheme
    # at the tail of `svn+https` or `x-http` is inside a scheme burl
    # refuses, not the start of one (RESULTS 2083, external_links.cr:206).
    it "finds no allowed scheme at the end of a longer one spelled with + or -" do
      urls("svn+https://x.test").should be_empty
      urls("x-http://y.test").should be_empty
    end

    it "accepts a URL after punctuation that legitimately precedes one" do
      urls("(https://a.test)").should eq ["https://a.test"]
      urls("<https://b.test>").should eq ["https://b.test"]
      urls("\"https://c.test\"").should eq ["https://c.test"]
      urls("[t](https://d.test)").should eq ["https://d.test"]
    end

    it "is not a link with no host after the scheme" do
      urls("https://").should be_empty
      urls("see http:// here").should be_empty
    end

    it "stops at whitespace, which is what makes a URL a per-line question" do
      urls("https://a.test and more").should eq ["https://a.test"]
      urls("https://a.test\thttps://b.test").should eq ["https://a.test", "https://b.test"]
    end

    it "stops at the closing angle bracket of a markdown autolink" do
      urls("see <https://a.test/x> ok").should eq ["https://a.test/x"]
    end

    describe "trailing punctuation" do
      it "leaves sentence punctuation out of the address" do
        urls("go to https://a.test.").should eq ["https://a.test"]
        urls("https://a.test, then").should eq ["https://a.test"]
        urls("really? https://a.test!").should eq ["https://a.test"]
      end

      # The case that makes bracket *counting* necessary rather than a
      # blanket trim: a Wikipedia URL really does end in a paren.
      it "keeps a balanced pair that was opened inside the URL" do
        urls("https://en.wikipedia.org/wiki/Rust_(video_game)")
          .should eq ["https://en.wikipedia.org/wiki/Rust_(video_game)"]
        urls("(see https://en.wikipedia.org/wiki/Rust_(video_game))")
          .should eq ["https://en.wikipedia.org/wiki/Rust_(video_game)"]
      end

      it "drops a closing bracket that was never opened inside the URL" do
        urls("[t](https://d.test/a)").should eq ["https://d.test/a"]
        urls("see [https://e.test]").should eq ["https://e.test"]
      end
    end
  end

  # The half-open/inclusive split, which is the same one
  # `WikiLinks::Ref#covers?` documents: a click is asked whether it
  # landed *on* characters, a caret whether it is *at* the run --
  # including immediately after its last character, where every editor
  # still considers the caret to be on the word.
  describe ".on and .at" do
    text = "see https://a.test now"
    # "see " is 0..3, the URL is 4...18, " now" follows.

    it "resolves a click inside the run" do
      Burl::UI::ExternalLinks.on(text, 4).try(&.url).should eq "https://a.test"
      Burl::UI::ExternalLinks.on(text, 17).try(&.url).should eq "https://a.test"
    end

    it "does not resolve a click one past the run" do
      Burl::UI::ExternalLinks.on(text, 18).should be_nil
      Burl::UI::ExternalLinks.on(text, 3).should be_nil
    end

    it "resolves a caret sitting immediately after the run" do
      Burl::UI::ExternalLinks.at(text, 18).try(&.url).should eq "https://a.test"
      Burl::UI::ExternalLinks.at(text, 19).should be_nil
    end
  end

  # Nothing this scanner returns can be refused by
  # `Platform.openable_url?`, because it only ever looks for the two
  # schemes that method allows. The allowlist still lives there and is
  # still what the opener asks -- cmark is the *other* producer, and it
  # will hand back a `javascript:` destination all day.
  # #520: what the reading view splits a cmark text node by.
  describe ".reading_view_refs" do
    it "finds a bare burl:// address and a wikilink, in order" do
      refs = Burl::UI::ExternalLinks.reading_view_refs("see burl://note/0de00000000000000000000000000002 then [[Getting started]]")
      refs.map { |r| r.is_a?(Burl::UI::ExternalLinks::Ref) ? r.url : "wiki" }
        .should eq(["burl://note/0de00000000000000000000000000002", "wiki"])
    end

    # cmark already made http(s) a link node; finding it here too would be
    # a second producer for one run in one view.
    it "leaves http and https to cmark" do
      Burl::UI::ExternalLinks.reading_view_refs("see https://example.com and http://x.test").should be_empty
    end

    it "gives a URL inside a wikilink to the wikilink" do
      refs = Burl::UI::ExternalLinks.reading_view_refs("[[see burl://note/x]]")
      refs.size.should eq(1)
      refs.first.should be_a(Burl::WikiLinks::Ref)
    end
  end

  describe "the allowlist" do
    it "does not find a scheme burl would refuse" do
      urls("file:///etc/passwd").should be_empty
      urls("javascript:alert(1)").should be_empty
      urls("data:text/html,x").should be_empty
    end

    it "only ever produces URLs the platform seam will open" do
      [
        "https://example.com/a?b=c#d",
        "see http://x.test, and (https://y.test/z_(1)) too",
        "<https://q.test>",
      ].each do |line|
        Burl::UI::ExternalLinks.extract(line).each do |ref|
          Burl::UI::Platform.openable_url?(ref.url).should be_true
        end
      end
    end
  end
end
