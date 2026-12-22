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

    it "refuses a zero byte in a path, a host or a token, which File.exists? raises on" do
      expect_raises(ArgumentError, "null byte") { File.exists?("/home/paul/x\u0000.burl") }
      BU.parse("burl://open/home/paul/x%00.burl").should be_nil
      BU.parse("burl://import/lap%00top/abc").should be_nil
      BU.parse("burl://import/laptop/ab%00c").should be_nil
      BU.import_source("burl://import/localhost/ab%00c").should be_nil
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
      # A link written against a future verb must fail visibly rather
      # than being bent into the nearest one we do have.
      BU.parse("burl://frobnicate/x").should be_nil
      BU.parse("burl://").should be_nil
    end

    # `import` is a **source**, not a path, and the two verbs share no
    # argument. Everything below is a statement about the URL; whether
    # the serve is up, the token live or the host reachable is not
    # asked here and cannot be.
    it "reads an import verb as a source" do
      request = BU.parse("burl://import/studio.local/9f3c2a")
      request.should be_a(BU::ImportSource)
      source = request.as(BU::ImportSource)
      source.host.should eq("studio.local")
      source.token.should eq("9f3c2a")
    end

    it "leaves the port nil when the URL omits one" do
      # A default port is an answer, and this module does not have one
      # to give -- `Serve::Host::DEFAULT_PORT` is the fetch layer's to
      # apply. Asserted rather than assumed, because `Int32` with a
      # default would have compiled just as well.
      BU.parse("burl://import/studio.local/9f3c2a")
        .as(BU::ImportSource).port.should be_nil
    end

    it "reads a port when the URL carries one" do
      BU.parse("burl://import/studio.local:7373/9f3c2a")
        .as(BU::ImportSource).port.should eq(7373)
    end

    it "lower-cases the host, since two spellings are not two sources" do
      BU.parse("burl://import/Studio.Local:7373/9f3c2a")
        .as(BU::ImportSource).host.should eq("studio.local")
    end

    it "refuses a source naming this machine" do
      # Paul's third ruling on #520. There is no case where importing a
      # notebook into itself is wanted, and `is_copy` names a *side*
      # rather than a file -- so a handoff is exactly where two
      # machines can each believe they are home.
      %w[localhost 127.0.0.1 0.0.0.0 ::1 [::1] [::]].each do |host|
        BU.parse("burl://import/#{host}/9f3c2a").should be_nil
      end
      BU.parse("burl://import/LOCALHOST/9f3c2a").should be_nil

      # With a port, over the spellings that can carry one. An IPv6
      # literal must be bracketed before a colon means "port", so the
      # unbracketed `::1` is deliberately not in this list -- see the
      # example below it.
      %w[localhost 127.0.0.1 0.0.0.0 [::1] [::]].each do |host|
        BU.parse("burl://import/#{host}:7373/9f3c2a").should be_nil
      end
    end

    it "refuses this machine spelled ::1 without brackets" do
      # The positive control for `split_authority`, and the reason it
      # exists. Read the last colon of `::1` as a separator and you get
      # the host `::` on port 1 -- a *different* machine that parses
      # cleanly, with the `::1` entry above never consulted.
      BU.parse("burl://import/::1/9f3c2a").should be_nil
    end

    it "reads ::1:7373 as the address it is, not as loopback with a port" do
      # Recorded rather than fixed, because it is not a defect: an
      # unbracketed IPv6 authority cannot carry a port, and `::1:7373`
      # is a well-formed address that is **not** loopback. Somebody who
      # meant `[::1]:7373` gets a remote source that then fails to
      # connect, which is the safe direction -- and the alternative,
      # guessing that a trailing group is really a port, would refuse
      # real addresses.
      BU.parse("burl://import/::1:7373/9f3c2a")
        .as(BU::ImportSource).host.should eq("::1:7373")
    end

    it "keeps a bare IPv6 literal whole, colons and all" do
      source = BU.parse("burl://import/2001:db8::1/9f3c2a").as(BU::ImportSource)
      source.host.should eq("2001:db8::1")
      source.port.should be_nil
    end

    it "reads a port only after the bracket of an IPv6 literal" do
      source = BU.parse("burl://import/[2001:db8::1]:7373/9f3c2a").as(BU::ImportSource)
      source.host.should eq("[2001:db8::1]")
      source.port.should eq(7373)

      bare = BU.parse("burl://import/[2001:db8::1]/9f3c2a").as(BU::ImportSource)
      bare.host.should eq("[2001:db8::1]")
      bare.port.should be_nil
    end

    it "refuses a port that is not one" do
      BU.parse("burl://import/studio.local:0/9f3c2a").should be_nil
      BU.parse("burl://import/studio.local:65536/9f3c2a").should be_nil
      BU.parse("burl://import/studio.local:burl/9f3c2a").should be_nil
      BU.parse("burl://import/studio.local:/9f3c2a").should be_nil
    end

    it "refuses a source with no token" do
      # The token is the whole of what makes a fetch legitimate, so a
      # link without one is not a weaker source, it is not a source.
      BU.parse("burl://import/studio.local").should be_nil
      BU.parse("burl://import/studio.local/").should be_nil
      BU.parse("burl://import//9f3c2a").should be_nil
      BU.parse("burl://import/").should be_nil
    end

    it "refuses a token that is more than one segment" do
      # `burl://import/host/a/b` is not a longer token; it is a URL
      # written against some other verb's shape.
      BU.parse("burl://import/studio.local/9f3c2a/extra").should be_nil
    end

    it "percent-decodes the token, as everything else in this grammar" do
      BU.parse("burl://import/studio.local/9f3c%2Ba")
        .as(BU::ImportSource).token.should eq("9f3c+a")
    end

    it "does not turn either other verb into a source" do
      # The no-standing half: a rule that fires where it has no
      # business is invisible to every example that checks it fires
      # where it does.
      BU.parse("burl://open/home/paul/notes.burl").should be_a(BU::OpenDatabase)
      BU.parse("burl://note/#{"a" * 32}").should be_a(BU::OpenNote)
      BU.parse("burl://imports/studio.local/9f3c2a").should be_nil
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
  # #520 S2: `.parse` answers nil for a self-host link AND for a link
  # that is not one at all. The caller has to say which, so these are
  # the two questions it asks instead -- and the reasons must never be
  # swapped, which is what the paired examples hold.
  describe ".import_source and .self_import?" do
    it "reads a self-host link's parts, which .parse refuses to" do
      url = "burl://import/127.0.0.1:7373/a.b.c"
      BU.parse(url).should be_nil
      source = BU.import_source(url).not_nil!
      source.host.should eq("127.0.0.1")
      source.port.should eq(7373)
      source.token.should eq("a.b.c")
      BU.self_import?(url).should be_true
    end

    it "answers the same as .parse for a link naming another machine" do
      url = "burl://import/studio.local:7373/a.b.c"
      BU.import_source(url).should eq(BU.parse(url))
      BU.self_import?(url).should be_false
    end

    # The distinction the two refusal sentences rest on: malformed is
    # neither an import source nor a self-import.
    it "is nil and false for a burl:// URL that is not a readable import link" do
      {"burl://import/", "burl://import/localhost", "burl://import/h:0/t",
       "burl://nonsense/x", "burl://import/h/t/extra"}.each do |url|
        BU.import_source(url).should be_nil
        BU.self_import?(url).should be_false
      end
    end

    # What S1's host mints, parsed by what S2 reads: the two slices must
    # agree about the one URL shape that crosses between them. A loopback
    # Host header mints a loopback link, and this side calls it a self
    # import -- the refusal is the receiver's, as ADR-0034 SS14 says.
    it "reads the exact shape the serve page's /import-link mints" do
      jwt = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzaWQiOiJ4In0.c2ln"
      BU.self_import?("burl://import/127.0.0.1:7373/#{jwt}").should be_true
      BU.self_import?("burl://import/localhost:7373/#{jwt}").should be_true
      BU.import_source("burl://import/studio.local:80/#{jwt}").not_nil!.port.should eq(80)
      BU.import_source("burl://import/[fe80::1]:7373/#{jwt}").not_nil!.host.should eq("[fe80::1]")
      # The page writes the computer's key after the token. It stays with the
      # token here, and that computer leaves it out when it reads the token.
      keyed = "#{jwt}?key=#{"0a" * 32}"
      BU.parse("burl://import/studio.local:7373/#{keyed}").as(BU::ImportSource).token.should eq(keyed)
    end
  end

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

    it "leaves a path with a zero byte alone" do
      BU.strip_file_scheme("file:///home/paul/x%00.burl").should eq("file:///home/paul/x%00.burl")
      BU.strip_file_scheme("file://localhost/x%00.burl").should eq("file://localhost/x%00.burl")
    end

    it "leaves a plain path exactly as it found it" do
      BU.strip_file_scheme("/home/paul/notes.burl").should eq("/home/paul/notes.burl")
      BU.strip_file_scheme("notes.burl").should eq("notes.burl")
    end
  end
end
