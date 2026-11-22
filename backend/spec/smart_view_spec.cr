require "./spec_helper"

# `Burl::SmartView` (#500): the clause grammar a smart view's body is
# written in. Round trips are the feature -- a query serialised and
# parsed is the same query, byte for byte on the way out -- and so are
# the refusals: a line that does not parse is reported and never
# repaired, an unknown key is kept and ignored (ADR-0039).
private alias SV = Burl::SmartView
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind
private alias Match = Burl::Search::Match
private alias Place = Burl::Search::Place

# `.rewrite` the way `App#commit_view_query!` calls it since #531: parse
# the note's blocks for the sequence, hand the same blocks back as the
# id pool. Deliberately mirrors the production caller rather than being
# tidier than it -- a helper more correct than the code it stands for is
# a way to test something nobody ships.
private def rewritten(notes, view_id, query)
  blocks = notes.blocks.of(view_id)
  SV.rewrite(SV.parse(Burl::Blocks.join(blocks.map(&.text))), query, blocks)
end

# Read off the type rather than off a hand-kept list, which is the whole
# point of the tripwire below: a list cannot fall behind the type.
#
# In a method rather than inline in the example, because
# `TypeNode#instance_vars` refuses at top-level scope -- macros there run
# before instance vars are resolved -- and a spec body is top-level.
private def query_field_names : Array(String)
  {{ Burl::Search::Query.instance_vars.map(&.name.stringify) }}
end

describe Burl::SmartView do
  describe ".serialize" do
    it "writes one clause per line, one kind per line, ids for scope, in a fixed order" do
      q = Q.new(text: "burl", kinds: [Kind::Tasks, Kind::Titles], match: Burl::Search::Match::Regexp,
        scope: [Burl::Search::Place.new(stable_id: "b" * 32, exclude: true),
                Burl::Search::Place.new(stable_id: "a" * 32)],
        tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home", exclude: true),
               Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
               Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "old", exclude: true)],
        context_lines: 2)
      SV.serialize(q).should eq([
        "find:burl",
        "match:regex",
        "kind:titles",
        "kind:tasks",
        "in:+#{"a" * 32}",
        "in:-#{"b" * 32}",
        "tag:+burl",
        "tag:-+old",
        "tag:-@home",
        "lines:2",
      ])
    end

    it "writes nothing for a default that reads back as itself" do
      # Text mode, every kind, one context line: the defaults are absent
      # so a view saved from an untouched drawer is one `find:` line.
      SV.serialize(Q.new(text: "x")).should eq(["find:x"])
    end
  end

  describe ".parse" do
    it "round-trips every field" do
      q = Q.new(text: "due tomorrow", kinds: [Kind::Body, Kind::Tags],
        scope: [Burl::Search::Place.new(stable_id: "c" * 32)],
        tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl", exclude: true)],
        context_lines: 0,
        # #538. Non-default, so the clause is written and has to read
        # back -- a view that opted into archived notes and lost it on
        # a save would silently become a different filter.
        include_archived: true)
      parsed = SV.parse(SV.body(q))
      parsed.refused.should be_empty
      parsed.query.should eq(q)
      SV.serialize(parsed.query).should eq(SV.serialize(q))
    end

    it "reads no kind line as every kind, and ignores order and blanks" do
      parsed = SV.parse("\nlines:1\n\nfind:burl\n")
      parsed.refused.should be_empty
      parsed.query.text.should eq("burl")
      parsed.query.kinds.should eq(Q::DEFAULT_KINDS)
    end

    # **This example's name is wrong and the assertion under it is
    # right, which is why it has been green over a defect.** `colour:red`
    # is the unknown key. It is in neither `refused` -- asserted here by
    # exact equality -- nor `query`, which has nowhere to hold it. So the
    # example positively establishes that an unknown key survives nowhere
    # observable, under a title claiming it is kept.
    #
    # The name is left alone on purpose: the round trip below is what
    # says the true thing, and renaming this one to match its assertion
    # would remove the only signpost pointing at the promise nobody had
    # tested. See `#.rewrite`'s "loses a line it did not generate".
    #
    # "Kept" is true in one narrow sense -- parsing writes nothing, so
    # the line is still in the file afterwards. That is the sense
    # `smart_view.cr:383` means by *"an unknown key is ignored"*, which
    # is accurate. It is not the sense `:145` means.
    it "keeps an unknown key and refuses a value it cannot read" do
      parsed = SV.parse("find:burl\ncolour:red\nkind:bodies\nlines:7\nin:abc\ntag:burl\nmatch:fuzzy")
      parsed.query.text.should eq("burl")
      parsed.query.kinds.should eq(Q::DEFAULT_KINDS)
      parsed.refused.should eq(["kind:bodies", "lines:7", "in:abc", "tag:burl", "match:fuzzy"])
    end

    it "spells kinds with the drawer's own words" do
      Kind.each do |kind|
        SV.kind_of(SV.kind_word(kind)).should eq(kind)
      end
      SV.kind_word(Kind::Body).should eq("body")
    end
  end

  describe ".rewrite" do
    # **ADR-0039's promise, asserted for the first time, and it fails.**
    #
    # `smart_view.cr:145`: *"an unknown key is kept and ignored, so a
    # file written by a build with one more clause kind than this one
    # still opens here and loses nothing on the way back."*
    #
    # Two claims in one sentence and only the first is true. **Kept and
    # ignored** is about a *read*: parsing writes nothing, so the line
    # is still in the file. **Loses nothing on the way back** is about
    # the *write*, and the write is `.rewrite`, which maps over
    # `serialize(query)` and uses `existing` only as a pool of ids keyed
    # by line text. A line `serialize` does not produce is simply not in
    # its output. A comment accurate about the first claim and silent
    # about the second reads exactly like this one.
    #
    # The line cannot even be carried by hand: `.parse` is
    # `next unless KEYS.includes?(key)`, *before* anything records it,
    # so an unknown key never reaches `Parsed#refused`. `refused`
    # collects a **known** key whose *value* will not parse. Two
    # populations, one sentence.
    #
    # **Reachable in shipped code, with no future build.** A view is a
    # note in the tree, a person can type a line into one, and the
    # comment above invites exactly that by promising the line survives.
    # One tag click runs `App#commit_view_query!` and it is gone: no
    # conflict, no refusal, nothing reported anywhere.
    #
    # The write below is a **no-op** -- the same query parsed out and
    # handed straight back, nothing added and nothing removed -- so a
    # red here cannot be read as "an edit lost an unrelated line".
    #
    # `.parse`'s own *"keeps an unknown key"* example is the reason this
    # survived: it asserts the defect and is named for the property it
    # violates, so the exact search a careful person runs returns a
    # green example with the right name and stops them.
    # **This example is weaker than ADR-0039 and a pass here is not
    # compliance.** It asserts two named lines in order. The ADR asks
    # that *any* unrecognised line keep its position and its bytes, which
    # is todo.txt's documented round trip (`parse_line(s).to_line == s`)
    # and is a property over all inputs, not a case. Nothing here
    # establishes that, and the reporting half of the ADR is not done at
    # all -- see `.rewrite`'s own note.
    it "keeps a line it did not generate, at its position, bytes intact" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        view = notes.create(nil, "Kept", body: "find:burl\ncolour:red",
          format: Burl::Note::VIEW_FORMAT)
        notes.blocks.of(view.id).map(&.text).should eq(["find:burl", "colour:red"])

        parsed = SV.parse(notes.find(view.id).not_nil!.body)
        # Neither held nor reported: the query cannot carry it and
        # `refused` never saw it.
        parsed.refused.should be_empty

        notes.set_body_lines(view.id, rewritten(notes, view.id, parsed.query))

        notes.blocks.of(view.id).map(&.text).should eq(["find:burl", "colour:red"])
      end
    end

    # **The second population, which #530's report did not name.** An
    # unknown key (`colour:red`) is skipped by `.parse` before anything
    # records it. A *known* key whose value will not parse
    # (`kind:bodies`) lands in `Parsed#refused` instead -- a different
    # route to the same place, since neither reaches the query and
    # `serialize` therefore writes neither.
    #
    # Asserted rather than assumed: `.rewrite`'s note claims it carries
    # both, and a claim in a comment with no example under it is the
    # thing that made #530 possible in the first place.
    #
    # Note the middle position. `colour:red` at the end and `kind:bodies`
    # between two clauses means a fix that appends carried lines rather
    # than replacing them would pass the example above and fail here.
    it "keeps a refused value too, not only an unknown key" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        view = notes.create(nil, "Kept", body: "find:burl\nkind:bodies\nlines:2\ncolour:red",
          format: Burl::Note::VIEW_FORMAT)

        parsed = SV.parse(notes.find(view.id).not_nil!.body)
        parsed.refused.should eq(["kind:bodies"])

        notes.set_body_lines(view.id, rewritten(notes, view.id, parsed.query))

        notes.blocks.of(view.id).map(&.text)
          .should eq(["find:burl", "kind:bodies", "lines:2", "colour:red"])
      end
    end

    # #507's editor writes here, and this is the assertion that makes it
    # worth writing: the clauses a person did not touch keep the
    # `stable_id` they had. A count is not that assertion -- the bug this
    # guards against leaves the count right and every id wrong, which is
    # exactly the shape burl-eb found on 2026-09-10 in a resolver spec
    # that asserted a parent and an icon and never the sort key.
    it "keeps the surviving clauses' ids when one is removed from the middle" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
                 Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")],
          context_lines: 2)
        view = notes.create(nil, "Kept", body: SV.body(before), format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        was.keys.should eq(["find:burl", "tag:+burl", "tag:@home", "lines:2"])

        # Drop `+burl`, the clause with two clauses under it: the two that
        # follow shift up by one line, which is precisely where
        # `#set_body`'s index equality would re-mint them.
        after = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")],
          context_lines: 2)
        notes.set_body_lines(view.id, rewritten(notes, view.id, after))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["find:burl", "tag:@home", "lines:2"])
        now["find:burl"].should eq(was["find:burl"])
        now["tag:@home"].should eq(was["tag:@home"])
        now["lines:2"].should eq(was["lines:2"])
      end
    end

    it "mints a new id for a clause that was not there, and only for that one" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        view = notes.create(nil, "Kept", body: SV.body(Q.new(text: "burl")),
          format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }

        added = Q.new(text: "burl", match: Burl::Search::Match::Regexp)
        notes.set_body_lines(view.id, rewritten(notes, view.id, added))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["find:burl", "match:regex"])
        now["find:burl"].should eq(was["find:burl"])
        was.values.should_not contain(now["match:regex"])
      end
    end

    it "hands two ids to two identical clauses rather than one id to both" do
      # A body hand-edited into a duplicate line. `#set_body_lines` would
      # refuse one id claimed twice, so the pool is consumed rather than
      # looked up -- a view that opens beats a view that is tidy.
      blocks = [
        Burl::Blocks::Block.new(id: 1_i64, note_id: 1_i64, ordinal: "a",
          text: "find:burl", rich_spans: nil, stable_id: "a" * 32),
        Burl::Blocks::Block.new(id: 2_i64, note_id: 1_i64, ordinal: "b",
          text: "find:burl", rich_spans: nil, stable_id: "b" * 32),
      ]
      seq = SV.parse(Burl::Blocks.join(blocks.map(&.text)))
      SV.rewrite(seq, Q.new(text: "burl"), blocks).should eq([{"a" * 32, "find:burl"}])
      # The same sequence with an EMPTY pool: the line still comes out,
      # it simply has no id to inherit. Since #531 that is the whole
      # difference `existing` makes -- it is the id pool and nothing
      # else.
      SV.rewrite(seq, Q.new(text: "burl"), [] of Burl::Blocks::Block)
        .should eq([{nil, "find:burl"}])
    end

    it "is what the whole-body path is not: #set_body re-mints the shifted ids" do
      # The characterisation this whole method exists for, asserted so
      # that "why not just call #set_body" has an answer a run can print.
      # If this ever goes red because `#set_body` learned to carry ids,
      # that is good news and `.rewrite` becomes redundant -- delete it
      # deliberately rather than letting this example be edited quiet.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
                 Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")])
        view = notes.create(nil, "Kept", body: SV.body(before), format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }

        after = Q.new(text: "burl",
          tags: [Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home")])
        notes.set_body(view.id, SV.body(after))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["find:burl", "tag:@home"])
        # The first line did not move and keeps its id; the one that
        # shifted up is a different clause to every other copy.
        now["find:burl"].should eq(was["find:burl"])
        now["tag:@home"].should_not eq(was["tag:@home"])
      end
    end

    # ## The new clause forms (#507)
    #
    # `.rewrite` pairs a serialised clause to the block that already
    # spells it **by exact text**, which is sound only because
    # `#serialize` is total, deterministic and order-fixed. #507 added
    # four clause forms to that output, and the four examples above
    # exercise none of them -- they use `find:`, `match:`, `tag:` and
    # `lines:` only. A pairing that holds for the old spelling and not
    # the new one fails exactly where nothing is watching, so the
    # forms are paired here rather than assumed.
    it "pairs the new clause forms by text like any other" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = Q.new(text: "burl", match: Burl::Search::Match::Regexp, case_sensitive: false,
          tags: [Burl::Search::Pair.new(key: "ike", value: "sched"),
                 Burl::Search::Priority.new(letter: 'B')] of Burl::Search::Term)
        view = notes.create(nil, "Kept", body: SV.body(before), format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        was.keys.should eq(["find:burl", "match:regex", "case:insensitive",
                            "pair:ike:sched", "prio:(B)"])

        # Drop the pair from the middle: the clauses after it shift up a
        # line, which is where a positional rewrite would re-mint them.
        after = before.without_term(Burl::Search::Pair.new(key: "ike", value: "sched"))
        notes.set_body_lines(view.id, rewritten(notes, view.id, after))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["find:burl", "match:regex", "case:insensitive", "prio:(B)"])
        now.each { |text, id| id.should eq(was[text]) }
      end
    end

    it "keeps every id when a group is edited beside its neighbours" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = Q.new(groups: [
          Burl::Search::Group.new(join: Burl::Search::Join::Any, terms: [
            Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
            Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk"),
          ] of Burl::Search::Term),
          Burl::Search::Group.new(join: Burl::Search::Join::All, terms: [
            Burl::Search::Priority.new(letter: 'B'),
          ] of Burl::Search::Term),
        ])
        view = notes.create(nil, "Kept", body: SV.body(before), format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        was.keys.should eq(["group:any:+burl @desk", "group:all:(B)"])

        # A group is one clause, so editing one changes one line. The
        # neighbour must not move -- which is the whole reason a group
        # is a line rather than a header its terms point at.
        after = before.with_join(0, Burl::Search::Join::All)
        notes.set_body_lines(view.id, rewritten(notes, view.id, after))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.keys.should eq(["group:all:+burl @desk", "group:all:(B)"])
        now["group:all:(B)"].should eq(was["group:all:(B)"])
        was.values.should_not contain(now["group:all:+burl @desk"])
      end
    end

    it "keeps every id when a row is opened, because the body does not move" do
      # The bridge between `.rewrite` and #507's empty-group rule, and
      # the case that decided it. With `#default_grouping?` counting an
      # empty group, `+ group` re-spelled every clause as a `group:`
      # line, **no line survived the pairing**, and a whole view's
      # block ids were re-minted with no conflict raised. Now `+ group`
      # is a zero-byte change and this asserts it end to end rather
      # than at the string level.
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        before = Q.new(text: "burl", tags: [
          Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
          Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home"),
        ] of Burl::Search::Term)
        view = notes.create(nil, "Kept", body: SV.body(before), format: Burl::Note::VIEW_FORMAT)
        was = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }

        opened = before.with_group
        rewritten(notes, view.id, opened).map(&.[](0)).should_not contain(nil)
        notes.set_body_lines(view.id, rewritten(notes, view.id, opened))

        now = notes.blocks.of(view.id).to_h { |b| {b.text, b.stable_id} }
        now.should eq(was)
      end
    end
  end

  # ## Groups on disk (#507 AC 3)
  #
  # One line per group, terms inside it, and **no clause referring to
  # another clause** -- the invariant the module comment argues at
  # length and the reason a group is not numbered.
  describe "groups" do
    grouped = Q.new(text: "burl", groups: [
      Burl::Search::Group.new(join: Burl::Search::Join::Any, terms: [
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk"),
      ] of Burl::Search::Term),
      Burl::Search::Group.new(join: Burl::Search::Join::All, terms: [
        Burl::Search::Pair.new(key: "ike", value: "sched"),
        Burl::Search::Priority.new(letter: 'B', exclude: true),
      ] of Burl::Search::Term),
    ])

    it "writes one line per group, with the terms inside it" do
      # A project and a context in one `any` group is a grouping the
      # default would never produce -- it separates by kind -- so this
      # query is explicitly grouped and says so on disk.
      grouped.default_grouping?.should be_false
      SV.serialize(grouped).should eq([
        "find:burl",
        "group:any:+burl @desk",
        "group:all:ike:sched -(B)",
      ])
    end

    it "round-trips a grouped body, joins and exclusions intact" do
      parsed = SV.parse(SV.body(grouped))
      parsed.refused.should be_empty
      parsed.query.should eq(grouped)
      SV.serialize(parsed.query).should eq(SV.serialize(grouped))
    end

    it "writes nothing at all for an unfilled row, so + group cannot rewrite a body" do
      # The measurement that decided this (burl-41's seat, 2026-09-11).
      # With `#default_grouping?` counting an empty group, a
      # default-grouped view gaining one open row re-spelled **every**
      # clause -- `tag:+burl ; tag:@home` became
      # `group:any:+burl ; group:any:@home ; group:any` -- and
      # `SmartView.rewrite` pairs clause text to block id byte for
      # byte, so no line survived. N clauses deleted, N created, no
      # conflict raised, and a person editing the same view elsewhere
      # loses their clause silently.
      strip = Q.new(tags: [
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "home"),
      ] of Burl::Search::Term)
      before = SV.body(strip)
      opened = strip.with_group
      # The row exists on the query, which is where an open row lives.
      opened.groups.size.should eq(3)
      opened.groups.last.terms.should be_empty
      # And `+ group` is a zero-byte change to the file.
      opened.default_grouping?.should be_true
      SV.body(opened).should eq(before)
      SV.serialize(opened).should eq(["tag:+burl", "tag:@home"])
    end

    it "drops an empty group line rather than refusing it, and never writes one back" do
      # Tolerant on the way in, silent on the way out: a hand edit or
      # an older build can carry one, it asks for nothing, and several
      # after a drain must not become several rows in a drawer.
      parsed = SV.parse("tag:+burl\ngroup:any\ngroup:all\ngroup:any")
      parsed.refused.should be_empty
      parsed.query.groups.size.should eq(1)
      parsed.query.groups.first.terms.map(&.label).should eq(["+burl"])
      SV.serialize(parsed.query).should eq(["tag:+burl"])
    end

    it "keeps an explicit grouping when a row is opened beside it" do
      # The other half: a genuinely grouped view still writes `group:`
      # lines, and the open row still writes nothing.
      grouped_open = Q.new(groups: [
        Burl::Search::Group.new(join: Burl::Search::Join::All, terms: [
          Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
          Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk"),
        ] of Burl::Search::Term),
      ]).with_group
      grouped_open.default_grouping?.should be_false
      SV.serialize(grouped_open).should eq(["group:all:+burl @desk"])
    end

    it "separates terms on whitespace, so a comma inside a tag survives" do
      # `@desk,` is a real context in this repo's demo corpus, pinned
      # across 33 render `.rules` files. A comma separator would have
      # been ambiguous on a fixture that already exists; todo.txt's own
      # token patterns are all whitespace-free, which is what makes a
      # space exact rather than merely conventional.
      commas = Q.new(groups: [
        Burl::Search::Group.new(join: Burl::Search::Join::Any, terms: [
          Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk,"),
          Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "a,b,c"),
        ] of Burl::Search::Term),
      ])
      SV.serialize(commas).should eq(["group:any:+a,b,c @desk,"])
      SV.parse(SV.body(commas)).query.should eq(commas)
      SV.parse(SV.body(commas)).refused.should be_empty
    end

    it "refuses a group whole when any token in it is unreadable" do
      # Half-reading a group produces a filter that silently asks for
      # less than the line says, which is the widening a person cannot
      # see. ADR-0039: refuse and report, never repair.
      parsed = SV.parse("find:burl\ngroup:any:+burl ???\ngroup:sometimes:+burl\ngroup:all:@desk")
      parsed.refused.should eq(["group:any:+burl ???", "group:sometimes:+burl"])
      parsed.query.groups.size.should eq(1)
      parsed.query.groups.first.join.should eq(Burl::Search::Join::All)
      parsed.query.text.should eq("burl")
    end

    it "folds a loose clause in beside group lines, losing nothing" do
      # A loose term means "the default grouping of these", so a stray
      # clause landing next to `group:` lines after a drain needs no
      # rule of its own. `Query.new(tags:, groups:)` already folds
      # them: groups as given, loose terms as one more grouping.
      parsed = SV.parse("group:all:+burl @desk\ntag:+design\nprio:(A)")
      parsed.refused.should be_empty
      parsed.query.groups.size.should eq(3)
      parsed.query.groups.first.join.should eq(Burl::Search::Join::All)
      parsed.query.tags.map(&.label).sort.should eq(["+burl", "+design", "@desk"])
      parsed.query.priorities.map(&.label).should eq(["(A)"])
    end

    it "reaches a fixed point in one pass over a mixed body" do
      # The property a mixed body actually has. It is **not** byte-
      # stable, because a query holding explicit groups is not
      # `#default_grouping?`, so re-serialising writes every group as a
      # `group:` line. Asserting the fixed point rather than the
      # stronger claim is the honest version.
      mixed = "group:all:+burl\ntag:+design"
      once = SV.body(SV.parse(mixed).query)
      once.should_not eq(mixed)
      twice = SV.body(SV.parse(once).query)
      twice.should eq(once)
      SV.parse(once).query.should eq(SV.parse(mixed).query)
    end
  end

  # ## All four case states (#507 AC 4)
  #
  # `match` and `case` are independent fields reaching four states
  # where the one cycling chip reached two, and `case:` is written
  # only when it disagrees with `match` -- because a `match:regex`
  # view already on disk carries no case line and must keep reading
  # back case-sensitive.
  describe "case" do
    it "writes case only when it disagrees with match, in all four states" do
      cases = [
        {Match::Text, false, [] of String},
        {Match::Text, true, ["case:sensitive"]},
        {Match::Regexp, true, ["match:regex"]},
        {Match::Regexp, false, ["match:regex", "case:insensitive"]},
      ]
      cases.each do |match, sensitive, expected|
        q = Q.new(text: "x", match: match, case_sensitive: sensitive)
        q.case_sensitive.should eq(sensitive)
        SV.serialize(q).should eq(["find:x"] + expected)
      end
    end

    it "round-trips all four, and turns the flag into the one regex option" do
      [{Match::Text, false}, {Match::Text, true},
       {Match::Regexp, true}, {Match::Regexp, false}].each do |match, sensitive|
        q = Q.new(text: "x", match: match, case_sensitive: sensitive)
        parsed = SV.parse(SV.body(q))
        parsed.refused.should be_empty
        parsed.query.should eq(q)
        parsed.query.case_sensitive.should eq(sensitive)
        # The single place the field becomes behaviour, so both match
        # modes read it rather than each deciding.
        parsed.query.regex_options.should eq(
          sensitive ? Regex::Options::None : Regex::Options::IGNORE_CASE)
      end
    end

    it "reads a body with no case line back under the welded default" do
      # The compatibility constraint, from disk rather than taste: a
      # `match:regex` view written before #507 has no case line.
      SV.parse("find:x\nmatch:regex").query.case_sensitive.should be_true
      SV.parse("find:x").query.case_sensitive.should be_false
    end

    it "refuses a case value it cannot read, and keeps the rest" do
      parsed = SV.parse("find:x\ncase:maybe")
      parsed.refused.should eq(["case:maybe"])
      parsed.query.case_sensitive.should be_false
    end
  end

  # ## A filter with no text at all (#507 AC 5)
  #
  # **Chips alone are a search.** "Every task tagged `+home`, across
  # the tree" is #119's cross-tree aggregation and #364's composed
  # filter, and neither types anything into the query box.
  describe "a filter-only view" do
    it "writes no find line, and is still runnable" do
      q = Q.new(tags: [
        Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "home"),
        Burl::Search::Pair.new(key: "due", value: "7d"),
        Burl::Search::PairKey.new(key: "ike"),
        Burl::Search::Priority.new(letter: 'A'),
      ] of Burl::Search::Term)
      q.text?.should be_false
      q.runnable?.should be_true
      # `ike:` under `pair:` and before `due:7d`: a wildcard writes no
      # clause key of its own, and `.term_order` gives it its own
      # bucket ahead of the whole pairs, so the ordering here is the
      # canonical one rather than the order they were passed in.
      SV.serialize(q).should eq(["tag:+home", "pair:ike:", "pair:due:7d", "prio:(A)"])
      parsed = SV.parse(SV.body(q))
      parsed.refused.should be_empty
      parsed.query.should eq(q)
      parsed.query.runnable?.should be_true
    end

    it "reads an empty body as a query with nothing to run" do
      parsed = SV.parse("")
      parsed.refused.should be_empty
      parsed.query.runnable?.should be_false
      parsed.query.kinds.should eq(Q::DEFAULT_KINDS)
      SV.serialize(parsed.query).should be_empty
    end

    it "keeps a find value verbatim, and strips every other clause's" do
      # `Query#text` is not normalised: a trailing space is a
      # legitimate substring and `Match::Regexp` makes every character
      # load-bearing. Stripping it made a query with one
      # unrepresentable -- a round trip that silently changed what a
      # saved view asked for -- and it predates #507, found by the
      # every-field round-trip property rather than by reading.
      SV.parse("find:due tomorrow ").query.text.should eq("due tomorrow ")
      SV.parse("find: leading").query.text.should eq(" leading")
      SV.parse("find:").query.text.should eq("")
      SV.body(Q.new(text: "two  spaces ")).should eq("find:two  spaces ")
      SV.parse(SV.body(Q.new(text: " x "))).query.text.should eq(" x ")
      # Every other clause is tolerant of a hand-edited space, because
      # none of their values can legitimately carry one.
      SV.parse("  kind:  titles  ").query.kinds.should eq([Kind::Titles])
      SV.parse("lines: 0 ").query.context_lines.should eq(0)
      SV.parse("group: all : +burl ").query.groups.first.join.should eq(Burl::Search::Join::All)
    end
  end

  # ## The two guards (#507)
  #
  # The round trip covers the fields its fixture happens to set, and
  # **the field nobody thought of is the only kind that matters** --
  # so the tripwire is the one that does the work. Same shape as
  # `Import::SCALAR_FIELDS`, which exists for the identical reason:
  # the thing nothing enumerates is the thing that rots.
  describe "the guards" do
    it "round-trips a query with every field non-default" do
      every = Q.new(
        # Not stripped and not folded: a trailing space is a legitimate
        # substring to search for.
        text: "due tomorrow ",
        kinds: [Kind::Body, Kind::Tags, Kind::Questions],
        match: Match::Regexp,
        # Non-default *for Regexp*, which is the half a fixture setting
        # `match:` alone would never reach.
        case_sensitive: false,
        scope: [Place.new(stable_id: "c" * 32),
                Place.new(stable_id: "d" * 32, exclude: true)],
        groups: [
          Burl::Search::Group.new(join: Burl::Search::Join::All, terms: [
            Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
            Burl::Search::Tag.new(kind: Burl::Search::TagKind::Context, name: "desk,"),
            Burl::Search::Pair.new(key: "ike", value: "sched"),
            # #519's wildcard, in the fixture rather than in an example
            # of its own: the acceptance criterion is that it survives
            # a saved view, and this is the round trip that says so.
            # Its token is `due:` -- a key with an empty value half,
            # the one spelling `.term_of` used to refuse outright,
            # which is why it needed no new clause key.
            Burl::Search::PairKey.new(key: "due"),
            Burl::Search::Priority.new(letter: 'B'),
            # Plan 369: a question state, under its own `question:` key.
            Burl::Search::Question.new(state: Burl::Search::QuestionState::Done),
            # #470: both due bounds, which share the `pair:` clause key.
            Burl::Search::DueBound.new(side: Burl::Search::DueSide::After, day: "2026-09-01"),
            Burl::Search::DueBound.new(side: Burl::Search::DueSide::Before, day: "2026-09-30", exclude: true),
          ] of Burl::Search::Term),
          Burl::Search::Group.new(join: Burl::Search::Join::Any, terms: [
            Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "old", exclude: true),
          ] of Burl::Search::Term),
        ],
        context_lines: 0,
        # #538. Non-default, so the clause is written and has to read
        # back -- a view that opted into archived notes and lost it on
        # a save would silently become a different filter.
        include_archived: true)

      parsed = SV.parse(SV.body(every))
      parsed.refused.should be_empty
      parsed.query.should eq(every)
      # Field by field as well as by equality, so a field that starts
      # comparing equal for the wrong reason still fails here.
      parsed.query.text.should eq("due tomorrow ")
      parsed.query.kinds.should eq([Kind::Body, Kind::Tags, Kind::Questions])
      parsed.query.match.should eq(Match::Regexp)
      parsed.query.case_sensitive.should be_false
      parsed.query.scope.map(&.exclude).should eq([false, true])
      parsed.query.groups.map(&.join).should eq(
        [Burl::Search::Join::All, Burl::Search::Join::Any])
      parsed.query.context_lines.should eq(0)
      parsed.query.include_archived?.should be_true
      # The wildcard by name as well as by the equality above, and as
      # a `PairKey` rather than as a `Pair` that happens to compare
      # equal: a parser that read `due:` back as `Pair(key: "due",
      # value: "")` would satisfy `#label` and nothing else.
      parsed.query.pair_keys.map(&.key).should eq(["due"])
      parsed.query.pairs.map(&.key).should eq(["ike"])
      SV.body(parsed.query).should eq(SV.body(every))

      # **An empty group is the one thing deliberately not carried**,
      # so it is asserted here rather than left as a hole in the
      # fixture. An unfilled row is not a filter; it lives on the live
      # query and does not survive a save. See the two examples above
      # for why writing one costs a whole body's block ids.
      opened = every.with_group
      opened.groups.size.should eq(3)
      SV.body(opened).should eq(SV.body(every))
      SV.parse(SV.body(opened)).query.should eq(every)
    end

    # #538's `archived:` takes exactly one value, `include`, and the
    # round trip above specs only that ACCEPT. These are the refusals:
    # anything else is refused rather than read as "yes" (ADR-0039's
    # "refuse, do not guess"). `archived:exclude` staying a refusal is
    # ruled: absent already means excluded, and a second spelling of the
    # default would be a population invented here. Each value is its own
    # example so each can go red on its own.
    {
      "archived:exclude" => "the default spelled out",
      "archived:Include" => "the right word in the wrong case",
      "archived:"        => "no value at all",
      "archived:yes"     => "a plausible junk value",
    }.each do |line, why|
      it "refuses #{line} (#{why}) and does not include archived notes" do
        parsed = SV.parse("find:needle\n#{line}")
        parsed.refused.should eq([line])
        parsed.query.include_archived?.should be_false
      end
    end

    it "fails when Query grows a field this round trip does not set" do
      # The tripwire, and it is the guard that matters. A round trip
      # only ever covers what its own fixture sets, so a field added
      # tomorrow round-trips as its default, passes, and is silently
      # dropped by the format for as long as nobody looks.
      #
      # Read off `instance_vars` rather than a hand-kept list, which is
      # the whole point: the list cannot fall behind the type. It
      # **raises naming the field** rather than failing an equality,
      # on `Import::SCALAR_FIELDS`' precedent -- a diff of two sorted
      # arrays makes the reader find the difference, and the name is
      # the only thing they need.
      carried = ["case_sensitive", "context_lines", "groups", "include_archived",
                 "kinds", "match", "scope", "text"]
      grew = query_field_names - carried
      lost = carried - query_field_names
      unless grew.empty? && lost.empty?
        raise String.build { |s|
          s << "Search::Query"
          s << " grew #{grew.join(", ")}" unless grew.empty?
          s << " and" unless grew.empty? || lost.empty?
          s << " lost #{lost.join(", ")}" unless lost.empty?
          s << ". Teach the round-trip example above how a smart view carries it, "
          s << "and SmartView.serialize how to write it only when it is not the "
          s << "default, then update this list."
        }
      end
    end
  end
end

describe "Burl::SmartView, every line represented once (#531)" do
  describe ".parse" do
    it "answers one element per body line, in body order, covering all four kinds" do
      body = Burl::Blocks.join([
        "find:burl",       # read into the query
        "colour:red",      # a key this build does not know
        "kind:bodies",     # a key it knows, a value it cannot read
        "",                # blank
        "just some prose", # no `:` at all
      ])
      parsed = SV.parse(body)
      parsed.elements.map(&.source).should eq(
        ["find:burl", "colour:red", "kind:bodies", "", "just some prose"])
      parsed.elements.map(&.index).should eq([0, 1, 2, 3, 4])
      parsed.elements.map(&.kind).should eq([
        SV::ElementKind::Clause,
        SV::ElementKind::UnknownKey,
        SV::ElementKind::UnreadableValue,
        SV::ElementKind::NotAClause,
        SV::ElementKind::NotAClause,
      ])
    end

    it "reports both populations and tells them apart" do
      # ADR-0039's reporting half. Before #531 `colour:red` reached
      # nothing at all -- `.parse` skipped an unknown key before
      # anything recorded it -- so only half of this was answerable.
      parsed = SV.parse(Burl::Blocks.join(["find:burl", "colour:red", "kind:bodies"]))
      parsed.unknown_keys.should eq(["colour:red"])
      parsed.refused.should eq(["kind:bodies"])
      parsed.gaps.map(&.source).should eq(["colour:red", "kind:bodies"])
      # **`#gaps` is filtered, so its array positions are not line
      # numbers.** `index` is, which is why the element stores one: a
      # mark in the margin has to know which line to sit beside.
      parsed.gaps.map(&.index).should eq([1, 2])
    end

    it "counts an empty group as a clause, because serialize owns whether it comes back" do
      # The branch an element model gets wrong: `group:any` parses, is
      # deliberately kept out of the query, and is never written back.
      # Classing it as a carried line would preserve a row the grammar
      # has decided says nothing -- and several of them arrive after a
      # drain, which is the case #507 ruled on.
      parsed = SV.parse(Burl::Blocks.join(["find:burl", "group:any"]))
      parsed.elements.map(&.kind).should eq(
        [SV::ElementKind::Clause, SV::ElementKind::Clause])
      parsed.gaps.should be_empty
    end
  end

  describe ".rewrite" do
    it "reproduces an unsupported line from the parse result with no blocks at all" do
      # **The acceptance criterion, and the one property that separates
      # the grammar from the side channel.** Before #531 an unrecognised
      # line survived a write because `.rewrite` happened to be handed
      # the note's blocks and re-parsed them; any writer not given them
      # reintroduced #530. Here `existing` is EMPTY -- there is no id
      # pool and no second copy of the body -- and the line still comes
      # back, at its position, byte for byte, because the parse result
      # represents it.
      parsed = SV.parse(Burl::Blocks.join(["find:burl", "colour:red"]))
      SV.rewrite(parsed, parsed.query, [] of Burl::Blocks::Block)
        .should eq([{nil, "find:burl"}, {nil, "colour:red"}])
    end

    it "keeps a carried line's position relative to the clauses around it, with no blocks" do
      parsed = SV.parse(Burl::Blocks.join(["find:burl", "colour:red", "lines:2"]))
      SV.rewrite(parsed, parsed.query, [] of Burl::Blocks::Block)
        .map(&.[](1)).should eq(["find:burl", "colour:red", "lines:2"])
    end

    it "carries a blank line and a line that is not a clause at all" do
      # Not gaps -- nothing promised to understand them -- but bytes and
      # position are the ADR's claim about every line, not only the
      # interesting ones.
      parsed = SV.parse(Burl::Blocks.join(["find:burl", "", "just some prose"]))
      SV.rewrite(parsed, parsed.query, [] of Burl::Blocks::Block)
        .map(&.[](1)).should eq(["find:burl", "", "just some prose"])
    end

    it "writes no blank line for a view whose body was empty" do
      # `Blocks.split("")` answers `[""]`, so a naive element per split
      # line puts a blank above the clauses of any view rewritten from
      # an empty body. The old `.rewrite` could not have this bug: it
      # walked the note's blocks, and an empty note has none.
      #
      # **Found by a mutation aimed at something else.** Reverting the
      # sequence source to the blocks made an unrelated example fail
      # with a leading `{nil, ""}`, which was the mutation's artefact
      # and this defect's signature at the same time.
      parsed = SV.parse("")
      parsed.elements.should be_empty
      SV.rewrite(parsed, Q.new(text: "burl"), [] of Burl::Blocks::Block)
        .should eq([{nil, "find:burl"}])
    end

    it "still carries a blank line that is inside a body" do
      # The other side of the guard above: emptiness is not a line, a
      # blank between two clauses is.
      parsed = SV.parse(Burl::Blocks.join(["find:burl", "", "lines:2"]))
      parsed.elements.map(&.kind).should eq([
        SV::ElementKind::Clause, SV::ElementKind::NotAClause, SV::ElementKind::Clause,
      ])
    end
  end
end
