require "./spec_helper"
require "../src/burl_ui/inline_drops"

# The raylib-free half of ticket #269: what a dropped file's name becomes
# in markdown, and whether it can become that at all. `URI.encode_path`
# is asserted against by behaviour, not by re-implementing it here -- the
# round-trip property (`.resolve` decodes what `.image_tag` encoded) is
# the thing that has to hold, and it is what every `it` below is.
describe Burl::UI::InlineDrops do
  describe ".image_tag" do
    # The shape itself: alt is the raw name, destination the escaped one,
    # and the resolver's exact-filename match (`InlineImages.resolve`
    # step 1) reads the *decoded* destination, so this must come back to
    # the name that was attached.
    it "produces a tag the inline-image resolver round-trips" do
      tag = Burl::UI::InlineDrops.image_tag("shot.png")
      tag.should eq "![shot.png](shot.png)"
    end

    it "escapes a space, which every markdown editor writes as %20" do
      tag = Burl::UI::InlineDrops.image_tag("my shot.png")
      tag.should eq "![my shot.png](my%20shot.png)"
    end

    # A raw `(` or `)` would end markdown's destination early and splice
    # the rest of the filename into the prose. The alt text keeps the
    # name readable; the destination keeps it parseable.
    it "escapes parentheses instead of letting them end the destination" do
      tag = Burl::UI::InlineDrops.image_tag("signal (1).png")
      tag.should eq "![signal (1).png](signal%20%281%29.png)"
    end
  end

  describe ".usable_name?" do
    it "accepts an ordinary filename" do
      Burl::UI::InlineDrops.usable_name?("outline.png").should be_true
    end

    it "refuses the empty name" do
      Burl::UI::InlineDrops.usable_name?("").should be_false
    end

    # A tag is single-line grammar: a newline inside it would splice the
    # rest of the name into the next line as prose.
    it "refuses a name with a line break in it" do
      Burl::UI::InlineDrops.usable_name?("a\nb.png").should be_false
      Burl::UI::InlineDrops.usable_name?("a\rb.png").should be_false
    end

    # Markdown has no escape for `]` inside alt text, so no tag around
    # such a name is well-formed however it is written. The attachment
    # still lands; only the tag is skipped (see `App#drop_file!`).
    it "refuses a name whose alt text would end the tag early" do
      Burl::UI::InlineDrops.usable_name?("a]b.png").should be_false
    end
  end
end
