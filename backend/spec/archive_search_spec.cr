require "./spec_helper"
require "../src/burl"

# #538, after Paul's redesign: **search returns archived notes rather
# than hiding them, and groups them below the live ones.**
#
# The first shape of this lane excluded archived rows outright. That is
# not what shipped: an archived note is *data* -- a compacted fact,
# settled rather than evolving, with its history collapsed -- so it
# stays reachable and stays in the answer. What it loses is the lead.
# Every row carries a flag and live rows come first, so the app and the
# MCP section on one field instead of consuming two collections.
#
# **The fixture is built so alphabetical order and archived order
# disagree.** "Aged" sorts before "Current", so a query that dropped
# `ORDER BY archived` would put the archived note first and the
# ordering assertion below would catch it. A fixture whose two titles
# happen to sort the right way already cannot tell the two orderings
# apart -- which is the trap, because that is the fixture anybody
# writes first.

private alias Q = Burl::Search::Query

private def with_one_of_each(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    # **Created archived-first on purpose.** Both orderings this file
    # asserts -- the notebook order `Notes#all` produces and the
    # `ORDER BY title` the SQL would fall back to -- put "Aged" FIRST.
    # So the live-first result below is produced by the archiving rule
    # and by nothing else, and a fixture created the other way round
    # would pass with that rule deleted.
    stale = notes.create(nil, "Aged rations", body: "pemmican here")
    live = notes.create(nil, "Current rations", body: "pemmican here")
    Burl::Archive.archive!(notes, stale.id)
    # Setup control. Nothing else in this suite has an archived row, so
    # if the transition silently did nothing every assertion below
    # would be about two live notes and would pass for that reason.
    notes.find(stale.id).not_nil!.archived?.should be_true
    notes.find(live.id).not_nil!.archived?.should be_false
    yield notes, live, stale
  end
end

describe "#538: search returns archived notes, grouped after the live ones" do
  describe Burl::Search do
    it "returns both, flags each, and puts the live one first" do
      sections = [] of Burl::Search::Section
      with_one_of_each do |notes, _, _|
        sections = Burl::Search.run(notes, Q.new(text: "pemmican")).sections
      end

      # Returned, not dropped -- the half the first design got wrong.
      sections.map(&.title).should eq(["Current rations", "Aged rations"])
      # Flagged, and in both directions: a classifier that answered
      # `false` for everything passes the first of these and not the
      # second, and one that answered `true` passes the second only.
      sections.map(&.archived).should eq([false, true])
    end

    it "keeps the archived note behind the live one even when it sorts first" do
      with_one_of_each do |notes, _, stale|
        titles = Burl::Search.run(notes, Q.new(text: "pemmican")).sections.map(&.title)
        titles.first.should eq("Current rations")

        # The control, and it is the ordering rather than the flag: undo
        # the archiving and the order INVERTS, because both fallbacks
        # put "Aged rations" first. So live-first above is the rule
        # doing it, not the notebook order and not the alphabet.
        notes.set_archived(stale.id, false)
        after = Burl::Search.run(notes, Q.new(text: "pemmican")).sections
        after.map(&.title).should eq(["Aged rations", "Current rations"])
        after.map(&.archived).should eq([false, false])
      end
    end

    # A scope naming the Archive section returns the archived note,
    # because nothing is being filtered -- it is the only note in that
    # subtree, so it leads by default.
    it "finds an archived note when the search is scoped into Archive" do
      with_one_of_each do |notes, _, _|
        section = notes.archive_section!
        document = Burl::Search.run(notes, Q.new(text: "pemmican",
          scope: [Burl::Search::Place.new(section.stable_id)]))
        document.sections.map(&.title).should eq(["Aged rations"])
        document.sections.map(&.archived).should eq([true])
      end
    end
  end

  # `burl_search`'s three modes go through `Notes` directly rather than
  # through `Search.run`, so the flag reaching one says nothing about
  # the other. Each mode is driven.
  describe Burl::Notes do
    it "carries the flag and the grouping through the full-text mode" do
      with_one_of_each do |notes, _, _|
        hits = notes.search("pemmican")
        hits.map(&.title).should eq(["Current rations", "Aged rations"])
        hits.map(&.archived).should eq([false, true])
      end
    end

    it "carries the flag and the grouping through the substring mode" do
      with_one_of_each do |notes, _, _|
        rows = notes.search_like("pemmican")
        rows.map(&.[1]).should eq(["Current rations", "Aged rations"])
        rows.map(&.[2]).should eq([false, true])
      end
    end

    it "carries the flag and the grouping through the regexp mode" do
      with_one_of_each do |notes, _, _|
        rows = notes.search_regexp("pemm.can")
        rows.map(&.[1]).should eq(["Current rations", "Aged rations"])
        rows.map(&.[2]).should eq([false, true])
      end
    end

    # The title mode matches on titles alone, which is the arm the
    # other three cannot cover: a flag read off the wrong row, or an
    # ordering that only holds when the match came from the body, shows
    # up here and nowhere else.
    it "carries the flag and the grouping through the titles mode" do
      with_one_of_each do |notes, _, _|
        rows = notes.search_titles_like("rations")
        rows.map(&.[1]).should eq(["Current rations", "Aged rations"])
        rows.map(&.[2]).should eq([false, true])
      end
    end
  end

  # `Document#archived_band?` -- the fact the app's band and the MCP's
  # grouping both read, so neither has to re-derive the rule.
  describe "the archived band predicate" do
    it "is true when an archived match is in the answer" do
      with_one_of_each do |notes, _, _|
        document = Burl::Search.run(notes, Q.new(text: "pemmican"))
        document.sections.map(&.archived).should eq([false, true])
        document.archived_band?.should be_true
      end
    end

    # The arm that stops it being `sections.any?` wearing a better
    # name: a search that matches only live notes must not ask for a
    # band, and one that matches nothing at all must not either.
    it "is false when nothing archived matched" do
      with_one_of_each do |notes, live, _|
        notes.rename(live.id, "Only this one")
        # A word carried by the live note alone.
        document = Burl::Search.run(notes, Q.new(text: "Only"))
        document.sections.map(&.title).should eq(["Only this one"])
        document.archived_band?.should be_false

        Burl::Search.run(notes, Q.new(text: "nothingmatchesthis"))
          .archived_band?.should be_false
      end
    end

    # And the third state, which is the one a band drawn from the wrong
    # premise gets wrong: archived matches present *and* live ones
    # present is still a band, but archived matches present with NO
    # live ones is a band too. A reader that keyed on "are there live
    # results to put a band under" would fail this one.
    it "is true when every match is archived" do
      with_one_of_each do |notes, live, _|
        notes.rename(live.id, "Unrelated")
        notes.set_body(live.id, "nothing here")
        document = Burl::Search.run(notes, Q.new(text: "pemmican"))
        document.sections.map(&.archived).should eq([true])
        document.archived_band?.should be_true
      end
    end
  end
end
