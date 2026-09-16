require "./spec_helper"
require "../src/burl"

require "../src/burl/mcp"
# #538's last criterion: **search leaves archived notes out unless a
# query opts in, and an opted-in answer groups them after the live
# ones.**
#
# Paul's ruling, and the wording is the whole of it: *"I should be able
# to include archived notes but they should be distinctly labelled or
# sectioned for clarity."* Able to include -- so the default is
# exclusion, and opting in returns both rather than only the archived.
#
# **This file asserted the opposite two commits ago**, and the examples
# were rewritten in the commit that changed the default rather than
# after it. A commit that changes behaviour and leaves an executable
# statement of the old behaviour green is how #507's filter-picker bug
# survived weeks.
#
# **The fixture is built so both fallbacks disagree with the right
# answer.** The archived note is created FIRST and titled "Aged", so
# the notebook order `Notes#all` produces and the `ORDER BY title` the
# SQL would fall back to both put it first. Live-first is therefore
# produced by the archiving rule and by nothing else.

private alias Q = Burl::Search::Query

private def with_one_of_each(&)
  with_one_of_each_db { |_, notes, live, stale| yield notes, live, stale }
end

# The same pair, with the `Database` a `Burl::MCP::Tools` needs.
private def with_one_of_each_db(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    stale = notes.create(nil, "Aged rations", body: "pemmican here")
    live = notes.create(nil, "Current rations", body: "pemmican here")
    Burl::Archive.archive!(notes, stale.id)
    # Setup control. Nothing else in this suite has an archived row, so
    # if the transition silently did nothing every example below would
    # be measuring two live notes and passing for that reason.
    notes.find(stale.id).not_nil!.archived?.should be_true
    notes.find(live.id).not_nil!.archived?.should be_false
    yield db, notes, live, stale
  end
end

describe "#538: search excludes archived notes unless a query opts in" do
  describe Burl::Search do
    it "returns the live note alone when nothing opts in" do
      with_one_of_each do |notes, _, _|
        document = Burl::Search.run(notes, Q.new(text: "pemmican"))
        document.sections.map(&.title).should eq(["Current rations"])
        document.sections.map(&.archived).should eq([false])
      end
    end

    it "returns both when the query opts in, live first and each flagged" do
      with_one_of_each do |notes, _, _|
        document = Burl::Search.run(notes,
          Q.new(text: "pemmican", include_archived: true))
        # Returned, live first -- against both fallbacks, which put
        # "Aged rations" first.
        document.sections.map(&.title).should eq(["Current rations", "Aged rations"])
        # Flagged in both directions on one answer: a classifier that
        # replied `false` to everything passes the first of these and
        # not the second, and one that replied `true` the reverse.
        document.sections.map(&.archived).should eq([false, true])
      end
    end

    # A scope naming the Archive section is still a search, so it obeys
    # the same default. This is the arm somebody would expect to be an
    # implicit opt-in, and it is not: pointing a query somewhere is not
    # asking for a different population.
    it "finds nothing in the Archive section without the opt-in, and the note with it" do
      with_one_of_each do |notes, _, _|
        section = notes.archive_section!
        scope = [Burl::Search::Place.new(section.stable_id)]

        Burl::Search.run(notes, Q.new(text: "pemmican", scope: scope))
          .sections.should be_empty

        document = Burl::Search.run(notes,
          Q.new(text: "pemmican", scope: scope, include_archived: true))
        document.sections.map(&.title).should eq(["Aged rations"])
        document.sections.map(&.archived).should eq([true])
      end
    end
  end

  # `burl_search`'s three modes go through `Notes` directly rather than
  # through `Search.run`, so the default reaching one says nothing
  # about the other. Each mode is driven, and each gets both arms.
  describe Burl::Notes do
    it "excludes archived from the full-text mode, and includes on request" do
      with_one_of_each do |notes, _, _|
        notes.search("pemmican").map(&.title).should eq(["Current rations"])
        hits = notes.search("pemmican", include_archived: true)
        hits.map(&.title).should eq(["Current rations", "Aged rations"])
        hits.map(&.archived).should eq([false, true])
      end
    end

    it "excludes archived from the substring mode, and includes on request" do
      with_one_of_each do |notes, _, _|
        notes.search_like("pemmican").map(&.[1]).should eq(["Current rations"])
        rows = notes.search_like("pemmican", include_archived: true)
        rows.map(&.[1]).should eq(["Current rations", "Aged rations"])
        rows.map(&.[2]).should eq([false, true])
      end
    end

    it "excludes archived from the regexp mode, and includes on request" do
      with_one_of_each do |notes, _, _|
        notes.search_regexp("pemm.can").map(&.[1]).should eq(["Current rations"])
        rows = notes.search_regexp("pemm.can", include_archived: true)
        rows.map(&.[1]).should eq(["Current rations", "Aged rations"])
        rows.map(&.[2]).should eq([false, true])
      end
    end

    it "excludes archived from the titles mode, and includes on request" do
      with_one_of_each do |notes, _, _|
        notes.search_titles_like("rations").map(&.[1]).should eq(["Current rations"])
        rows = notes.search_titles_like("rations", include_archived: true)
        rows.map(&.[1]).should eq(["Current rations", "Aged rations"])
        rows.map(&.[2]).should eq([false, true])
      end
    end

    # **The arm that catches a half-exclusion, and it is the only one
    # that can.** `AND` binds tighter than `OR`, so appending the
    # clause to `WHERE title LIKE x OR body LIKE x` without parentheses
    # parses as `title LIKE x OR (body LIKE x AND archived = 0)` -- an
    # archived note excluded when it matched by *body* and let through
    # when it matched by *title*. Every example above matches on the
    # body, so every one of them passes under that bug.
    #
    # This fixture's word is in the titles alone.
    it "excludes an archived note that matches by title alone" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        stale = notes.create(nil, "Pemmican aged", body: "nothing in here")
        notes.create(nil, "Pemmican current", body: "nothing in here")
        Burl::Archive.archive!(notes, stale.id)

        notes.search_like("Pemmican").map(&.[1]).should eq(["Pemmican current"])
        notes.search_titles_like("Pemmican").map(&.[1]).should eq(["Pemmican current"])
        notes.search_regexp("Pemmican").map(&.[1]).should eq(["Pemmican current"])

        notes.search_like("Pemmican", include_archived: true)
          .map(&.[1]).should eq(["Pemmican current", "Pemmican aged"])
      end
    end
  end

  # `Document#archived_band?` -- the fact the app's band and the MCP's
  # grouping both read, so neither re-derives the rule.
  describe "the archived band predicate" do
    it "is true when the query opted in and something archived matched" do
      with_one_of_each do |notes, _, _|
        Burl::Search.run(notes, Q.new(text: "pemmican", include_archived: true))
          .archived_band?.should be_true
      end
    end

    it "is false when nothing opted in, even though an archived note matches" do
      with_one_of_each do |notes, _, _|
        Burl::Search.run(notes, Q.new(text: "pemmican")).archived_band?.should be_false
      end
    end

    it "is false when the query opted in and nothing archived matched" do
      with_one_of_each do |notes, live, _|
        notes.rename(live.id, "Only this one")
        Burl::Search.run(notes, Q.new(text: "Only", include_archived: true))
          .archived_band?.should be_false
        Burl::Search.run(notes, Q.new(text: "nothingmatchesthis", include_archived: true))
          .archived_band?.should be_false
      end
    end

    # A band is still wanted when EVERY match is archived. A reader
    # that keyed on "are there live results to put a band *under*"
    # gets this wrong, and it is reachable: opt in and search a word
    # only the archived note carries.
    it "is true when the opted-in answer is entirely archived" do
      with_one_of_each do |notes, live, _|
        notes.rename(live.id, "Unrelated")
        notes.set_body(live.id, "nothing here")
        document = Burl::Search.run(notes,
          Q.new(text: "pemmican", include_archived: true))
        document.sections.map(&.archived).should eq([true])
        document.archived_band?.should be_true
      end
    end

    # **The conjunct, witnessed.** `Search.run` cannot produce archived
    # sections for a query that did not opt in -- which is exactly why
    # `query.include_archived? &&` would otherwise be a clause no
    # example could fail on. Built by hand rather than run, because the
    # state is unreachable through the engine and the alternative is an
    # untested half of a boolean expression.
    it "reads the query's opt-in, not merely the rows it was handed" do
      section = Burl::Search::Section.new(note_id: 1_i64, stable_id: "a" * 32,
        title: "Aged rations", title_hit: true,
        title_spans: [] of Burl::Search::Span, archived: true,
        lines: [] of Burl::Search::Line)
      opted_out = Burl::Search::Document.new(query: Q.new(text: "x"),
        sections: [section], skipped: [] of Burl::Search::Skip, error: nil,
        widenings: [] of Burl::Search::Widening, searched: 1, total: 1)

      opted_out.sections.map(&.archived).should eq([true])
      opted_out.archived_band?.should be_false
      opted_out.copy_with(query: Q.new(text: "x", include_archived: true))
        .archived_band?.should be_true
    end
  end
end

# The MCP half of the ruling: **labelled, and segmented.** Paul asked
# to be able to include archived notes and to have them distinctly
# marked when they come back -- which on a JSON surface is a flag per
# row plus counts saying where the boundary is, rather than a client
# counting flags or a second array it has to learn.
describe "#538: the MCP opts in and labels what comes back" do
  it "leaves archived notes out of burl_search until asked, in every mode" do
    with_one_of_each_db do |db, notes, _, _|
      tools = Burl::MCP::Tools.new(notes, db)

      %w(text titles regexp).each do |mode|
        query = mode == "titles" ? "rations" : "pemmican"
        default = JSON.parse(tools.call("burl_search",
          JSON.parse(%({"query":#{query.to_json},"mode":#{mode.to_json}}))))
        default["results"].as_a.map(&.["title"].as_s).should eq(["Current rations"])
        default["live_count"].as_i.should eq(1)
        default["archived_count"].as_i.should eq(0)

        opted = JSON.parse(tools.call("burl_search",
          JSON.parse(%({"query":#{query.to_json},"mode":#{mode.to_json},"archived":true}))))
        rows = opted["results"].as_a
        # Live first, and each row says which it is -- both directions
        # on one answer, so a constant reply fails whichever it is.
        rows.map(&.["title"].as_s).should eq(["Current rations", "Aged rations"])
        rows.map(&.["archived"].as_bool).should eq([false, true])
        opted["live_count"].as_i.should eq(1)
        opted["archived_count"].as_i.should eq(1)
      end
    end
  end

  it "leaves them out of burl_search_query until asked, and bands them when in" do
    with_one_of_each_db do |db, notes, _, _|
      tools = Burl::MCP::Tools.new(notes, db)

      default = JSON.parse(tools.call("burl_search_query",
        JSON.parse(%({"find":"pemmican"}))))
      default["notes"]["notes"].as_a.map(&.["title"].as_s).should eq(["Current rations"])
      default["notes"]["archived_count"].as_i.should eq(0)
      # No band: nothing opted in, so there is nothing to separate.
      default["notes"]["archived_band"].as_bool.should be_false

      opted = JSON.parse(tools.call("burl_search_query",
        JSON.parse(%({"find":"pemmican","archived":true}))))
      rows = opted["notes"]["notes"].as_a
      rows.map(&.["title"].as_s).should eq(["Current rations", "Aged rations"])
      rows.map(&.["archived"].as_bool).should eq([false, true])
      opted["notes"]["archived_count"].as_i.should eq(1)
      # The engine's own answer to "draw the separator", which the app
      # reads too. One fact rather than two layers agreeing a rule.
      opted["notes"]["archived_band"].as_bool.should be_true
    end
  end

  # The clause survives a round trip through a saved view -- #530's
  # rule at the moment the key is added rather than after. Driven
  # through the tool rather than through `SmartView` directly, because
  # what a person keeps is a view they ran.
  it "carries the opt-in through a saved view's body" do
    with_one_of_each_db do |_db, notes, _, _|
      view = Burl::SmartView.body(
        Burl::Search::Query.new(text: "pemmican", include_archived: true))
      view.should contain("archived:include")

      parsed = Burl::SmartView.parse(view)
      parsed.refused.should be_empty
      parsed.query.include_archived?.should be_true

      # And the view a query WITHOUT the opt-in produces carries no
      # such line: the default is spelled by absence, which is this
      # format's rule for every clause.
      plain = Burl::SmartView.body(Burl::Search::Query.new(text: "pemmican"))
      plain.should_not contain("archived")
      Burl::SmartView.parse(plain).query.include_archived?.should be_false

      # The view runs, and what it returns is what its clause asked
      # for -- the half a parse-only assertion cannot reach.
      Burl::Search.run(notes, parsed.query).sections
        .map(&.title).should eq(["Current rations", "Aged rations"])
    end
  end
end
