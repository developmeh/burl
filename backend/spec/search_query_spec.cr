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

    it "does not mutate the ALL_KINDS constant it defaults to" do
      # `Array#to_a` returns self, so the copy that makes the
      # constructor's `sort_by!` safe is the non-bang `uniq` in front
      # of it -- and `burl-lint` demands that `sort_by!`
      # (Performance/ChainedCallWithNoBang). Two rules aimed at one line
      # from opposite sides, so this pins the outcome: drop the `uniq`
      # and the bang reorders the shared constant in place, for every
      # later query, in a way no other spec would show.
      Q.new
      Q::ALL_KINDS.should eq([Kind::Titles, Kind::Body, Kind::Tasks, Kind::Tags])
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
