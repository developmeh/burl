require "./spec_helper"
require "../src/burl_ui/regions"

# The target-id namespace (ADR-0024 §1, ticket #140).
#
# Ordinary specs rather than a golden, for the reason `icon_spec.cr`
# gives about its own namespace and for one more that is specific to this
# ticket: ADR-0024 §9 records that the shader path ships with **no golden
# coverage at all** by explicit decision. The model side is the only side
# under test, so the rules that decoration leans on -- an unknown name is
# ignored, a name can mean several rectangles, innermost wins -- are
# asserted here or nowhere.
describe Burl::UI::Regions do
  r = ->(name : String, x : Int32, y : Int32, w : Int32, h : Int32) do
    Burl::UI::Regions::Region.new(name, x, y, w, h)
  end

  describe "Region#contains?" do
    region = r.call("tree", 10, 20, 100, 50)

    it "includes its top-left corner and excludes its bottom-right" do
      # Half-open, like every other rectangle in this app. Stated as a
      # spec because the two corners are exactly where an off-by-one in a
      # hit test hides: a region 100 wide starting at x=10 owns 10..109,
      # and x=110 belongs to whatever is next to it.
      region.contains?(10, 20).should be_true
      region.contains?(109, 69).should be_true
      region.contains?(110, 69).should be_false
      region.contains?(109, 70).should be_false
    end

    it "excludes points above and to the left" do
      region.contains?(9, 20).should be_false
      region.contains?(10, 19).should be_false
    end
  end

  describe "Region#area" do
    it "does not overflow on a region the size of a large window" do
      # The reason `area` is `Int64`. A full-window region on a 4K display
      # is well within `Int32`, but the check that matters is that the
      # *widest* region cannot go negative and thereby win every
      # innermost-wins comparison -- which is the failure mode where a
      # click on a button silently resolves to the whole window.
      Burl::UI::Regions::Region.new("huge", 0, 0, 40_000, 40_000)
        .area.should eq 1_600_000_000_i64
      Burl::UI::Regions::Region.new("huge", 0, 0, 40_000, 40_000)
        .area.should be > 0
    end
  end

  describe ".promised?" do
    it "knows the eight names ADR-0013 declared" do
      # These are the names the render corpus already asserts, and the
      # ones #140 promises hardest. A rename here is the compatibility
      # break the whole ticket exists to prevent -- which is why two of
      # them, `file_browser` and `shader_offer`, were renamed on purpose
      # to `panel.file_browser` and `panel.shader_offer` while no binding
      # existed (ADR-0024 §10), and why nothing may rename them again.
      %w[tree body context divider footer empty_state panel.file_browser
        panel.shader_offer].each do |name|
        Burl::UI::Regions.promised?(name).should be_true
      end
    end

    it "knows the sub-regions #140 promoted" do
      %w[tree.rename_field body.caret footer.menu footer.file
        footer.save footer.chips].each do |name|
        Burl::UI::Regions.promised?(name).should be_true
      end
    end

    it "knows the CONTEXT sections #492 promoted" do
      # Note 81 §11 item 10's seven drawable names, spelled out here
      # rather than read off `PROMISED` -- a spec that enumerated the
      # constant would pass whatever the constant said, which is the one
      # thing it must not do.
      %w[context.backlinks context.attachments context.links_out
        context.annotations context.annotations.toggle
        context.citations context.reflow context.extension context.todo
        context.tasks].each do |name|
        Burl::UI::Regions.promised?(name).should be_true
      end
    end

    it "knows the CALLS and USED BY sections (plan 430, VERBLINKS)" do
      %w[context.calls context.used_by context.fence_calls].each do |name|
        Burl::UI::Regions.promised?(name).should be_true
      end
    end

    it "knows the guidance mark #525 promoted" do
      # One name, spelled out here rather than read off `PROMISED` for
      # the reason the example above gives: a spec that enumerated the
      # constant would pass whatever the constant said.
      #
      # The name being reserved is only half of what makes it real --
      # `region-drawn-check` fails in BOTH directions, so a name in
      # `PROMISED` that no scenario draws is a refusal too. What draws
      # it is `guidance-marks`, and `demo_seed.cr` is what gives that
      # scenario a guided row to draw it on.
      Burl::UI::Regions.promised?("tree.guidance_mark").should be_true
    end

    it "does not promise a name that is only reserved" do
      # The other half of #492, on exactly the rule the three dropped
      # names below are held to: nothing in this build draws a search
      # reference, a filter surface, a query drawer or a results body,
      # so none of them may yet be a target a decoration can bind.
      # `RESERVED` records the name; drawing it is what earns the
      # promise.
      Burl::UI::Regions::RESERVED.each do |name|
        Burl::UI::Regions.promised?(name).should be_false
      end
    end

    it "does not promise a name nothing draws into" do
      # One of the three candidates dropped while #140 was built: the
      # splitter's grab tolerance is a hit test rather than a drawing.
      # (The other two, the note's and the tree's scrollbars, were added
      # back in the edits that drew them, below.) Promising a target that
      # never has pixels would be the "manifest disagrees with the pixels"
      # failure the whole region contract exists to prevent -- asserted so
      # that adding one back is a deliberate edit to this spec and not an
      # accident.
      %w[divider.grab].each do |name|
        Burl::UI::Regions.promised?(name).should be_false
      end
    end

    it "promises the tree's scrollbar, which plan 285 SLICE TREEBAR draws" do
      # Added in the edit that draws it, as `regions.cr` said it would be:
      # the overlay on the tree's left edge, while the pointer is over the
      # nav or the tree has just moved (Paul, 2026-11-18, REVIEW note
      # 1499). The render scenarios `tree-bar-*` photograph it at
      # `region tree.scrollbar`.
      Burl::UI::Regions.promised?("tree.scrollbar").should be_true
    end

    it "promises the note's scrollbar, which plan 285 draws" do
      # The third of #140's dropped names, added back deliberately: the
      # note pane's bar is drawn in the gutter beside it whenever the note
      # does not fit (lane-notebar, Paul's frames approved 2026-10-15), and
      # notebar-long-read photographs it at `region body.scrollbar`.
      Burl::UI::Regions.promised?("body.scrollbar").should be_true
    end

    it "does not know a name from a newer burl" do
      # ADR-0024 §1: an unknown target id is ignored and draws the
      # default, so that a `.burl` decorated by a newer build still
      # opens. This is the question that rule is asked.
      Burl::UI::Regions.promised?("sidebar").should be_false
      Burl::UI::Regions.promised?("footer.clock").should be_false
    end

    it "does not treat a parent name as covering its children" do
      # `footer` being promised says nothing about `footer.whatever`.
      # Prefix matching would make every unknown sub-name look known,
      # which is the opposite of the degradation rule above.
      Burl::UI::Regions.promised?("footer.").should be_false
    end
  end

  describe ".all_named" do
    it "returns every rectangle under one name" do
      # The multi-cursor case, which is why regions are a list and not a
      # `Hash(String, Region)`. Two carets, one name.
      regions = [
        r.call("body", 0, 0, 100, 100),
        r.call("body.caret", 10, 10, 2, 18),
        r.call("body.caret", 40, 28, 2, 18),
      ]
      Burl::UI::Regions.all_named(regions, "body.caret").size.should eq 2
    end

    it "returns an empty array for a name that did not draw" do
      Burl::UI::Regions.all_named([r.call("tree", 0, 0, 10, 10)], "body")
        .should be_empty
    end
  end

  describe ".innermost" do
    it "prefers the smaller of two containing regions" do
      regions = [
        r.call("footer", 0, 100, 800, 28),
        r.call("footer.file", 40, 104, 200, 20),
      ]
      Burl::UI::Regions.innermost(regions, 50, 110).try(&.name)
        .should eq "footer.file"
    end

    it "does not depend on declaration order" do
      # The pane is declared first in a real frame, so a first-match rule
      # would return it and this whole feature would only ever decorate
      # panes.
      inner = r.call("footer.file", 40, 104, 200, 20)
      outer = r.call("footer", 0, 100, 800, 28)
      Burl::UI::Regions.innermost([outer, inner], 50, 110).try(&.name)
        .should eq "footer.file"
      Burl::UI::Regions.innermost([inner, outer], 50, 110).try(&.name)
        .should eq "footer.file"
    end

    it "resolves by area rather than by dot depth" do
      # A dotted name is a claim about containment and a rectangle is a
      # fact about it, and the two can disagree. The geometry below is
      # the case that proved it: a divider's grab margin is *wider* than
      # the 1px line it would be named under, so a resolver reading dot
      # depth would call the grab area the inner one and hand every click
      # to a 2px target.
      #
      # `divider.grab` is not in `PROMISED` -- nothing draws it, and the
      # spec above asserts that -- but the shape recurs wherever a
      # sub-region has margin, so the resolver is tested against it
      # rather than against only the cases that nest tidily.
      regions = [
        r.call("divider.grab", 374, 0, 12, 600),
        r.call("divider", 379, 0, 2, 600),
      ]
      Burl::UI::Regions.innermost(regions, 380, 300).try(&.name)
        .should eq "divider"
      Burl::UI::Regions.innermost(regions, 376, 300).try(&.name)
        .should eq "divider.grab"
    end

    it "returns nil when the point is in no region" do
      Burl::UI::Regions.innermost([r.call("tree", 0, 0, 10, 10)], 50, 50)
        .should be_nil
    end

    it "returns nil for an empty frame" do
      Burl::UI::Regions.innermost([] of Burl::UI::Regions::Region, 1, 1)
        .should be_nil
    end

    it "breaks a tie on equal area by declaration order" do
      # Two regions of identical size overlapping is not a layout burl
      # has, but the resolver still has to answer the same way twice or
      # a decorate-mode preview and the commit that follows it could
      # disagree about what was clicked.
      regions = [
        r.call("first", 0, 0, 10, 10),
        r.call("second", 0, 0, 10, 10),
      ]
      Burl::UI::Regions.innermost(regions, 5, 5).try(&.name).should eq "first"
    end
  end

  describe "PROMISED" do
    it "has no duplicates" do
      Burl::UI::Regions::PROMISED.size
        .should eq Burl::UI::Regions::PROMISED.uniq.size
    end

    it "names a parent for every dotted name" do
      # `footer.file` without `footer` would mean a decoration could bind
      # to a zone whose containing pane is not itself a target, which
      # makes "decorate the whole footer" unexpressible for no reason.
      #
      # **The *immediate* parent, not the root** (#492). This read
      # `name.split('.').first` until #492, and it had been correct by
      # coincidence for as long as it existed: every promised name was
      # exactly two segments, so root and immediate parent were the same
      # string and no case could tell them apart. `context.filters.kinds`
      # is the first name that separates them -- under the old reading it
      # would pass on `context` alone while `context.filters`, which is
      # the group a decoration would actually address, went unchecked.
      # Found while adding the three-segment names, not by a failure.
      Burl::UI::Regions::PROMISED.each do |name|
        next unless name.includes?('.')
        parent = name[0...name.rindex('.').not_nil!]
        Burl::UI::Regions::PROMISED.should contain parent
      end
    end

    it "shares no name with RESERVED" do
      # The two lists are the same namespace in two states, so a name in
      # both would mean a region that is simultaneously bindable and
      # waiting for pixels. It is also what makes promotion a *move*:
      # #495 takes `body.results` out of one list and puts it in the
      # other, and a copy-paste that promoted without un-reserving would
      # leave the reservation standing over a name that no longer needs
      # one -- silently, and for as long as nobody re-read it.
      (Burl::UI::Regions::PROMISED & Burl::UI::Regions::RESERVED)
        .should be_empty
    end

    it "names a parent for every dotted name in RESERVED" do
      # The same rule as `PROMISED`'s above, satisfiable from either
      # list: `context.filters.kinds`'s parent `context.filters` is
      # itself reserved, while `context.searches`'s parent `context` is
      # promised. A reserved name whose parent is neither would be a
      # name nobody can complete.
      known = Burl::UI::Regions::PROMISED + Burl::UI::Regions::RESERVED
      Burl::UI::Regions::RESERVED.each do |name|
        next unless name.includes?('.')
        known.should contain name[0...name.rindex('.').not_nil!]
      end
    end

    it "has no duplicates in RESERVED" do
      Burl::UI::Regions::RESERVED.size
        .should eq Burl::UI::Regions::RESERVED.uniq.size
    end
  end

  # Plan 186 slice 9: Decorate mode's pick (ADR-0024 §10). Every example
  # that asserts a rule also runs the case the rule is there to refuse,
  # so a pick that ignored the rule would fail somewhere here.
  describe ".pick" do
    tree = r.call("tree", 0, 0, 380, 780)
    divider = r.call("divider", 379, 0, 2, 780)

    it "hits a 2 px line on its 8 px padded strip" do
      regions = [tree, divider]
      Burl::UI::Regions.pick(regions, 383, 300).try(&.name).should eq "divider"
      # Inside the tree too, and still the divider: the smaller padded area.
      Burl::UI::Regions.pick(regions, 377, 300).try(&.name).should eq "divider"
      # Past the strip, nothing thin is there.
      Burl::UI::Regions.pick(regions, 385, 300).should be_nil
      # The control: .innermost, on the drawn rectangles, cannot reach it.
      Burl::UI::Regions.innermost(regions, 383, 300).should be_nil
    end

    it "picks what is seen: a later, larger sibling drawn over a region covers it" do
      filter = r.call("drawer.filter", 150, 330, 66, 19)   # 1254 px
      picker = r.call("drawer.picker", 100, 300, 160, 144) # 23040 px, drawn after
      Burl::UI::Regions.pick([filter, picker], 190, 340).try(&.name).should eq "drawer.picker"
      # The control: area alone -- .innermost -- picks the hidden button.
      Burl::UI::Regions.innermost([filter, picker], 190, 340).try(&.name).should eq "drawer.filter"
      # And order is what decides it: the picker drawn FIRST covers nothing.
      Burl::UI::Regions.pick([picker, filter], 190, 340).try(&.name).should eq "drawer.filter"
    end

    it "does not count a later ancestor as covering" do
      rule = r.call("footer.rule", 0, 780, 1280, 1)
      footer = r.call("footer", 0, 780, 1280, 20)
      Burl::UI::Regions.pick([rule, footer], 500, 781).try(&.name).should eq "footer.rule"
      # The control: the same rectangle under a sibling's name covers it.
      other = r.call("drawer", 0, 780, 1280, 20)
      Burl::UI::Regions.pick([rule, other], 500, 781).try(&.name).should eq "drawer"
    end

    it "gives a tie to the first, so panel.<mode> wins over panel" do
      settings = r.call("panel.settings", 39, 0, 302, 430)
      panel = r.call("panel", 39, 0, 302, 430)
      Burl::UI::Regions.pick([settings, panel], 100, 100).try(&.name).should eq "panel.settings"
      Burl::UI::Regions.pick_chain([settings, panel], 100, 100).map(&.name)
        .should eq ["panel.settings", "panel"]
    end

    it "climbs innermost first, one entry per name" do
      context = r.call("context", 1059, 0, 221, 780)
      backlinks = r.call("context.backlinks", 1060, 78, 220, 66)
      mark_a = r.call("tree.guidance_mark", 36, 30, 18, 22)
      mark_b = r.call("tree.guidance_mark", 36, 30, 18, 22)
      Burl::UI::Regions.pick_chain([context, backlinks], 1120, 100).map(&.name)
        .should eq ["context.backlinks", "context"]
      Burl::UI::Regions.pick_chain([tree, mark_a, mark_b], 40, 40).map(&.name)
        .should eq ["tree.guidance_mark", "tree"]
    end

    it "pads a thin region about its centre and leaves a wide one alone" do
      pr = Burl::UI::Regions.pick_rect(divider)
      {pr.x, pr.y, pr.w, pr.h}.should eq({376, 0, 8, 780})
      wide = Burl::UI::Regions.pick_rect(tree)
      {wide.x, wide.y, wide.w, wide.h}.should eq({0, 0, 380, 780})
    end
  end
end
