require "./spec_helper"

# The filter set, specced with no database in sight -- which is the
# point of it. The engine spec in `ui/` needs a real `.burl` because
# it runs searches; nothing here does, because a `Query` is data.
#
# What these assert is mostly **normalisation and equality**, and that
# is not tidiness: #500 serialises this object into the merkle, so two
# filter sets that mean one search have to *be* one value or the same
# smart view saved twice is a conflict about nothing.
private alias Q = Burl::Search::Query
private alias Kind = Burl::Search::Kind
private alias Match = Burl::Search::Match
private alias Tag = Burl::Search::Tag
private alias TagKind = Burl::Search::TagKind
private alias Place = Burl::Search::Place
private alias Pair = Burl::Search::Pair
private alias Priority = Burl::Search::Priority
private alias Group = Burl::Search::Group
private alias Join = Burl::Search::Join
private alias Term = Burl::Search::Term
private alias PairKey = Burl::Search::PairKey

# The members of `Search::Term`, read off the union itself. In a method
# because a macro at top-level scope runs before types are resolved, the
# same reason `query_field_names` is one in `smart_view_spec.cr`.
private def term_member_names : Array(String)
  {{ Burl::Search::Term.union_types.map(&.name.stringify) }}
end

describe Burl::Search::Query do
  describe "normalisation" do
    it "makes two filter sets that mean the same search equal" do
      a = Q.new(text: "invoice",
        kinds: [Kind::Tasks, Kind::Titles],
        scope: [Place.new("bbb"), Place.new("aaa")],
        tags: [Tag.new(TagKind::Context, "home"), Tag.new(TagKind::Project, "work")])
      b = Q.new(text: "invoice",
        kinds: [Kind::Titles, Kind::Tasks],
        scope: [Place.new("aaa"), Place.new("bbb")],
        tags: [Tag.new(TagKind::Project, "work"), Tag.new(TagKind::Context, "home")])
      a.should eq(b)
      a.hash.should eq(b.hash)
    end

    it "keeps kinds in declaration order, deduped" do
      Q.new(kinds: [Kind::Tags, Kind::Body, Kind::Tags, Kind::Titles]).kinds
        .should eq([Kind::Titles, Kind::Body, Kind::Tags])
    end

    it "keeps one scope entry per stable id, sorted" do
      Q.new(scope: [Place.new("ccc"), Place.new("aaa"), Place.new("ccc")]).scope
        .map(&.stable_id).should eq(["aaa", "ccc"])
    end

    it "resolves a subtree that is both included and excluded as excluded" do
      # A contradiction only a UI bug or a hand-edited saved view can
      # produce, so it needs a rule rather than a raise -- and the two
      # answers are not symmetric: showing a subtree somebody hid puts
      # text on screen they excluded on purpose.
      query = Q.new(scope: [Place.new("aaa"), Place.new("aaa", exclude: true)])
      query.scope.should eq([Place.new("aaa", exclude: true)])
      query.includes.should be_empty
      query.excludes.map(&.stable_id).should eq(["aaa"])
    end

    it "treats +home and @home as two different chips" do
      query = Q.new(tags: [Tag.new(TagKind::Context, "home"), Tag.new(TagKind::Project, "home")])
      query.tags.map(&.label).should eq(["+home", "@home"])
    end

    it "clamps context lines into 0..2" do
      Q.new(context_lines: -1).context_lines.should eq(0)
      Q.new(context_lines: 9).context_lines.should eq(2)
      Q.new.context_lines.should eq(Burl::Search::DEFAULT_CONTEXT_LINES)
    end

    it "leaves the query text exactly as typed" do
      # Not stripped and not folded: a trailing space is a legitimate
      # substring, and every character of a regex is load-bearing.
      Q.new(text: "  two words ").text.should eq("  two words ")
    end

    it "does not mutate the DEFAULT_KINDS constant it defaults to" do
      # `Array#to_a` returns self, so the copy that makes the
      # constructor's `sort_by!` safe is the non-bang `uniq` in front
      # of it -- and `burl-lint` demands that `sort_by!`
      # (Performance/ChainedCallWithNoBang). Two rules aimed at one line
      # from opposite sides, so this pins the outcome: drop the `uniq`
      # and the bang reorders the shared constant in place, for every
      # later query, in a way no other spec would show.
      Q.new
      Q::DEFAULT_KINDS.should eq([Kind::Titles, Kind::Body, Kind::Tasks, Kind::Tags])
    end
  end

  describe "#runnable?" do
    it "is false for a query nobody has typed anything into" do
      Q.new.runnable?.should be_false
    end

    it "is true for text alone" do
      Q.new(text: "a").runnable?.should be_true
    end

    it "is true for chips alone" do
      # #119's "every task tagged +home, across the tree" types nothing
      # into the query box, and note 81 section 7 says this absorbs it.
      Q.new(tags: [Tag.new(TagKind::Project, "home")]).runnable?.should be_true
    end

    it "stays runnable with every kind switched off" do
      # A state the toggles can reach. It resolves to "no hits, and
      # here is the widening" rather than to a refusal.
      Q.new(text: "a", kinds: [] of Kind).runnable?.should be_true
    end
  end

  describe "#task_only? and the context-lines control" do
    it "greys the control out when every kind is a task kind" do
      Q.new(kinds: [Kind::Tasks]).context_lines_apply?.should be_false
      Q.new(kinds: [Kind::Tasks, Kind::Tags]).context_lines_apply?.should be_false
    end

    it "leaves it live as soon as a document kind is on" do
      Q.new(kinds: [Kind::Tasks, Kind::Body]).context_lines_apply?.should be_true
      Q.new(kinds: [Kind::Titles]).context_lines_apply?.should be_true
    end

    it "is not 'tasks alone' for a query with no kinds at all" do
      Q.new(kinds: [] of Kind).task_only?.should be_false
    end

    it "emits no context lines while the control is greyed, without forgetting the setting" do
      query = Q.new(kinds: [Kind::Tasks], context_lines: 2)
      query.effective_context_lines.should eq(0)
      # ...and turning a document kind back on restores what was
      # chosen, rather than resetting to the default.
      query.copy_with(kinds: [Kind::Tasks, Kind::Body]).effective_context_lines.should eq(2)
    end
  end

  describe "#pattern_error" do
    it "is nil for a text query, whatever it contains" do
      Q.new(text: "[", match: Match::Text).pattern_error.should be_nil
      Q.new(text: "[", match: Match::Text).pattern.should be_nil
    end

    it "names the reason a pattern will not compile" do
      reason = Q.new(text: "[", match: Match::Regexp).pattern_error
      reason.should_not be_nil
      reason.not_nil!.should_not be_empty
    end

    it "compiles a good pattern" do
      Q.new(text: "s.l", match: Match::Regexp).pattern_error.should be_nil
      Q.new(text: "s.l", match: Match::Regexp).pattern.should_not be_nil
    end
  end

  describe "#copy_with" do
    it "replaces only what it is given" do
      base = Q.new(text: "a", kinds: [Kind::Body], match: Match::Regexp,
        scope: [Place.new("aaa")], tags: [Tag.new(TagKind::Project, "work")],
        context_lines: 2)
      base.copy_with(text: "b").should eq(base.copy_with(text: "b"))
      base.copy_with(text: "b").kinds.should eq([Kind::Body])
      base.copy_with(text: "b").scope.should eq([Place.new("aaa")])
    end

    it "can empty a collection, which is what a widening needs" do
      base = Q.new(text: "a", scope: [Place.new("aaa")], tags: [Tag.new(TagKind::Project, "w")])
      base.copy_with(scope: [] of Place).scoped?.should be_false
      base.copy_with(tags: [] of Tag).tags.should be_empty
    end

    it "normalises what it is handed, like the constructor" do
      Q.new.copy_with(kinds: [Kind::Tags, Kind::Titles]).kinds
        .should eq([Kind::Titles, Kind::Tags])
    end
  end

  describe "scope sides" do
    it "reads an exclude-only scope as 'everywhere but here', not 'nowhere'" do
      query = Q.new(text: "a", scope: [Place.new("aaa", exclude: true)])
      query.scoped?.should be_true
      query.includes.should be_empty
      query.excludes.size.should eq(1)
    end
  end

  # ## Every verb, called, because an uncalled one is not checked
  #
  # This block exists for a reason stronger than coverage. Crystal
  # never type-checks a method nothing calls, so all five verbs #507
  # added shipped with **three** defects that four green spec files
  # could not see: an undefined `NO_TERMS`, an `Array#reject` with no
  # block, and a `#with_group` the constructor undid. The first two
  # are compile errors that would have surfaced in whichever lane
  # wired the drawer, which is the worst place to meet them.
  #
  # So the guard is not "these verbs behave"; it is **these verbs are
  # reachable at all**. Every one of the nine overloads is called
  # below, and that alone is what a green run now proves. It is the
  # same fact as `app_*.cr` not being in the spec binary's require
  # graph, met from the backend side, and the same shape as
  # `Import::SCALAR_FIELDS`: the thing nothing enumerates is the
  # thing that rots.
  describe "the drawer's verbs (#507)" do
    project = Tag.new(kind: TagKind::Project, name: "burl")
    context = Tag.new(kind: TagKind::Context, name: "desk")
    pair = Pair.new(key: "ike", value: "sched")
    pair_key = PairKey.new(key: "due")
    priority = Priority.new(letter: 'B')
    question = Burl::Search::Question.new(state: Burl::Search::QuestionState::Open)
    due_after = Burl::Search::DueBound.new(side: Burl::Search::DueSide::After, day: "2026-09-01")
    grouped = Q.new(text: "x", tags: [project, pair, priority] of Term)

    it "reaches all nine overloads" do
      # One example that calls every verb. If a verb is renamed or
      # loses a caller, this stops compiling -- which is the whole
      # point, and is why they are here together rather than spread
      # over nine examples that could each be deleted alone.
      grouped.with_term(context).should be_a(Q)
      grouped.with_term(0, context).should be_a(Q)
      grouped.without_term(project).should be_a(Q)
      grouped.without_term(0, project).should be_a(Q)
      grouped.with_join(0, Join::All).should be_a(Q)
      grouped.with_group.should be_a(Q)
      grouped.with_exclusion(project, true).should be_a(Q)
      grouped.with_exclusion(0, project, true).should be_a(Q)
    end

    it "flips a term's exclusion in place, where a composition would collapse the group" do
      # Paul's right-click, and the reason it is a verb rather than
      # `without_term` then `with_term`: excluding the only term in a
      # group makes `#without_term` drop that group, every later index
      # shifts down, and the re-added term lands in whichever group now
      # sits at that index -- acquiring a join nobody chose.
      two = Q.new(groups: [
        Group.new(join: Join::Any, terms: [project] of Term),
        Group.new(join: Join::All, terms: [context] of Term),
      ])
      composed = two.without_term(0, project).with_term(0, Tag.new(kind: TagKind::Project, name: "burl", exclude: true))
      composed.groups.size.should eq(1)
      composed.groups.first.join.should eq(Join::All)

      flipped = two.with_exclusion(0, project, true)
      flipped.groups.size.should eq(2)
      flipped.groups.map(&.join).should eq([Join::Any, Join::All])
      flipped.groups.first.terms.map(&.exclude).should eq([true])
      flipped.groups.last.terms.should eq([context])
      flipped.with_exclusion(0, project, false).should eq(two)
    end

    it "keeps a chip strip default-grouped when a chip is right-clicked" do
      # Without a group named the grouping re-defaults, which it must:
      # the default puts includes in per-kind `Any` groups and every
      # exclusion in one `All` group, so a flip *moves* the term. If it
      # were replaced where it sat, the query would stop being
      # `#default_grouping?` and the saved view would start writing
      # `group:` lines because somebody right-clicked a chip.
      strip = Q.new(tags: [project, context] of Term)
      strip.default_grouping?.should be_true
      flipped = strip.with_exclusion(project, true)
      flipped.default_grouping?.should be_true
      flipped.groups.map(&.join).should eq([Join::Any, Join::All])
      flipped.groups.last.terms.map(&.label).should eq(["+burl"])
      flipped.groups.last.terms.map(&.exclude).should eq([true])
      flipped.with_exclusion(project, false).should eq(strip)
      # And the serialised view stays a chip strip on disk.
      # Includes first, by kind; every exclusion in the trailing `All`
      # group -- so the flipped chip moves to the end of the body too.
      Burl::SmartView.serialize(flipped).should eq(["tag:@desk", "tag:-+burl"])
    end

    it "leaves a flip alone when the index is out of range or the term is absent" do
      grouped.with_exclusion(9, project, true).should eq(grouped)
      absent = Tag.new(kind: TagKind::Project, name: "nothing")
      grouped.with_exclusion(absent, true).should eq(grouped)
      grouped.with_exclusion(0, absent, true).should eq(grouped)
    end

    it "flips every member of the Term union, not only a tag" do
      # On loan from the group-rows lane, which asked what deleting its
      # interim `toggle_term_exclude` would stop testing before deleting
      # it -- **a deletion is a coverage probe too**, and the question
      # is what stops being tested rather than what stops compiling.
      #
      # Its report was that `Query.term_with_exclusion`'s `Pair` and
      # `Priority` arms were unexercised. Measured, that is not quite
      # true and the truth is worse: each arm is covered by exactly
      # **one** example, and neither is about this verb or this union.
      # Breaking the `Pair` arm fails only `search_spec.cr`'s header
      # example; breaking the `Priority` arm fails only
      # `smart_view_spec.cr`'s group serialisation. Both are single
      # points of coverage sitting in specs about other subjects, so
      # either one is a deletion away from going silently uncovered --
      # which is the shape the lane reported, one level further in.
      # Its own query rather than `grouped`, which holds three of the
      # four: a `with_exclusion` naming a term the query does not hold
      # is a **no-op** by the example directly above, so running this
      # against `grouped` would have reported the `PairKey` arm green
      # while never reaching it. The failure mode of the fixture is the
      # same one this example exists to catch.
      every = Q.new(text: "x", tags: [project, pair, pair_key, priority, question, due_after] of Term)
      [project, pair, pair_key, priority, question, due_after].each do |term|
        flipped = every.with_exclusion(term, true)
        flipped.terms.find { |held| Q.term_key(held) == Q.term_key(term) }
          .should_not be_nil
        held = flipped.terms.find! { |t| Q.term_key(t) == Q.term_key(term) }
        held.exclude.should be_true
        held.label.should eq(term.label)
        # And back, to the value it started as rather than to something
        # that merely compares equal on one field.
        flipped.with_exclusion(term, false).terms
          .find! { |t| Q.term_key(t) == Q.term_key(term) }.should eq(term)
      end
    end

    it "flips every member inside a named group, keeping the group" do
      one = Q.new(groups: [Group.new(join: Join::All, terms: [pair, pair_key, priority, context, question, due_after] of Term)])
      [pair, pair_key, priority, context, question, due_after].each do |term|
        flipped = one.with_exclusion(0, term, true)
        flipped.groups.size.should eq(1)
        flipped.groups.first.join.should eq(Join::All)
        flipped.groups.first.terms.size.should eq(6)
        flipped.groups.first.terms.find! { |t| Q.term_key(t) == Q.term_key(term) }
          .exclude.should be_true
        # The other two are untouched, which is what "in place" means.
        flipped.groups.first.terms.count(&.exclude).should eq(1)
      end
    end

    it "fails when the Term union grows a member these examples do not flip" do
      # The macro tripwire's shape, pointed at the union rather than at
      # `Query`'s fields, and for the identical reason: a verb spec
      # covers only the members its fixture passes, so the member added
      # tomorrow is flipped by nothing and nobody notices. I hit this
      # shape twice in one lane and was caught the second time by
      # somebody else's habit rather than by a guard.
      flipped = ["Burl::Search::Tag", "Burl::Search::Pair",
                 "Burl::Search::PairKey", "Burl::Search::Priority",
                 "Burl::Search::Question", "Burl::Search::DueBound"]
      grew = term_member_names - flipped
      lost = flipped - term_member_names
      unless grew.empty? && lost.empty?
        raise String.build { |s|
          s << "Search::Term"
          s << " grew #{grew.join(", ")}" unless grew.empty?
          s << " and" unless grew.empty? || lost.empty?
          s << " lost #{lost.join(", ")}" unless lost.empty?
          s << ". Teach the two #with_exclusion examples above to flip it, "
          s << "SmartView.term_key and .term_token to spell it, and the round-trip "
          s << "in smart_view_spec.cr to carry it, then update this list."
        }
      end
    end

    it "places a term by its kind when no group is named, and in the group when one is" do
      # The two overloads are not sugar. `grouped` is default-grouped,
      # so group 0 is the projects group; an `@context` added without
      # a group belongs in its own, and added *to group 0* belongs in
      # the projects group because that is what the caller said.
      by_kind = grouped.with_term(context)
      by_kind.groups.size.should eq(4)
      by_kind.tags.should contain(context)
      by_kind.default_grouping?.should be_true

      by_index = grouped.with_term(0, context)
      by_index.groups.size.should eq(3)
      by_index.groups.first.terms.map(&.label).should eq(["+burl", "@desk"])
      by_index.default_grouping?.should be_false
    end

    it "drops a group a removal empties, and keeps one the caller made empty" do
      # Two opposite answers to "may a group hold nothing", and both
      # are deliberate. A group emptied *by a removal* is gone -- the
      # person took its last chip out. A group created empty by
      # `#with_group` stays, because it is the row `+ group` just
      # drew and the person is reaching for the completion.
      grouped.without_term(pair).groups.size.should eq(2)
      grouped.without_term(1, pair).groups.size.should eq(2)

      made = grouped.with_group
      made.groups.size.should eq(4)
      made.groups.last.terms.should be_empty
      # An empty group is not a filter, so it cannot make a query
      # runnable and cannot exclude anything -- `Search.group_passes?`
      # returns true for it, and says so naming this verb.
      made.runnable?.should be_true
      Q.new.with_group.runnable?.should be_false
    end

    it "flips one group's join and leaves its neighbours alone" do
      flipped = grouped.with_join(1, Join::All)
      flipped.groups.map(&.join).should eq([Join::Any, Join::All, Join::Any])
      flipped.terms.should eq(grouped.terms)
      flipped.default_grouping?.should be_false
    end

    it "removes a group by index" do
      grouped.without_group(1).groups.size.should eq(2)
      grouped.without_group(1).pairs.should be_empty
      grouped.without_group(1).tags.should eq([project])
    end

    it "treats an out-of-range index as a no-op, not a raise" do
      # An index is a drawn row, and a row gone by the time the click
      # lands is the ordinary race rather than a programming error.
      grouped.with_term(9, context).should eq(grouped)
      grouped.without_term(9, project).should eq(grouped)
      grouped.with_join(9, Join::All).should eq(grouped)
      grouped.without_group(9).should eq(grouped)
      grouped.with_term(-1, context).should eq(grouped)
    end

    it "answers the serialiser and the drawer separately, and they are not negations" do
      # The whole truth table, because the interesting row is the one
      # where **both are true** and a reader who assumes they are
      # complementary writes the defect this pair exists to stop.
      strip = Q.new(tags: [project, context] of Term)
      opened = strip.with_group
      handmade = Q.new(groups: [Group.new(join: Join::All, terms: [project, context] of Term)])

      {strip, opened}.each(&.default_grouping?.should(be_true))
      handmade.default_grouping?.should be_false

      strip.grouped_by_hand?.should be_false
      {opened, handmade}.each(&.grouped_by_hand?.should(be_true))

      # An empty query is neither, which is the degenerate row.
      Q.new.default_grouping?.should be_true
      Q.new.grouped_by_hand?.should be_false
    end

    it "keeps an open row when a chip beside it is right-clicked" do
      # The defect the drawer's predicate exists to stop, asserted as
      # the gesture rather than as the predicate. Choosing the overload
      # off `#default_grouping?` takes the no-group one, which
      # re-defaults the grouping and **deletes the unfilled row**.
      opened = Q.new(tags: [project, context] of Term).with_group
      opened.groups.size.should eq(3)

      # What a caller reading the serialiser's predicate would do.
      opened.with_exclusion(project, true).groups.size.should eq(2)
      # What one reading the drawer's predicate does instead: name the
      # group the chip is actually in, and the row survives.
      opened.grouped_by_hand?.should be_true
      kept = opened.with_exclusion(0, project, true)
      kept.groups.size.should eq(3)
      kept.groups.last.terms.should be_empty
      kept.groups.first.terms.map(&.exclude).should eq([true])
    end
    it "materialises the default grouping so #groups is always the truth" do
      # The pre-#507 rule, as a grouping: one `Any` group per kind of
      # included term, and **one `All` group for every exclusion**.
      # The exclusions are the half that would silently widen every
      # query -- `-+home -+work` means neither, so OR-ing them would
      # make it "lacks home or lacks work", which almost every task
      # satisfies.
      excluded = Q.new(tags: [
        Tag.new(kind: TagKind::Project, name: "home", exclude: true),
        Tag.new(kind: TagKind::Project, name: "work", exclude: true),
      ] of Term)
      excluded.groups.size.should eq(1)
      excluded.groups.first.join.should eq(Join::All)
      excluded.groups.first.terms.map(&.label).should eq(["+home", "+work"])
      excluded.default_grouping?.should be_true
    end

    it "derives tags, pairs and priorities from the one storage" do
      # No flat list, so a term cannot be in it and absent from the
      # groups. That is the failure having both would have built in.
      grouped.terms.size.should eq(3)
      grouped.tags.should eq([project])
      grouped.pairs.should eq([pair])
      grouped.priorities.should eq([priority])
      grouped.terms.map(&.label).should eq(["+burl", "ike:sched", "(B)"])
    end
  end

  describe Burl::Search::Tag do
    it "writes the sigil only for people to read" do
      Tag.new(TagKind::Project, "home").label.should eq("+home")
      Tag.new(TagKind::Context, "home").label.should eq("@home")
      # The stored name stays bare, which is what `Tasks#all(project:)`
      # takes and what `TodoLine#projects` holds.
      Tag.new(TagKind::Project, "home").name.should eq("home")
    end
  end

  describe "the source file" do
    it "requires nothing at all" do
      # The property #491 asks for, asserted rather than promised, on
      # `serve_require_spec.cr`'s precedent: a guarantee that holds by
      # construction stops holding the day somebody adds a line, and
      # only a spec notices. A type that reached for `json`, for `db`,
      # or for another file in this shard would have to be reshaped
      # before #500 could commit it into the merkle -- and the reach
      # that does the damage is the convenient one somebody adds
      # later, not one anybody would put here on purpose.
      #
      # Read off the source rather than off the type system, because a
      # spec suite requires everything and so can never observe what
      # one file left out.
      source = File.read(File.join(__DIR__, "..", "src", "burl", "search_query.cr"))
      source.lines.select(&.match(/^\s*require\b/)).should be_empty
    end

    it "is reached by a plain require of the shard" do
      # The other half. A file nothing requires is a file the UI shard
      # cannot see, and the failure would surface as a compile error
      # in whichever lane wires the drawer rather than here.
      entry = File.read(File.join(__DIR__, "..", "src", "burl.cr"))
      entry.should match(/^require "\.\/burl\/search_query"$/m)
    end
  end
end
