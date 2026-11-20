require "./spec_helper"
require "../src/burl_ui/icon"
require "burl-backend/burl/mcp/tools"

# What a `notes.icon` string means (ADR-0023 §4, ticket #123).
#
# Every example here is a string question, which is why the module is
# raylib-free and why these are ordinary specs rather than a golden: the
# namespace is the decision this ticket exists to make, and a photograph
# of a window could never show that `"shader:"` with nothing after it is
# not a shader called `""`.
describe Burl::UI::Icon do
  describe ".default?" do
    it "reads NULL and the empty string alike as no icon" do
      # Both are reachable -- NULL is every note that has never been
      # given one, `""` is what a hand-run `UPDATE` at the sqlite3 shell
      # leaves -- and the user cannot see the difference, so they must
      # draw the same.
      Burl::UI::Icon.default?(nil).should be_true
      Burl::UI::Icon.default?("").should be_true
      Burl::UI::Icon.default?("marker:dot").should be_false
    end
  end

  describe ".shader_name" do
    it "reads a shader reference back to the shaders.name it carries" do
      Burl::UI::Icon.shader_name("shader:diamond").should eq("diamond")
    end

    it "keeps colons inside a shader's own name" do
      # Split at the *first* separator, not the last: `shaders.name` is
      # unconstrained TEXT, so a name may contain colons and this is
      # what stops the namespace eating them.
      Burl::UI::Icon.shader_name("shader:ns:diamond").should eq("ns:diamond")
    end

    it "is nil for everything that is not a shader reference" do
      # Four different reasons, one answer -- the caller's only question
      # is "do I go looking in the `shaders` table".
      Burl::UI::Icon.shader_name(nil).should be_nil          # the default
      Burl::UI::Icon.shader_name("marker:dot").should be_nil # a built-in
      Burl::UI::Icon.shader_name("emoji:star").should be_nil # a newer burl's
      Burl::UI::Icon.shader_name("shader:").should be_nil    # names nothing
    end

    it "does not read a bare name as a shader" do
      # The decision this ticket had to make, asserted rather than
      # assumed: a value with no scheme is *not* a shader reference. A
      # flat namespace would let a built-in and a shader collide, and
      # would make an older burl's guess at a newer burl's data worse
      # than useless -- see the module comment.
      Burl::UI::Icon.shader_name("diamond").should be_nil
    end
  end

  describe ".builtin" do
    it "resolves a marker reference to its glyph" do
      builtin = Burl::UI::Icon.builtin("marker:star").not_nil!
      builtin.id.should eq("star")
      builtin.glyph.should eq("*")
    end

    it "is nil for a marker this build does not ship" do
      # An id from a newer burl, or a typo made at the shell. It falls
      # to the text marker, the same fallback ADR-0023 §2 lands compile
      # failure, untrusted files and a missing shader on.
      Burl::UI::Icon.builtin("marker:sparkle").should be_nil
    end

    it "never resolves a shader reference to a built-in" do
      Burl::UI::Icon.builtin("shader:star").should be_nil
    end
  end

  it "round-trips everything it constructs" do
    Burl::UI::Icon::BUILTINS.each do |builtin|
      ref = Burl::UI::Icon.marker_ref(builtin.id)
      Burl::UI::Icon.builtin(ref).should eq(builtin)
      # ...and a built-in is never mistaken for a shader, in either
      # direction. This is the collision the scheme prefix exists to
      # make unrepresentable, so it is worth asserting over the whole
      # set rather than over one example: a built-in added later that
      # happened to share a name with somebody's shader would be caught
      # here.
      Burl::UI::Icon.shader_name(ref).should be_nil

      shader_ref = Burl::UI::Icon.shader_ref(builtin.id)
      Burl::UI::Icon.shader_name(shader_ref).should eq(builtin.id)
      Burl::UI::Icon.builtin(shader_ref).should be_nil
    end
  end

  # `burl_shader_delete` counts the notes wearing a shader by matching
  # `Tools::ICON_SHADER_PREFIX` + the name against `notes.icon`. backend/
  # cannot require ui/, so the prefix is a second copy of this module's
  # spelling, and only ui's specs can see both (plan 281 item 173, ticket
  # #135). Tools' comment says how it fails if they drift: the count
  # reads zero and the delete warns about no notes.
  it "spells a shader reference the way burl_shader_delete counts one" do
    ["grain", "with:colon", ""].each do |name|
      Burl::UI::Icon.shader_ref(name).should eq("#{Burl::MCP::Tools::ICON_SHADER_PREFIX}#{name}")
    end
  end

  it "gives every built-in a distinct id and an ASCII glyph" do
    ids = Burl::UI::Icon::BUILTINS.map(&.id)
    ids.uniq.size.should eq(ids.size)
    Burl::UI::Icon::BUILTINS.each do |builtin|
      # `Fonts.load` rasterises raylib's default ~95-glyph ASCII set and
      # nothing else, so a glyph outside it draws as the atlas's
      # fallback box -- a rule this codebase has had to learn by
      # rendering (HANDOFF.md) and one a spec can hold for free.
      builtin.glyph.size.should eq(1)
      builtin.glyph.each_char { |c| c.ascii?.should be_true }
      builtin.label.each_char { |c| c.ascii?.should be_true }
    end
  end

  describe ".scheme" do
    it "names the scheme, including one this build cannot resolve" do
      Burl::UI::Icon.scheme("marker:dot").should eq("marker")
      Burl::UI::Icon.scheme("shader:diamond").should eq("shader")
      Burl::UI::Icon.scheme("emoji:star").should eq("emoji")
      Burl::UI::Icon.scheme(nil).should be_nil
      Burl::UI::Icon.scheme("diamond").should be_nil
    end
  end
end
