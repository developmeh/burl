require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "burl-backend/burl/mcp/tools"

# Plan 186 slice 10 (slice 8 folded in): ADR-0024 §3's authored trust.
# A shader saved through burl's own editor keeps the file trusted; the
# same bytes arriving any other way, `burl_shader_set` over the MCP
# above all, do not. REVIEW 1506 has the frames (SE5, SE5r) and the
# coordinator's ruling m1: the trust record moves only when the file
# was trusted just before the save, so an authored save can never trust
# a file, or a peer's shaders, that nobody agreed to.

class Burl::UI::App
  def sa_trust_store : Burl::UI::ShaderTrust::Store
    @shader_trust
  end

  def sa_seam=(seam : Proc(Symbol, Nil)) : Nil
    @authored_save_seam = seam
  end
end

private ORIGINAL = "#version 330\n// grain, as first trusted\n"
private EDITED   = "#version 330\n// grain, edited in burl\n"
private PEER     = "#version 330\n// grain, as a peer wrote it\n"

private def digest_of(*sources : String) : String
  Burl::UI::ShaderTrust.digest(sources.to_a.sort!).not_nil!
end

# An app over a file carrying one shader, `grain` = ORIGINAL, with the
# trust store and settings in a scratch directory so nothing touches the
# real config. `trusted_at` seeds the store as a past "Enable shaders"
# would have left it; nil means the file was never trusted.
private def with_authored_app(trusted_at : String?, &)
  saved = {"BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?, "BURL_UI_SHADER_TRUST" => ENV["BURL_UI_SHADER_TRUST"]?}
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    trust_path = File.join(dir, "shader_trust.json")
    ENV["BURL_UI_SHADER_TRUST"] = trust_path
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "A note", "a line", format: "markdown")
        Burl::Shaders.new(db.db).create("grain", ORIGINAL)
        db.save
        key = Burl::UI::ShaderTrust.file_key(db.path)
        if digest = trusted_at
          store = Burl::UI::ShaderTrust::Store.new
          store.trust!(key, digest)
          store.save(trust_path)
        end
        yield Burl::UI::App.new(notes, db), db, notes, key, trust_path
      end
    ensure
      saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    end
  end
end

private def mcp_shader_set(notes : Burl::Notes, db : Burl::Database, name : String, source : String) : Nil
  args = JSON.parse({"name" => name, "source" => source}.to_json)
  Burl::MCP::Tools.new(notes, db).call("burl_shader_set", args)
end

describe Burl::UI::ShaderTrust::Store do
  describe "#reauthor!" do
    it "moves a trusted file's record from the digest before the save to the one after" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/a.burl", digest_of(ORIGINAL))
      store.reauthor!("/a.burl", digest_of(ORIGINAL), digest_of(EDITED)).should be_true
      store.trusted?("/a.burl", digest_of(EDITED)).should be_true
      store.trusted?("/a.burl", digest_of(ORIGINAL)).should be_false
    end

    it "grants nothing to a file that was never trusted" do
      store = Burl::UI::ShaderTrust::Store.new
      store.reauthor!("/a.burl", digest_of(ORIGINAL), digest_of(EDITED)).should be_false
      store.trusted?("/a.burl", digest_of(EDITED)).should be_false
      store.trusted.empty?.should be_true
    end

    it "grants nothing when the file changed since it was trusted (a peer's write nobody answered)" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/a.burl", digest_of(ORIGINAL))
      # The file now holds PEER, which the record does not cover.
      store.reauthor!("/a.burl", digest_of(PEER), digest_of(EDITED)).should be_false
      store.trusted?("/a.burl", digest_of(EDITED)).should be_false
      store.trusted?("/a.burl", digest_of(ORIGINAL)).should be_true
    end

    it "does not carry trust from one file to another" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/a.burl", digest_of(ORIGINAL))
      store.reauthor!("/b.burl", digest_of(ORIGINAL), digest_of(EDITED)).should be_false
      store.trusted?("/b.burl", digest_of(EDITED)).should be_false
    end

    it "refuses a save that leaves the file with no shaders" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/a.burl", digest_of(ORIGINAL))
      store.reauthor!("/a.burl", digest_of(ORIGINAL), nil).should be_false
      store.trusted?("/a.burl", digest_of(ORIGINAL)).should be_true
    end
  end
end

describe "App#commit_authored_shader! (ADR-0024 §3, authored)" do
  it "saves the source and keeps a trusted file trusted, on disk as well as in the session" do
    with_authored_app(digest_of(ORIGINAL)) do |app, db, _notes, key, trust_path|
      app.commit_authored_shader!("grain", EDITED).should be_true
      Burl::Shaders.new(db.db).find("grain").not_nil!.source.should eq(EDITED)
      app.sa_trust_store.trusted?(key, digest_of(EDITED)).should be_true
      Burl::UI::ShaderTrust::Store.load(trust_path).trusted?(key, digest_of(EDITED)).should be_true
    end
  end

  it "creates a shader the file does not have yet, and the file stays trusted" do
    with_authored_app(digest_of(ORIGINAL)) do |app, db, _notes, key, _trust_path|
      app.commit_authored_shader!("shader-1", EDITED).should be_true
      Burl::Shaders.new(db.db).find("shader-1").not_nil!.source.should eq(EDITED)
      app.sa_trust_store.trusted?(key, digest_of(ORIGINAL, EDITED)).should be_true
    end
  end

  it "leaves a never-trusted file untrusted (ruling m1)" do
    with_authored_app(nil) do |app, db, _notes, key, trust_path|
      app.commit_authored_shader!("grain", EDITED).should be_true
      Burl::Shaders.new(db.db).find("grain").not_nil!.source.should eq(EDITED)
      app.sa_trust_store.trusted?(key, digest_of(EDITED)).should be_false
      File.exists?(trust_path).should be_false
    end
  end

  it "does not launder a peer's unanswered write into trust (ruling m1)" do
    with_authored_app(digest_of(ORIGINAL)) do |app, db, notes, key, _trust_path|
      # A peer adds a shader over the MCP: the file now carries code the
      # record does not cover.
      mcp_shader_set(notes, db, "inkpool", PEER)
      app.commit_authored_shader!("grain", EDITED).should be_true
      app.sa_trust_store.trusted?(key, digest_of(EDITED, PEER)).should be_false
    end
  end

  # burl-support's break pass, TR1: a peer's write landing *during* the
  # save, which the app has had no frame to notice. The seam commits it
  # over the MCP at the two moments a separate read could let it in.
  it "does not carry a peer's write committed just before the save's window (TR1)" do
    with_authored_app(digest_of(ORIGINAL)) do |app, db, notes, key, _trust_path|
      app.sa_seam = ->(at : Symbol) { mcp_shader_set(notes, db, "inkpool", PEER) if at == :before_window; nil }
      app.commit_authored_shader!("grain", EDITED).should be_true
      # The fixture fired: the file holds the peer's shader beside the edit.
      Burl::Shaders.new(db.db).find("inkpool").not_nil!.source.should eq(PEER)
      app.sa_trust_store.trusted?(key, digest_of(EDITED, PEER)).should be_false
    end
  end

  it "does not carry a peer's write committed just after the save's commit (TR1)" do
    with_authored_app(digest_of(ORIGINAL)) do |app, db, notes, key, _trust_path|
      app.sa_seam = ->(at : Symbol) { mcp_shader_set(notes, db, "inkpool", PEER) if at == :after_commit; nil }
      app.commit_authored_shader!("grain", EDITED).should be_true
      Burl::Shaders.new(db.db).find("inkpool").not_nil!.source.should eq(PEER)
      app.sa_trust_store.trusted?(key, digest_of(EDITED, PEER)).should be_false
      # Your own edit is still carried; only the peer's code is not.
      app.sa_trust_store.trusted?(key, digest_of(EDITED)).should be_true
    end
  end
end

describe "burl_shader_set (ADR-0024 §3, received)" do
  it "does not take the authored path: the same bytes over the MCP leave the new digest untrusted" do
    with_authored_app(digest_of(ORIGINAL)) do |app, db, notes, key, trust_path|
      mcp_shader_set(notes, db, "grain", EDITED)
      Burl::Shaders.new(db.db).find("grain").not_nil!.source.should eq(EDITED)
      app.sa_trust_store.trusted?(key, digest_of(EDITED)).should be_false
      Burl::UI::ShaderTrust::Store.load(trust_path).trusted?(key, digest_of(EDITED)).should be_false
    end
  end

  it "is the control's twin: the same edit, saved in burl, is trusted" do
    # Without this the example above would pass for a reauthor! that
    # never moved anything at all.
    with_authored_app(digest_of(ORIGINAL)) do |app, _db, _notes, key, _trust_path|
      app.commit_authored_shader!("grain", EDITED)
      app.sa_trust_store.trusted?(key, digest_of(EDITED)).should be_true
    end
  end
end

describe "the authored path is one narrow call (ADR-0024 §3)" do
  it "has exactly one caller of ShaderTrust::Store#reauthor!, in app_shader_authored.cr" do
    src = File.expand_path("../src", __DIR__)
    callers = Dir.glob(File.join(src, "**", "*.cr")).flat_map do |path|
      File.read_lines(path).each_with_index.compact_map do |(line, i)|
        code = line.split('#', 2).first
        "#{Path[path].relative_to(src)}:#{i + 1}" if code.includes?(".reauthor!(")
      end
    end
    callers.size.should eq(1)
    callers.first.should start_with("burl_ui/app_shader_authored.cr:")
  end
end
