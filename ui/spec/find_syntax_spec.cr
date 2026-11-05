require "./spec_helper"
require "../src/burl_ui/find"

# Find's `all` scope takes FTS5 query syntax, and docs/guide/search.md
# says what each piece of it does. Every example the guide gives is run
# here through `Find.run`, the code behind the box, so a guide claim that
# stops being true goes red (BUG SEARCHQUOTE, plan 409: Paul kept the
# syntax and asked for it documented).
private def with_syntax_notes(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Seabirds", body: "pelicans with cormorants on the coast")
    notes.create(nil, "Raptors", body: "a kestrel over the field")
    notes.create(nil, "Pelicans", body: "big bills")
    notes.create(nil, "Arrays", body: "a zero-length read returns nothing")
    notes.create(nil, "Lengths", body: "the length of zero items")
    notes.create(nil, "Ratios", body: "a 3:2 ratio")
    yield notes
  end
end

private def syntax_titles(notes : Burl::Notes, query : String) : Array(String)
  results = Burl::UI::Find.run(notes, query, Burl::UI::Find::Scope::All)
  results.error.should be_nil
  results.hits.map(&.title).sort
end

private def syntax_error(notes : Burl::Notes, query : String) : String?
  results = Burl::UI::Find.run(notes, query, Burl::UI::Find::Scope::All)
  results.hits.should be_empty
  Burl::UI::Find.empty_text(query, results)
end

describe "Find's all scope, as docs/guide/search.md describes it" do
  it "finds notes holding every word, in any case" do
    with_syntax_notes do |notes|
      syntax_titles(notes, "pelicans cormorants").should eq(["Seabirds"])
      syntax_titles(notes, "PELICANS cormorants").should eq(["Seabirds"])
    end
  end

  it "matches a quoted phrase literally, and refuses the unquoted hyphen" do
    with_syntax_notes do |notes|
      syntax_titles(notes, "zero length").should eq(["Arrays", "Lengths"])
      syntax_titles(notes, %("zero-length")).should eq(["Arrays"])
      syntax_error(notes, "zero-length").should eq("bad pattern")
      syntax_titles(notes, %("3:2")).should eq(["Ratios"])
      syntax_error(notes, "3:2").should eq("bad pattern")
    end
  end

  it "reads OR, NOT and AND in capitals as operators, and in lower case as words" do
    with_syntax_notes do |notes|
      syntax_titles(notes, "pelicans OR kestrel").should eq(["Pelicans", "Raptors", "Seabirds"])
      syntax_titles(notes, "pelicans NOT coast").should eq(["Pelicans"])
      syntax_titles(notes, "pelicans AND coast").should eq(["Seabirds"])
      syntax_titles(notes, "pelicans or kestrel").should be_empty
    end
  end

  it "groups with parentheses" do
    with_syntax_notes do |notes|
      syntax_titles(notes, "(pelicans OR kestrel) AND field").should eq(["Raptors"])
    end
  end

  it "matches a prefix only with a trailing star" do
    with_syntax_notes do |notes|
      syntax_titles(notes, "pelic").should be_empty
      syntax_titles(notes, "pelic*").should eq(["Pelicans", "Seabirds"])
    end
  end

  it "keeps NEAR's words within the given number of words of each other" do
    # Four words sit between "pelicans" and "coast".
    with_syntax_notes do |notes|
      syntax_titles(notes, "NEAR(pelicans coast, 3)").should be_empty
      syntax_titles(notes, "NEAR(pelicans coast, 4)").should eq(["Seabirds"])
    end
  end

  it "matches ^ only at the start of a title or body" do
    with_syntax_notes do |notes|
      syntax_titles(notes, "kestrel").should eq(["Raptors"])
      syntax_titles(notes, "^kestrel").should be_empty
      syntax_titles(notes, "^pelicans").should eq(["Pelicans", "Seabirds"])
    end
  end

  it "limits a word to the title or the body with title: and body:" do
    with_syntax_notes do |notes|
      syntax_titles(notes, "title:pelicans").should eq(["Pelicans"])
      syntax_titles(notes, "body:pelicans").should eq(["Seabirds"])
    end
  end

  it "shows bad pattern for an unclosed quote or bracket" do
    with_syntax_notes do |notes|
      syntax_error(notes, %("pelicans)).should eq("bad pattern")
      syntax_error(notes, "(pelicans").should eq("bad pattern")
    end
  end
end
