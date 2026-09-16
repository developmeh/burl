require "./spec_helper"
require "../src/burl_ui/filters_panel"

private alias FP = Burl::UI::FiltersPanel
private alias Q = Burl::Search::Query

# Read off the type rather than off a hand-kept list, which is the whole
# point of the tripwire below. In a method rather than inline, because
# `TypeNode#instance_vars` refuses at top-level scope -- macros there run
# before instance vars are resolved, and a spec body is top-level.
# `smart_view_spec.cr` carries the same helper for the same reason.
private def query_field_names : Array(String)
  {{ Burl::Search::Query.instance_vars.map(&.name.stringify) }}
end

# The three texts as one array, in the order `App#filters_rows` appends
# them, with the nils dropped. The nils are the assertion as often as
# the strings are -- a row that is always present and always the same
# value passes half of #560's acceptance criteria -- so `#compact` here
# is load-bearing rather than tidying, and the empty result is what
# several examples below are checking for.
private def said(query : Burl::Search::Query) : Array(String)
  [FP.case_text(query), FP.lines_text(query), FP.archived_text(query)].compact
end

describe Burl::UI::FiltersPanel do
  # ## Only `include_archived` gets a render frame, and that is the ARGUMENT
  #
  # Written down here because the obvious later tidy-up is to "complete
  # the set" by photographing the other two, and that would be undoing a
  # decision rather than filling a gap.
  #
  # All three fields are asserted from both ends *at this layer*, which
  # is what #560's criterion asks for: expressibility. Only
  # `include_archived` also has a render scenario
  # (`searches-archived-filter`, with `searches-regex-glyph` as its
  # negative arm), and the asymmetry is #560's own reasoning rather than
  # a shortcut somebody took:
  #
  # > `case_sensitive` and `context_lines` change **how** results are
  # > matched and shown. They have been under-described since they
  # > existed and nobody has minded. `include_archived` changes **which
  # > notes are eligible.**
  #
  # A frame costs a golden that has to be re-recorded by every future
  # change to that pane, so it is spent on the field that makes a saved
  # view *unreadable* and not on the two that make it under-described.
  # If a later change makes one of those two change which notes are
  # returned, it earns a frame then -- on that argument, not on
  # symmetry.
  # The guard #560's acceptance criteria asks for by name, and the
  # reason this ticket was filed as three fields rather than as
  # "archived is missing": adding three rows closes today's complaint
  # and leaves the defect, because the panel enumerates fields by hand
  # and a `Query` that grows a ninth gets no row and nothing says so.
  # That is exactly how these three arrived.
  it "fails when Query grows a field the FILTERS panel does not account for" do
    listed = FP::QUERY_FIELDS.keys.to_a.sort
    actual = query_field_names.sort
    grew = actual - listed
    lost = listed - actual
    unless grew.empty? && lost.empty?
      raise String.build { |s|
        s << "Search::Query"
        s << " grew #{grew.join(", ")}" unless grew.empty?
        s << " and" unless grew.empty? || lost.empty?
        s << " lost #{lost.join(", ")}" unless lost.empty?
        s << ". The FILTERS panel enumerates Query's fields by hand, so a new "
        s << "one is invisible to anybody reading a saved search until "
        s << "somebody says where it shows up. Add it to "
        s << "FiltersPanel::QUERY_FIELDS -- and if the answer is \"nowhere\", "
        s << "write that down there rather than leaving it out."
      }
    end
  end

  # A row always present and always the same value passes half of the
  # acceptance criteria, so every field below is asserted from both
  # ends: silent at its default, and speaking when it is not.
  describe "the default query" do
    it "draws no rows at all" do
      said(Q.new).should be_empty
    end
  end

  describe "include_archived, the one that changes which notes are eligible" do
    it "says so when archived notes are in" do
      q = Q.new(text: "burl", include_archived: true)
      said(q).size.should eq(1)
      said(q).should eq(["archived included"])
    end

    it "stays silent when they are not, rather than saying so on every search" do
      said(Q.new(text: "burl", include_archived: false)).should be_empty
    end
  end

  describe "context_lines" do
    it "reuses the drawer's label so the two cannot disagree" do
      q = Q.new(text: "burl", context_lines: 2)
      said(q).size.should eq(1)
      said(q).should eq([Burl::UI::SearchDrawer.lines_label(q)])
      said(q).should eq(["lines 2"])
    end

    it "stays silent at the default" do
      said(Q.new(text: "burl", context_lines: Burl::Search::DEFAULT_CONTEXT_LINES)).should be_empty
    end
  end

  # The subtle one, and the reason the default is computed rather than
  # written down. `Query#initialize` welds `case_sensitive` to
  # `@match.regexp?` when it is not given, so the default is FALSE for a
  # text search and TRUE for a regexp one. A hardcoded
  # `if q.case_sensitive` would draw the row on every regexp search that
  # had said nothing, and stay silent on the regexp search that
  # explicitly asked to ignore case -- wrong in both directions at once.
  #
  # These four examples are that welding, from all four corners. Without
  # them the two-directional bug is invisible: the two text-search cases
  # alone pass identically under either implementation.
  describe "case_sensitive, whose default is welded to match" do
    it "is silent on a plain text search, whose default is insensitive" do
      said(Q.new(text: "burl")).should be_empty
    end

    it "speaks when a text search asks for case sensitivity" do
      q = Q.new(text: "burl", case_sensitive: true)
      said(q).size.should eq(1)
      said(q).should eq(["case sensitive"])
    end

    it "is silent on a regexp search, whose default is SENSITIVE" do
      # The corner a hardcoded `if q.case_sensitive` gets wrong: this
      # query is case-sensitive and has said nothing, so there is
      # nothing to report.
      q = Q.new(text: "burl", match: Burl::Search::Match::Regexp)
      q.case_sensitive.should be_true
      said(q).should be_empty
    end

    it "speaks when a regexp search asks to IGNORE case" do
      # And the other corner: a `false` that is worth a row precisely
      # because it is not what this query's match mode implies.
      q = Q.new(text: "burl", match: Burl::Search::Match::Regexp, case_sensitive: false)
      said(q).size.should eq(1)
      said(q).should eq(["case insensitive"])
    end
  end

  it "says all three, in the order the panel appends them, when all three differ" do
    q = Q.new(text: "burl", case_sensitive: true, context_lines: 2, include_archived: true)
    said(q).should eq(["case sensitive", "lines 2", "archived included"])
  end
end
