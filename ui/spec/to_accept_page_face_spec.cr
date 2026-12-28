require "./spec_helper"
require "../src/burl_ui/to_accept_page_face"

# The To accept page in words and lines (REVIEW 3101, frames au-03 to au-07).
private alias TpFace = Burl::UI::ToAcceptPageFace
private alias TpAbout = Burl::ToAccept::About

private def tpf_entry(id : Int32, title : String, kind : Burl::ToAccept::Kind, lines : Array(String),
                      verbs = [] of Burl::ToAccept::Verb, reads = false, word = "") : Burl::ToAccept::Entry
  row = Burl::ToAccept::Row.new(id.to_i64, "sid#{id}", title, word, id.to_i64, kind)
  shown = Burl::ToAccept::Shown.new(kind, id.to_i64, "h#{id}")
  Burl::ToAccept::Entry.new(row, shown, TpAbout.new(lines.size, "not signed", false, verbs.size), lines, verbs, reads)
end

private def tpf_shape(lines : Array(TpFace::Line)) : Array(String)
  lines.map { |line| "#{line.kind.to_s.downcase}:#{"  " * line.indent}#{line.text}" }
end

describe Burl::UI::ToAcceptPageFace do
  it "counts the texts whose writer burl does not know, and has no band when it knows them all" do
    TpFace.banner(10, 11).should eq("burl does not know who wrote 10 of these 11 texts.")
    TpFace.banner(3, 3).should eq("burl does not know who wrote 3 of these 3 texts.")
    TpFace.banner(1, 1).should eq("burl does not know who wrote this text.")
    TpFace.banner(0, 11).should be_nil
  end

  it "words the button and the line beside it" do
    TpFace.button(11).should eq("Accept these 11")
    TpFace.button(1).should eq("Accept this text")
    TpFace.accepts(11, [] of String).should eq("Accepts these 11 texts as they read here now.")
    TpFace.accepts(1, [] of String).should eq("Accepts this text as it reads here now.")
    TpFace.accepts(10, ["Plans"]).should eq("Accepts 10 texts as they read here now. Plans is left out.")
    TpFace.accepts(9, ["Plans", "Docs"]).should eq("Accepts 9 texts as they read here now. 2 are left out.")
  end

  it "words the foot" do
    TpFace.put_off(1).should eq("1 put off with Not now is not in this list and is not accepted.")
    TpFace.put_off(3).should eq("3 put off with Not now are not in this list and are not accepted.")
    TpFace.show(1).should eq("Show it")
    TpFace.show(3).should eq("Show them")
    TpFace.also(1, 2).should eq("Also waiting, each on its own note: 1 removed guidance, 2 dated todo lines.")
    TpFace.also(2, 1).should eq("Also waiting, each on its own note: 2 removed guidance, 1 dated todo line.")
    TpFace.also(0, 2).should eq("Also waiting, each on its own note: 2 dated todo lines.")
    TpFace.also(0, 0).should be_nil
  end

  it "says what a press did, and never that it accepted 0" do
    TpFace.done(11).should eq("11 accepted on this computer.")
    TpFace.done(10, 1).should eq("10 accepted on this computer. 1 changed and still waits.")
    TpFace.done(9, 2).should eq("9 accepted on this computer. 2 changed and still wait.")
    TpFace.done(0, 1).should eq("Nothing was accepted on this computer. 1 changed and still waits.")
  end

  it "says a row's size and who wrote it, with the recipe's word first" do
    guidance = tpf_entry(1, "Work", Burl::ToAccept::Kind::Guidance, ["a"] * 212)
    TpFace.meta(guidance.row, guidance.about).should eq("212 lines · not signed")
    recipe = tpf_entry(2, "Tidy", Burl::ToAccept::Kind::Recipe, ["a"] * 3, word: "schedule")
    TpFace.meta(recipe.row, TpAbout.new(3, "not signed", false, 1)).should eq("schedule · 3 lines and 1 verb note · not signed")
  end

  it "lists a heading over each kind and a row for each text, closed" do
    entries = [tpf_entry(1, "Work", Burl::ToAccept::Kind::Guidance, ["a"]),
               tpf_entry(2, "Plans", Burl::ToAccept::Kind::Guidance, ["b"]),
               tpf_entry(3, "Tidy", Burl::ToAccept::Kind::Recipe, ["c"])]
    lines = TpFace.lines(entries, Set(Int32).new) { |text, _| [text] }
    tpf_shape(lines).should eq(["heading:GUIDANCE", "row:Work", "row:Plans",
                                "heading:RECIPES THAT START BY THEMSELVES", "row:Tidy"])
    lines.map(&.entry).should eq([nil, 0, 1, nil, 2])
  end

  it "shows an opened row's lines, wrapped, then where its Not now is" do
    entries = [tpf_entry(1, "Work", Burl::ToAccept::Kind::Guidance, ["one two", "three"])]
    lines = TpFace.lines(entries, Set{0}) { |text, _| text.split(' ') }
    tpf_shape(lines).should eq(["heading:GUIDANCE", "row:Work", "text:one", "text:two", "text:three", "end:"])
  end

  it "shows under an opened recipe that it reads the notebook, and each verb note it reaches in full" do
    verb = Burl::ToAccept::Verb.new("Archive both", TpAbout.new(2, "not signed", false), ["Verb: Archive both", "  Archive a"])
    entries = [tpf_entry(1, "Tidy", Burl::ToAccept::Kind::Recipe, ["Recipe: r", "  Archive both"], [verb], true)]
    lines = TpFace.lines(entries, Set{0}) { |text, _| [text] }
    tpf_shape(lines).should eq([
      "heading:RECIPES THAT START BY THEMSELVES", "row:Tidy",
      "text:Recipe: r", "text:  Archive both",
      "reads:Reads the whole notebook.",
      "verbhead:A VERB NOTE IT USES:  Archive both · 2 lines · not signed",
      "text:  Verb: Archive both", "text:    Archive a",
      "end:",
    ])
  end
end
