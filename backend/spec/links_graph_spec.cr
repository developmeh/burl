require "./spec_helper"

# ADR-0030's first slice (ticket #274): virtual identity is *derived* —
# a pure function of the same normalization link resolution judges by —
# and the graph over tree + links + shadows is computed at read time.
# What these examples hold, in order: the derivation is deterministic
# and shares resolution's fold rather than approximating it; the derived
# namespace cannot be mistaken for (or bound as) a minted id; and the
# graph reports the three edge kinds without conflating them.

private def with_notes(&)
  with_test_db do |db|
    yield Burl::Notes.new(db.db), db
  end
end

describe Burl::LinkIdentity do
  it "derives one id for every spelling resolution folds together" do
    a = Burl::LinkIdentity.derived_stable_id("Beamlet")
    a.should eq(Burl::LinkIdentity.derived_stable_id("beamlet"))
    a.should eq(Burl::LinkIdentity.derived_stable_id("BEAMLET"))
    # And the same id again on a fresh call — derivation is a function,
    # not a mint. Any device, any process, zero coordination.
    a.should eq(Burl::LinkIdentity.derived_stable_id("Beamlet"))
    a.should_not eq(Burl::LinkIdentity.derived_stable_id("Beamlets"))
  end

  it "folds ASCII case only, exactly as SQLite's NOCASE does" do
    Burl::LinkIdentity.resolution_key("Mixed CASE 123").should eq("mixed case 123")
    # É is left alone: NOCASE folds the 26 ASCII letters and nothing
    # else, so `[[École]]` and `[[école]]` have always been two targets.
    # Pinned so nobody "fixes" this to a Unicode fold — that would both
    # diverge from resolution and silently re-identify every unpromoted
    # shadow (the ADR's frozen-function consequence).
    Burl::LinkIdentity.resolution_key("École").should eq("École")
    Burl::LinkIdentity.derived_stable_id("ÉCOLE")
      .should_not eq(Burl::LinkIdentity.derived_stable_id("école"))
    # The ASCII half of a mixed title still folds.
    Burl::LinkIdentity.derived_stable_id("éCOLE")
      .should eq(Burl::LinkIdentity.derived_stable_id("école"))
  end

  it "is the fold resolution actually judges by, asserted from both sides" do
    with_notes do |notes|
      ecole = notes.create(nil, "école")
      beamlet = notes.create(nil, "Beamlet")

      # Same key -> resolves, whatever the case...
      notes.resolve_title("beamlet").should eq(beamlet.id)
      notes.resolve_title("BEAMLET").should eq(beamlet.id)
      notes.resolve_title("éCOLE").should eq(ecole.id)
      # ...different key (non-ASCII case pair) -> does not, which is the
      # NOCASE behaviour this database has always had.
      notes.resolve_title("ÉCOLE").should be_nil
    end
  end

  it "mints ids nothing can mistake for a minted or bindable one" do
    derived = Burl::LinkIdentity.derived_stable_id("Beamlet")
    derived.should match(/^virtual:1:[0-9a-f]{32}$/)
    Burl::LinkIdentity.derived?(derived).should be_true

    # Minted ids are exactly 32 lowercase hex — the derived namespace is
    # the wrong length and carries `:`, which is not a hex character, so
    # the two can never collide by construction.
    minted = Burl::Notes.new_stable_id
    minted.should match(/^[0-9a-f]{32}$/)
    Burl::LinkIdentity.derived?(minted).should be_false
    derived.should_not match(/^[0-9a-f]{32}$/)

    # And the grammar cannot bind one: `[[Text::<derived>]]` stays an
    # unbound link whose *target text* happens to quote an id, because
    # `WikiLinks` only reads a bound id as exactly 32 lowercase hex.
    refs = Burl::WikiLinks.extract("[[Beamlet::#{derived}]]")
    refs.size.should eq(1)
    refs[0].bound?.should be_false
  end
end

describe Burl::LinksGraph do
  it "draws the three kinds, labeled and never conflated" do
    with_notes do |notes|
      hub = notes.create(nil, "Hub")
      alpha = notes.create(hub.id, "Alpha", body: "see [[Beta]] and [[Beamlet]]")
      beta = notes.create(hub.id, "Beta")

      graph = Burl::LinksGraph.build(notes)

      graph.edges.map(&.kind).sort!.uniq!.should eq(["link", "shadow", "tree"])

      tree = graph.edges.select { |e| e.kind == "tree" }
      tree.map { |e| {e.src, e.dst, e.ordinal} }.should eq([
        {hub.stable_id, alpha.stable_id, 0},
        {hub.stable_id, beta.stable_id, 1},
      ])

      links = graph.edges.select { |e| e.kind == "link" }
      links.map { |e| {e.src, e.dst} }.should eq([{alpha.stable_id, beta.stable_id}])

      shadows = graph.edges.select { |e| e.kind == "shadow" }
      shadows.map { |e| {e.src, e.dst} }
        .should eq([{alpha.stable_id, Burl::LinkIdentity.derived_stable_id("Beamlet")}])
    end
  end

  it "carries the sibling ordinal in sort_key order, not creation order" do
    with_notes do |notes|
      hub = notes.create(nil, "Hub")
      second = notes.create(hub.id, "Second")
      # Created later, keyed earlier — the ordinal must follow the same
      # order `Notes#children`'s ORDER BY sort_key draws.
      first = notes.create(hub.id, "First",
        sort_key: notes.sort_key_between(nil, second.sort_key, under: nil))

      graph = Burl::LinksGraph.build(notes)
      tree = graph.edges.select { |e| e.kind == "tree" }
      tree.map { |e| {e.dst, e.ordinal} }.should eq([
        {first.stable_id, 0},
        {second.stable_id, 1},
      ])
    end
  end

  it "gives every folded spelling of one missing title one virtual node" do
    with_notes do |notes|
      a = notes.create(nil, "A", body: "[[Missing Note]]")
      b = notes.create(nil, "B", body: "[[missing note]] twice: [[MISSING NOTE]]")

      graph = Burl::LinksGraph.build(notes)

      virtual = graph.nodes.select(&.virtual)
      virtual.size.should eq(1)
      node = virtual[0]
      node.id.should be_nil
      node.parent_id.should be_nil
      # The first spelling encountered in scan order — a function of the
      # database, not of hash order.
      node.title.should eq("Missing Note")
      node.stable_id.should eq(Burl::LinkIdentity.derived_stable_id("missing note"))

      # One node, one shadow edge per *linking* note — B's two spellings
      # dedupe to one edge, the same way sync_links! keeps one row per
      # resolved pair. This is the ADR's hub-as-fan-in, unbuilt.
      shadows = graph.edges.select { |e| e.kind == "shadow" }
      shadows.map { |e| {e.src, e.dst} }.should eq([
        {a.stable_id, node.stable_id},
        {b.stable_id, node.stable_id},
      ])
    end
  end

  it "reports a bound link to a deleted note as a shadow with the authored id" do
    with_notes do |notes|
      target = notes.create(nil, "Target")
      src = notes.create(nil, "Source", body: "[[Target::#{target.stable_id}]]")
      notes.delete(target.id)

      graph = Burl::LinksGraph.build(notes)

      # The identity is the minted id the author wrote down, not a
      # derived one — deriving from the text half would re-guess exactly
      # what binding exists to pin. Restore the note and the same id
      # resolves again.
      virtual = graph.nodes.select(&.virtual)
      virtual.map(&.stable_id).should eq([target.stable_id])
      virtual[0].title.should eq("Target")
      Burl::LinkIdentity.derived?(target.stable_id).should be_false

      graph.edges.select { |e| e.kind == "shadow" }.map { |e| {e.src, e.dst} }
        .should eq([{src.stable_id, target.stable_id}])
    end
  end

  it "draws an embed as a link to its line's note, never as a virtual node" do
    # Plan note 188, slice 2. An embed's id names a line; asked as a note
    # it always missed, and every embed -- live or not -- registered a
    # virtual node named for its line id.
    with_notes do |notes|
      source = notes.create(nil, "Source", body: "alpha")
      line = notes.blocks.of(source.id)[0].stable_id
      host = notes.create(nil, "Host", body: "![[Source::#{line}]] and ![[Gone::#{"0" * 32}]]")

      graph = Burl::LinksGraph.build(notes)

      graph.nodes.select(&.virtual).should be_empty
      graph.edges.select { |e| e.kind == "shadow" }.should be_empty
      graph.edges.select { |e| e.kind == "link" }.map { |e| {e.src, e.dst} }
        .should eq([{host.stable_id, source.stable_id}])
    end
  end

  it "centres on a note: depth hops in any direction, ancestors always" do
    with_notes do |notes|
      root = notes.create(nil, "Root")
      mid = notes.create(root.id, "Mid")
      leaf = notes.create(mid.id, "Leaf")
      other = notes.create(nil, "Other", body: "[[Leaf]]")
      notes.create(nil, "Far away", body: "[[Other]]")

      # Depth 1 from Leaf: Mid (tree, up), Other (backlink) — plus the
      # full ancestor chain, which is the "where am I" half no hop
      # budget should be able to crowd out. "Far away" is two hops off
      # and stays out.
      near = Burl::LinksGraph.around(notes, leaf.id, 1)
      near.nodes.map(&.title).should eq(["Root", "Mid", "Leaf", "Other"])
      # Every edge between included nodes rides along, not only the
      # ones a traversal walked: Root→Mid is in even though Root only
      # arrived as an ancestor.
      near.edges.map { |e| {e.kind, e.src, e.dst} }.should eq([
        {"tree", root.stable_id, mid.stable_id},
        {"tree", mid.stable_id, leaf.stable_id},
        {"link", other.stable_id, leaf.stable_id},
      ])

      # Depth 0 is the note and its ancestors, nothing else.
      alone = Burl::LinksGraph.around(notes, leaf.id, 0)
      alone.nodes.map(&.title).should eq(["Root", "Mid", "Leaf"])
    end
  end

  it "returns identical graphs for an unchanged database" do
    with_notes do |notes|
      hub = notes.create(nil, "Hub", body: "[[Ghost]]")
      notes.create(hub.id, "Child", body: "[[ghost]] and [[Hub]]")

      first = Burl::LinksGraph.build(notes)
      second = Burl::LinksGraph.build(notes)
      second.nodes.should eq(first.nodes)
      second.edges.should eq(first.edges)
    end
  end
end
