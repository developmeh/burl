require "./spec_helper"
require "../src/burl_ui/fonts_face"

# The one face-selection mechanism (#96), specced rather than only
# rendered.
#
# `Fonts::Face` lived in `fonts.cr` until this ticket, behind a
# `require "raylib-cr"` that `checks.burl-ui-spec` deliberately cannot
# compile (#272), so none of this was assertable at all -- the goldens
# were the only instrument, and a golden cannot say *why* two call sites
# agree. `fonts_face.cr` is the same split `fonts_charset.cr` makes.
#
# What these examples are for, in one sentence each, because an
# assertion whose reason is not written is one the next person deletes:
# that the four pairs of intents map onto four distinct faces, that
# nesting *combines* rather than replaces, and that `#weighted?` and
# `#slanted?` are not the enum's own generated member predicates.
describe Burl::UI::Fonts::Face do
  describe ".for" do
    it "maps each pair of intents onto its own face" do
      Burl::UI::Fonts::Face.for(false, false).should eq(Burl::UI::Fonts::Face::Regular)
      Burl::UI::Fonts::Face.for(true, false).should eq(Burl::UI::Fonts::Face::Bold)
      Burl::UI::Fonts::Face.for(false, true).should eq(Burl::UI::Fonts::Face::Oblique)
      Burl::UI::Fonts::Face.for(true, true).should eq(Burl::UI::Fonts::Face::BoldOblique)
    end

    # The honest-enum property, which is the whole safety of this type:
    # a member with no atlas behind it resolves to some other face and
    # draws the wrong glyphs with nothing saying so.
    #
    # This cannot reach the atlases -- they are GL textures behind the
    # raylib require -- so it asserts the half that is reachable and
    # says so: every declared member is *produced* by some pair of
    # intents. A fifth member added without a way to ask for it fails
    # here, which is the cheapest available proxy for "and somebody
    # loaded a font for it".
    it "produces every declared member, so none is unreachable" do
      produced = [
        Burl::UI::Fonts::Face.for(false, false),
        Burl::UI::Fonts::Face.for(true, false),
        Burl::UI::Fonts::Face.for(false, true),
        Burl::UI::Fonts::Face.for(true, true),
      ].to_set
      produced.should eq(Burl::UI::Fonts::Face.values.to_set)
    end
  end

  # The nesting fix, and the reason it needs its own examples: with two
  # members it was invisible. `*a **b** c*` is an emphasis containing a
  # strong, and the inner style used to pass its own member, discarding
  # the outer one. Bold-inside-emphasis and bold alone were the same
  # face, so nothing could go red. With four they differ.
  #
  # Mutation these are built around: make `#with_bold` return `Bold`
  # and `#with_oblique` return `Oblique` -- the pre-#96 "replace"
  # behaviour -- and the two combining examples fail while every
  # example above still passes.
  describe "#with_bold and #with_oblique" do
    it "combines with the face it is applied to rather than replacing it" do
      Burl::UI::Fonts::Face::Oblique.with_bold.should eq(Burl::UI::Fonts::Face::BoldOblique)
      Burl::UI::Fonts::Face::Bold.with_oblique.should eq(Burl::UI::Fonts::Face::BoldOblique)
    end

    it "reaches the same face from either nesting order" do
      outer_bold = Burl::UI::Fonts::Face::Regular.with_bold.with_oblique
      outer_oblique = Burl::UI::Fonts::Face::Regular.with_oblique.with_bold
      outer_bold.should eq(outer_oblique)
      outer_bold.should eq(Burl::UI::Fonts::Face::BoldOblique)
    end

    it "is idempotent, so a doubly-nested style is not a fifth state" do
      Burl::UI::Fonts::Face::Bold.with_bold.should eq(Burl::UI::Fonts::Face::Bold)
      Burl::UI::Fonts::Face::BoldOblique.with_oblique.should eq(Burl::UI::Fonts::Face::BoldOblique)
    end
  end

  # **The collision guard, and it is the example most worth keeping.**
  #
  # Crystal generates a predicate per enum member, so `Bold` already
  # defines `#bold?` meaning *is exactly this member*, and every
  # `case ... in .bold?` in `App` is that generated one. Naming these
  # `#bold?`/`#oblique?` would override them silently: each resolver arm
  # would quietly widen to "bold or bold-oblique", `BoldOblique` would
  # be caught by the `.bold?` arm and draw in the bold atlas, and the
  # exhaustiveness check would go with it. The compiler reports none of
  # that, because an override is a legal thing to write.
  #
  # So these two assertions are about the *names* as much as the logic,
  # and the pair below is what separates them: a generated predicate is
  # false for `BoldOblique`, and the derived one is true.
  describe "#weighted? and #slanted?" do
    it "asks about the face's weight, not about which member it is" do
      Burl::UI::Fonts::Face::Bold.weighted?.should be_true
      Burl::UI::Fonts::Face::BoldOblique.weighted?.should be_true
      Burl::UI::Fonts::Face::Oblique.weighted?.should be_false
      Burl::UI::Fonts::Face::Regular.weighted?.should be_false
    end

    it "asks about the face's slant, not about which member it is" do
      Burl::UI::Fonts::Face::Oblique.slanted?.should be_true
      Burl::UI::Fonts::Face::BoldOblique.slanted?.should be_true
      Burl::UI::Fonts::Face::Bold.slanted?.should be_false
      Burl::UI::Fonts::Face::Regular.slanted?.should be_false
    end

    # The generated predicates, asserted to still mean what the `case`
    # arms in `App` rely on them meaning. If somebody renames
    # `#weighted?` to `#bold?`, this is what goes red -- and it goes red
    # on the exact claim the resolvers depend on rather than on a
    # rendering three files away.
    it "leaves the generated member predicates meaning exactly-this-member" do
      Burl::UI::Fonts::Face::BoldOblique.bold?.should be_false
      Burl::UI::Fonts::Face::BoldOblique.oblique?.should be_false
      Burl::UI::Fonts::Face::BoldOblique.bold_oblique?.should be_true
      Burl::UI::Fonts::Face::Bold.bold?.should be_true
    end
  end
end
