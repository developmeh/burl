require "./spec_helper"
require "../src/burl_ui/markdown"

# Ticket #156: a link node carries its destination, so a rendered body
# knows where its blue text goes.
#
# Its own file rather than more of `markdown_spec.cr`, which is built
# around one fixture document exercised from several angles -- these are
# a dozen one-line documents about one field, and folding them in would
# have made that file two specs sharing a `describe`.
#
# The autolink examples are the ones worth having. The ticket asked for
# them to be *confirmed rather than assumed*, and the confirmation is
# that they need no code of burl's at all: GFM's autolink extension is
# on (`Markdown::EXTENSIONS`), and both spellings arrive as ordinary
# `link` nodes with the address as the destination and as the child text.
private def links_in(source : String) : Array(Burl::UI::Markdown::Node)
  paragraph = Burl::UI::Markdown.blocks(Burl::UI::Markdown.parse(source))[0]
  paragraph.children.select(&.type.link?)
end

describe Burl::UI::Markdown do
  describe "#url" do
    it "carries a link's destination" do
      links = links_in("A [label](https://example.com/a) here.")
      links.size.should eq 1
      links[0].url.should eq "https://example.com/a"
      Burl::UI::Markdown.text(links[0]).should eq "label"
    end

    it "makes a bare URL a link node, via GFM's autolink extension" do
      links = links_in("Bare https://example.com/x in prose.")
      links.size.should eq 1
      links[0].url.should eq "https://example.com/x"
      Burl::UI::Markdown.text(links[0]).should eq "https://example.com/x"
    end

    it "makes an angle-bracket autolink a link node too" do
      links = links_in("See <https://example.com/y>.")
      links.size.should eq 1
      links[0].url.should eq "https://example.com/y"
    end

    # Not filtered here, and deliberately so: a parser says what the
    # document contains, and the decision about what may reach the
    # operating system belongs at the boundary that does the handing
    # (`Platform.openable_url?`). This asserts the destination arrives
    # intact, so that the boundary has something real to refuse.
    it "hands on a destination burl will refuse to open, unaltered" do
      links = links_in("[y](file:///etc/passwd) and [z](data:text/html,x)")
      links.map(&.url).should eq ["file:///etc/passwd", "data:text/html,x"]
    end

    it "leaves url empty on everything that is not a link or an image" do
      blocks = Burl::UI::Markdown.blocks(Burl::UI::Markdown.parse("# h\n\nprose\n"))
      blocks.each { |b| b.url.should eq "" }
    end

    it "carries an image's source on the same field" do
      paragraph = Burl::UI::Markdown.blocks(
        Burl::UI::Markdown.parse("![alt](https://i.test/a.png)"))[0]
      images = paragraph.children.select(&.type.image?)
      images.size.should eq 1
      images[0].url.should eq "https://i.test/a.png"
    end

    # Ticket #37's rule, restated for the field this ticket added: a
    # `Markdown::Node` holds no pointer into cmark's heap, and a
    # destination read after the document was dropped and the collector
    # has run is a Crystal `String` like every other field here.
    it "survives the document being dropped and collected" do
      links = links_in("[a](https://one.test) [b](https://two.test)")
      GC.collect
      links.map(&.url).should eq ["https://one.test", "https://two.test"]
    end
  end
end
