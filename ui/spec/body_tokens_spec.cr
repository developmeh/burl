require "./spec_helper"
require "../src/burl_ui/body_tokens"

# The whole-buffer tokenise lifted out of `App#body_line_tokens` by
# ticket #34. It was previously reachable only through a private method
# on a raylib-linked class, i.e. only through a golden render; these are
# the first direct assertions on it, and the ones that matter are the
# two properties the cache in front of it must not break.
describe Burl::UI::BodyTokens do
  describe ".for_lines" do
    it "carries fenced-code state across lines, so a run started above colours the lines below" do
      # The reason this function is not virtualised to the visible rows,
      # stated as a test: with the fence out of the window, line 3 is
      # still code.
      lines = Burl::UI::BodyTokens.for_lines(["```", "not a *heading*", "# not a heading", "```", "after"])
      lines[1].map(&.kind).should eq [:code]
      lines[2].map(&.kind).should eq [:code]
      lines[0].map(&.kind).should eq [:code]
      lines[3].map(&.kind).should eq [:code]
      lines[4].map(&.kind).should_not eq [:code]
    end

    it "returns one entry per logical line, in order" do
      Burl::UI::BodyTokens.for_lines(["# a", "b", "## c"]).size.should eq 3
    end

    it "tokenises an empty buffer's single empty line" do
      Burl::UI::BodyTokens.for_lines([""]).should eq [[] of Burl::UI::BodyTokens::Token]
    end

    it "carries #155's new kinds through to the editing view" do
      # `:strong` apart from `:emphasis`, and `:marker` at all. The
      # split is asserted in the shard's own spec; what this pins is
      # that it survives the trip through here -- `App#draw_body_pane`
      # looks each kind up in `TOKEN_COLORS`, and a kind this function
      # dropped or merged would silently fall back to `:plain` and
      # repaint the editing view in the palette #155 removed.
      lines = Burl::UI::BodyTokens.for_lines([
        "# Heading",
        "a **strong** and *emphasis*",
        "- an item",
      ])
      lines[0].map(&.kind).should eq [:heading]
      lines[1].map(&.kind).should eq [:strong, :emphasis]
      lines[2].map(&.kind).should eq [:marker]
    end

    it "keeps a wikilink out of a list marker's way" do
      # Two kinds on one line from two different scanners, and the
      # merge drops only tokens that *overlap*. A bullet never does.
      lines = Burl::UI::BodyTokens.for_lines(["- see [[Getting started]]"])
      lines[0].map(&.kind).should eq [:marker, :link]
    end
  end

  describe ".with_link_tokens" do
    it "adds a :link token spanning the whole [[...]]" do
      line = "see [[Storage engine]] first"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.size.should eq 1
      tokens[0].kind.should eq :link
      line[tokens[0].start_col...tokens[0].end_col].should eq "[[Storage engine]]"
    end

    it "agrees with WikiLinks about where the link is, per line" do
      # The agreement is by construction -- both sides are
      # `Burl::WikiLinks` -- and this is the guard on it, because the
      # editing view and the structural view must not disagree about
      # which characters are blue.
      line = "a [[One]] and [[Two|label]] b"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      refs = Burl::WikiLinks.extract(line)
      tokens.map { |t| {t.start_col, t.end_col} }.should eq refs.map { |r| {r.start, r.end_index} }
    end

    it "drops a link that overlaps an existing token rather than splitting it" do
      # `App#token_runs` requires non-overlapping ascending tokens; a
      # heading swallowing its brackets is the documented right answer.
      existing = [Burl::UI::BodyTokens::Token.new(0, 20, :heading)]
      tokens = Burl::UI::BodyTokens.with_link_tokens("# see [[Target]] x", existing)
      tokens.map(&.kind).should eq [:heading]
    end

    it "returns tokens in ascending column order once a link is merged in" do
      existing = [Burl::UI::BodyTokens::Token.new(30, 36, :code)]
      tokens = Burl::UI::BodyTokens.with_link_tokens(
        "[[Early]] ................... `code`", existing)
      tokens.map(&.start_col).should eq tokens.map(&.start_col).sort
      tokens.map(&.kind).should eq [:link, :code]
    end

    it "leaves a line with no opener untouched, without allocating a copy" do
      existing = [Burl::UI::BodyTokens::Token.new(0, 3, :heading)]
      Burl::UI::BodyTokens.with_link_tokens("# a", existing).same?(existing).should be_true
    end

    it "does not join a [[ on one line to a ]] on the next" do
      # `WikiLinks` refuses to let a link span a newline, and per-line
      # tokenising is safe *because* of that. If this ever fails, the
      # content-keyed cache's granularity is wrong too.
      lines = Burl::UI::BodyTokens.for_lines(["start [[Open", "close]] end"])
      lines.each { |t| t.map(&.kind).should_not contain :link }
    end
  end
end

# Ticket #156: an `http`/`https` URL is a `:link` run too, so the source
# view colours it and `App`'s draw loop records and follows it through
# the one path it already had.
describe Burl::UI::BodyTokens do
  describe ".with_link_tokens with URLs" do
    it "adds a :link token spanning a bare URL" do
      line = "see https://example.com/a then"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.size.should eq 1
      tokens[0].kind.should eq :link
      line[tokens[0].start_col...tokens[0].end_col].should eq "https://example.com/a"
    end

    it "gives a wikilink and a URL on the same line one token each" do
      line = "[[Target]] and https://x.test"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.map(&.kind).should eq [:link, :link]
      line[tokens[0].start_col...tokens[0].end_col].should eq "[[Target]]"
      line[tokens[1].start_col...tokens[1].end_col].should eq "https://x.test"
    end

    # The precedence `App#source_link_at` resolves a click by, asserted
    # here because this is where the *colour* is decided -- if the two
    # ever disagree, the pane draws one run blue and follows a different
    # one.
    it "lets the wikilink win when a URL is inside one" do
      line = "[[see https://x.test]]"
      tokens = Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
      tokens.size.should eq 1
      line[tokens[0].start_col...tokens[0].end_col].should eq "[[see https://x.test]]"
    end

    it "drops a URL that overlaps a markdown token rather than splitting it" do
      existing = [Burl::UI::BodyTokens::Token.new(0, 26, :heading)]
      tokens = Burl::UI::BodyTokens.with_link_tokens("# see https://example.com/", existing)
      tokens.map(&.kind).should eq [:heading]
    end

    it "leaves a line with neither an opener nor a scheme untouched" do
      existing = [Burl::UI::BodyTokens::Token.new(0, 3, :heading)]
      Burl::UI::BodyTokens.with_link_tokens("# a", existing).same?(existing).should be_true
    end

    it "does not colour a scheme burl would refuse to open" do
      ["file:///etc/passwd", "javascript:alert(1)", "data:text/html,x"].each do |line|
        Burl::UI::BodyTokens.with_link_tokens(line, [] of Burl::UI::BodyTokens::Token)
          .map(&.kind).should_not contain :link
      end
    end
  end
end
