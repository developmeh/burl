require "./spec_helper"
require "../src/burl_mount/names"

private alias Names = Burl::Mount::Names

private def id(n : Int32) : String
  "0190000000007000800000000000#{n.to_s(16).rjust(4, '0')}"
end

private def note(title, n = 1, format = "markdown", extension = nil)
  Names::Entry.new(id(n), title, format, extension)
end

private def file_of(title, format = "markdown", extension = nil) : String
  Names.folder([note(title, 1, format, extension)])[id(1)].file
end

describe Burl::Mount::Names do
  it "keeps a note off a name the mount takes for itself" do
    named = Names.folder([note("_not-saved", 1)], ["_not-saved"])[id(1)]
    named.folder.should_not eq "_not-saved"
    named.folder.should start_with "_not-saved~"
  end

  it "puts .note before the ending, so no title is a file a program obeys" do
    file_of("CLAUDE").should eq("CLAUDE.note.md")
    file_of("Makefile").should eq("Makefile.note.md")
    file_of("settings", "code", "json").should eq("settings.note.json")
  end

  it "starts no file or folder name with a dot, a dash or a space" do
    file_of(".envrc").should eq("_envrc.note.md")
    file_of("-rf").should eq("_rf.note.md")
    file_of(" padded").should eq("_padded.note.md")
    file_of(".").should eq("_.note.md")
    file_of("..").should eq("__.note.md")
    file_of("\n-x").should eq("__x.note.md")

    named = Names.folder([note(".claude", 1), note("settings", 2)])
    named[id(1)].should eq(Names::Named.new("_claude.note.md", "_claude"))
    named[id(2)].file.should eq("settings.note.md")

    flags = Names.folder([note("--checkpoint-action=exec=x")])[id(1)]
    flags.should eq(Names::Named.new("__checkpoint-action=exec=x.note.md",
      "__checkpoint-action=exec=x"))
  end

  it "gives an empty title a name" do
    file_of("").should eq("untitled.note.md")
  end

  it "stands in for a slash, a control character, a line break and bad bytes" do
    file_of("a/b").should eq("a∕b.note.md")
    file_of("one\ntwo\tthree\u{7f}\u{85}\u{2028}").should eq("one_two_three___.note.md")
    file_of(String.new(Bytes[0x61, 0xff, 0x62])).should eq("a\u{fffd}b.note.md")
  end

  it "picks the ending from its own table, never from the title or the typed language" do
    file_of("run.sh", "plain").should eq("run.sh.note.txt")
    file_of("x", "todotxt").should eq("x.note.txt")
    file_of("x", "recipe").should eq("x.note.recipe")
    file_of("x", "view").should eq("x.note.txt")
    file_of("x", "richtext").should eq("x.note.txt")
    file_of("x", "code", "PY").should eq("x.note.py")
    file_of("x", "code", ".rb").should eq("x.note.rb")
    file_of("x", "code", "desktop").should eq("x.note.txt")
    file_of("x", "code", "code-workspace").should eq("x.note.txt")
    file_of("x", "code", "../etc").should eq("x.note.txt")
    file_of("x", "code").should eq("x.note.txt")
  end

  it "keeps a name under 256 bytes, cut between characters" do
    named = Names.folder([note("é" * 300)])[id(1)]
    named.file.should eq("é" * 123 + ".note.md")
    named.file.bytesize.should eq(254)
    named.folder.should eq("é" * 123)
  end

  it "gives the newer of two equal names a piece of its id" do
    named = Names.folder([note("a∕b", 2), note("a/b", 1)])
    named[id(1)].file.should eq("a∕b.note.md")
    named[id(2)].should eq(Names::Named.new("a∕b~00000002.note.md", "a∕b~00000002"))
  end

  it "keeps a file and a folder apart when a title is another note's file name" do
    named = Names.folder([note("A", 1), note("A.note.md", 2)])
    named[id(1)].should eq(Names::Named.new("A.note.md", "A"))
    named[id(2)].should eq(Names::Named.new("A.note.md~00000002.note.md", "A.note.md~00000002"))
  end

  it "takes a longer piece when the shorter one is a real title" do
    taken = note("x~00000003", 1)
    named = Names.folder([taken, note("x", 2), note("x", 3)])
    named[id(3)].folder.should eq("x~000000000003")
  end

  it "names the same notes the same way in any order" do
    notes = [note("t", 3), note("t", 1), note("t", 2)]
    Names.folder(notes).should eq(Names.folder(notes.reverse))
  end
end
