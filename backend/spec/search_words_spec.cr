require "./spec_helper"
require "../src/burl"

require "../src/burl/mcp"

# BUG SEARCHQUOTE (plan 409): **`burl_search`'s text mode takes plain
# words.** It used to hand its query to FTS5 as written, and FTS5 reads
# `-`, `:`, `"`, parentheses, `*`, `^` and the words AND, OR, NOT and
# NEAR as query syntax. So "zero-length" failed with "no such column:
# length" (a column filter), and "AND" failed with "fts5: syntax error".
# FTS5 syntax belongs to `burl_search_query`, which this file does not
# touch.
#
# Every word below is in a note the search has to find, so a query that
# errors and a query that silently matches nothing both go red.

private def search_titles(tools : Burl::MCP::Tools, query : String) : Array(String)
  payload = JSON.parse(tools.call("burl_search", JSON.parse(%({"query":#{query.to_json}}))))
  payload["results"].as_a.map(&.["title"].as_s).sort
end

private def with_word_notes(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Arrays", body: "a zero-length read returns nothing")
    notes.create(nil, "Logic", body: "join them with AND and move on")
    notes.create(nil, "Rulers", body: "a 12\" ruler is a foot")
    notes.create(nil, "Calls", body: "call f(x) once")
    notes.create(nil, "Both words", body: "the tail is long, the body is lean")
    notes.create(nil, "One word", body: "lean only")
    notes.create(nil, "Birds", body: "pelicans with cormorants")
    yield Burl::MCP::Tools.new(notes, db)
  end
end

describe "BUG SEARCHQUOTE: burl_search text mode reads plain words" do
  it "finds a hyphenated word, which FTS5 reads as a column filter" do
    with_word_notes { |tools| search_titles(tools, "zero-length").should eq(["Arrays"]) }
  end

  it "finds an operator spelled as a word" do
    with_word_notes { |tools| search_titles(tools, "AND").should eq(["Logic"]) }
  end

  it "finds a word holding a double quote" do
    with_word_notes { |tools| search_titles(tools, %(12")).should eq(["Rulers"]) }
  end

  it "finds a word holding parentheses" do
    with_word_notes { |tools| search_titles(tools, "f(x)").should eq(["Calls"]) }
  end

  it "finds the notes holding every word, in any order and apart" do
    # The control: plain words were already all-of-them, and quoting
    # each one must not turn the query into one adjacent phrase. "Both
    # words" holds the two words apart and in the other order; "One
    # word" holds only one of them.
    with_word_notes { |tools| search_titles(tools, "lean tail").should eq(["Both words"]) }
  end

  it "counts what it lists" do
    # `count` comes from a second query; it has to read the same words.
    with_word_notes do |tools|
      payload = JSON.parse(tools.call("burl_search", JSON.parse(%({"query":"zero-length"}))))
      payload["count"].as_i.should eq(1)
      payload["truncated"].as_bool.should be_false
    end
  end

  it "matches a partial word only with a trailing star, as it did before" do
    # Measured on master before this change: a bare partial word matched
    # nothing and `pelic*` matched as a prefix. Both are kept.
    with_word_notes do |tools|
      search_titles(tools, "pelic").should be_empty
      search_titles(tools, "pelic*").should eq(["Birds"])
    end
  end
end

describe "Burl::Notes.fts_words" do
  it "quotes each word, doubles a quote inside it, and keeps a trailing star outside" do
    Burl::Notes.fts_words("zero-length").should eq(%("zero-length"))
    Burl::Notes.fts_words(%(say  "hi")).should eq(%("say" """hi"""))
    Burl::Notes.fts_words("pelic*").should eq(%("pelic"*))
    Burl::Notes.fts_words("a*b").should eq(%("a*b"))
  end

  it "quotes a star that has no word in front of it" do
    # `"*"` alone is an empty phrase, which FTS5 accepts and ignores;
    # a bare `*` is a syntax error.
    Burl::Notes.fts_words("*").should eq(%("*"))
    Burl::Notes.fts_words("**").should eq(%("**"))
  end
end

describe "burl_search's description" do
  it "says text mode takes plain words" do
    search = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_search" }.not_nil!
    search.description.should contain("PLAIN WORDS")
  end
end
