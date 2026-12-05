require "./spec_helper"

# Plan 1857 FORKDECOR: what a fork's decoration does when it comes home.
# Paul's rulings on the fork decoration review (2026-12-05): item 1 A, a
# shader changed on both sides keeps both and the fork's comes in as
# <name>-fork; item 2 A, a region bound differently on both sides keeps
# the newer binding.

private T0 = "2026-12-01T00:00:00.000Z"
private T1 = "2026-12-02T00:00:00.000Z"
private T2 = "2026-12-03T00:00:00.000Z"

private def shader(name : String, source : String, at : String = T0) : Burl::DecorDrain::Shader
  Burl::DecorDrain::Shader.new(name, source, at, at)
end

private def binding(region : String, shader : String, at : String = T0) : Burl::DecorDrain::Binding
  Burl::DecorDrain::Binding.new(region, shader, at, at)
end

private def base_of(shaders : Array(Burl::DecorDrain::Shader), bindings : Array(Burl::DecorDrain::Binding)) : Burl::DecorDrain::Base
  Burl::DecorDrain::Base.parse(Burl::DecorDrain.base_json(shaders, bindings)).not_nil!
end

private def plan(base, mine_s, theirs_s, mine_b = [] of Burl::DecorDrain::Binding, theirs_b = [] of Burl::DecorDrain::Binding)
  Burl::DecorDrain.plan(base, mine_s, theirs_s, mine_b, theirs_b)
end

describe Burl::DecorDrain do
  drift = shader("drift", "v1")
  divider = binding("divider", "drift")
  base = base_of([drift], [divider])

  it "changes nothing when the fork changed nothing (the absence control)" do
    p = plan(base, [drift], [drift], [divider], [divider])
    p.rows.should be_empty
    p.writes.should be_empty
  end

  it "keeps home's own change when the fork changed nothing" do
    p = plan(base, [shader("drift", "v2-home", T1)], [drift], [binding("divider", "grain", T1)], [divider])
    p.rows.should be_empty
    p.writes.should be_empty
  end

  it "takes a shader the fork changed and home did not" do
    p = plan(base, [drift], [shader("drift", "v2", T1)])
    p.rows.should eq(["drift changed"])
    p.writes.should eq([Burl::DecorDrain::Write.new(:set_source, "drift", "v2", T0, T1)])
  end

  it "takes a shader the fork added, and one it removed" do
    p = plan(base, [drift], [shader("grain", "g", T1)])
    p.rows.should eq(["drift removed", "grain added"])
  end

  it "keeps both when both changed a shader differently, the fork's as <name>-fork" do
    p = plan(base, [shader("drift", "v2-home", T1)], [shader("drift", "v2-fork", T2)])
    p.rows.should eq(["drift changed here and in the fork: the fork's comes in as drift-fork"])
    p.writes.should eq([Burl::DecorDrain::Write.new(:create, "drift-fork", "v2-fork", T2, T2)])
  end

  it "does not take a -fork name home already uses" do
    taken = shader("drift-fork", "other")
    p = plan(base, [shader("drift", "v2-home", T1), taken], [shader("drift", "v2-fork", T2)])
    p.rows.first.should end_with("comes in as drift-fork-2")
  end

  it "takes nothing when both made the same change" do
    p = plan(base, [shader("drift", "same", T1)], [shader("drift", "same", T2)])
    p.rows.should be_empty
  end

  it "keeps an edit over a removal, on either side" do
    plan(base, [shader("drift", "v2-home", T1)], [] of Burl::DecorDrain::Shader).rows.should be_empty
    p = plan(base, [] of Burl::DecorDrain::Shader, [shader("drift", "v2", T1)])
    p.rows.should eq(["drift added"])
  end

  it "takes a binding the fork made, and moves a fork binding to its shader's new name" do
    theirs_s = [shader("drift", "v2-fork", T2)]
    p = plan(base, [shader("drift", "v2-home", T1)], theirs_s, [divider], [divider, binding("footer.rule", "drift", T2)])
    p.rows.should contain("footer.rule bound to drift-fork")
    p.writes.should contain(Burl::DecorDrain::Write.new(:bind, "footer.rule", "drift-fork", T2, T2))
    # The divider's binding is the fork's unchanged one: it stays on home's drift.
    p.rows.any?(&.starts_with?("divider")).should be_false
  end

  it "keeps the newer binding when both bound a region differently" do
    s = [drift, shader("grain", "g"), shader("fire", "f")]
    newer_theirs = plan(base, s, s, [binding("divider", "grain", T1)], [binding("divider", "fire", T2)])
    newer_theirs.rows.should eq(["divider bound here and in the fork: the newer stays"])
    newer_theirs.writes.should eq([Burl::DecorDrain::Write.new(:bind, "divider", "fire", T2, T2)])
    newer_mine = plan(base, s, s, [binding("divider", "grain", T2)], [binding("divider", "fire", T1)])
    newer_mine.rows.should eq(["divider bound here and in the fork: the newer stays"])
    newer_mine.writes.should be_empty
  end

  it "keeps a binding change over an unbind, on either side" do
    s = [drift, shader("grain", "g")]
    plan(base, s, s, [binding("divider", "grain", T1)], [] of Burl::DecorDrain::Binding).writes.should be_empty
    p = plan(base, s, s, [] of Burl::DecorDrain::Binding, [binding("divider", "grain", T1)])
    p.rows.should eq(["divider bound to grain"])
  end

  it "with no base, keeps both of a shader that differs and takes what only the fork has" do
    p = plan(nil, [shader("drift", "home")], [shader("drift", "fork"), shader("grain", "g")])
    p.rows.should eq(["drift changed here and in the fork: the fork's comes in as drift-fork", "grain added"])
  end

  it "writes a base that names every shader by its source and every binding by its shader" do
    b = base_of([drift, shader("grain", "g")], [divider])
    b.shaders.keys.should eq(["drift", "grain"])
    b.shaders["drift"].should_not eq(b.shaders["grain"])
    b.bindings.should eq({"divider" => "drift"})
  end
end
