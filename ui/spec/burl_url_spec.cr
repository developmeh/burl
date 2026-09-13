require "./spec_helper"
require "../src/burl_ui/burl_url"

# #520: which verb a `burl://` URL names, and whether it is one we have.
# The filesystem questions -- does the path exist, is it a burl database
# -- belong to the caller and are specced in `database_spec.cr`; this is
# only the grammar.
private alias BU = Burl::UI::BurlUrl

describe Burl::UI::BurlUrl do
  describe ".parse" do
    it "reads an open verb as a path" do
      request = BU.parse("burl://open/home/paul/notes.burl")
      request.should be_a(BU::OpenDatabase)
      request.as(BU::OpenDatabase).path.should eq("home/paul/notes.burl")
    end

    it "percent-decodes a path, because a URL is where a space becomes %20" do
      BU.parse("burl://open/home/paul/My%20Notes/work.burl")
        .as(BU::OpenDatabase).path.should eq("home/paul/My Notes/work.burl")
    end

    it "leaves a plus alone, which URI.decode would not" do
      # A form-encoding rule is not a path rule, and `c++ notes.burl` is
      # a file somebody has. This is the one behaviour that makes the
      # hand-rolled decoder worth its lines.
      BU.parse("burl://open/tmp/c++%20notes.burl")
        .as(BU::OpenDatabase).path.should eq("tmp/c++ notes.burl")
    end

    it "refuses an open verb that carries a URL rather than a path" do
      # A spelling rule rather than a gate: `open` takes a path and
      # these are URLs. Nothing on the other side of it would fetch --
      # a remote `.burl` needs an authenticated session, which is the
      # point of `import` being a separate verb.
      BU.parse("burl://open/https://example.test/notes.burl").should be_nil
      BU.parse("burl://open/file:///home/paul/notes.burl").should be_nil
    end

    it "refuses an open verb with nothing after it" do
      BU.parse("burl://open/").should be_nil
    end

    it "reads a note verb through NoteRef rather than re-spelling it" do
      request = BU.parse("burl://note/#{"a" * 32}")
      request.should be_a(BU::OpenNote)
      request.as(BU::OpenNote).target.note_stable_id.should eq("a" * 32)
    end

    it "passes a note address NoteRef refuses straight through as nil" do
      # One authority on that grammar. If `NoteRef` tightens, this
      # tightens with it and no second parser drifts.
      BU.parse("burl://note/#{"a" * 32}/line/2").should be_nil
      BU.parse("burl://note/").should be_nil
    end

    it "refuses a verb this build does not have" do
      # `import/` is the next one and it is deliberately not here yet.
      # A link written against it must fail visibly rather than being
      # bent into `open/`.
      BU.parse("burl://import/home/paul/notes.burl").should be_nil
      BU.parse("burl://frobnicate/x").should be_nil
      BU.parse("burl://").should be_nil
    end

    it "leaves a file:// URL alone -- that is .strip_file_scheme's job, not this one" do
      BU.parse("file:///home/paul/notes.burl").should be_nil
    end

    it "refuses anything that is not one of ours at all" do
      BU.parse("https://example.test/").should be_nil
      BU.parse("/home/paul/notes.burl").should be_nil
      BU.parse("").should be_nil
    end
  end

  # The other half of registering the scheme. A desktop entry handling
  # `x-scheme-handler/burl` needs `%u`, and `%u` is what turns an
  # ordinary double-click from a path into a `file://` URL -- so
  # without this, adding the scheme would have broken the file-type
  # association that landed in v1.46.1.
  describe ".strip_file_scheme" do
    it "unwraps the form a file manager actually sends" do
      BU.strip_file_scheme("file:///home/paul/notes.burl")
        .should eq("/home/paul/notes.burl")
    end

    it "percent-decodes on the way, so a space survives the round trip" do
      BU.strip_file_scheme("file:///home/paul/My%20Notes/work.burl")
        .should eq("/home/paul/My Notes/work.burl")
    end

    it "accepts an explicit localhost, which some senders use" do
      BU.strip_file_scheme("file://localhost/home/paul/notes.burl")
        .should eq("/home/paul/notes.burl")
    end

    it "leaves a file on another machine alone rather than pretending it is local" do
      # `file://otherbox/x.burl` names a path burl has no way to reach.
      # Returned unchanged so the caller fails on a path that does not
      # exist, rather than silently opening `/x.burl` on this machine --
      # which would be the wrong file with the right name.
      BU.strip_file_scheme("file://otherbox/x.burl")
        .should eq("file://otherbox/x.burl")
    end

    it "leaves a plain path exactly as it found it" do
      BU.strip_file_scheme("/home/paul/notes.burl").should eq("/home/paul/notes.burl")
      BU.strip_file_scheme("notes.burl").should eq("notes.burl")
    end
  end
end
