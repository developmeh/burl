require "./spec_helper"
require "../src/burl_ui/shader_trust"
require "../src/burl_ui/shader_inventory"

# The shader-trust boundary (ADR-0023 §5, ticket #124).
#
# Everything here is the raylib-free half deliberately: the policy, the
# digest and the storage are pure, and the strip that draws the offer is
# not (see `app_shader_offer.cr`). That split is the same one `footer.cr`
# and `app_footer.cr` already make, and it is what lets the part with
# security consequences be tested without a window.
#
# Every example points `BURL_UI_SHADER_TRUST` somewhere temporary. Not
# politeness: the default is the real `~/.config/burl/shader_trust.json`,
# and a spec run that wrote a trust record there would have granted the
# developer's own machine permission to run GLSL out of a file, silently,
# as a side effect of running the tests.
private def with_trust_store(&)
  path = File.tempname("burl-shader-trust", ".json")
  previous = ENV["BURL_UI_SHADER_TRUST"]?
  ENV["BURL_UI_SHADER_TRUST"] = path
  begin
    yield path
  ensure
    if previous
      ENV["BURL_UI_SHADER_TRUST"] = previous
    else
      ENV.delete("BURL_UI_SHADER_TRUST")
    end
    File.delete(path) if File.exists?(path)
    # A save leaves its lock file beside the store (plan 186, TR2).
    File.delete?(File.join(File.dirname(path), ".#{File.basename(path)}.lock"))
  end
end

private def with_shader_sources(sources : Array(String), &)
  dir = File.tempname("burl-shader-sources")
  Dir.mkdir_p(dir)
  sources.each_with_index { |src, i| File.write(File.join(dir, "s#{i}.frag"), src) }
  previous = ENV["BURL_UI_SHADER_SOURCES"]?
  ENV["BURL_UI_SHADER_SOURCES"] = dir
  begin
    yield dir
  ensure
    if previous
      ENV["BURL_UI_SHADER_SOURCES"] = previous
    else
      ENV.delete("BURL_UI_SHADER_SOURCES")
    end
    FileUtils.rm_rf(dir) if Dir.exists?(dir)
  end
end

# What `ShaderInventory` answers when the feature is live.
#
# ADR-0023 ships dormant (`shader_feature.cr`), so `.by_name` and
# `.sources` answer "nothing" whatever the file holds, and the
# examples below would all pass against a reader that had been
# deleted. `.inventory` is the reader itself; these two go through
# it, so what is switched off is still under spec and can be
# switched back on by somebody who can see it works.
#
# The dormancy is asserted separately, at the bottom of this file,
# against exactly the two inputs that would otherwise reach a
# driver: a populated `shaders` table, and the
# `BURL_UI_SHADER_SOURCES` stand-in.
private def live_by_name(db)
  Burl::UI::ShaderInventory.inventory(db)
end

private def live_sources(db)
  Burl::UI::ShaderInventory.sources_of(live_by_name(db))
end

describe Burl::UI::ShaderTrust do
  describe ".digest" do
    it "is nil for a file that carries no shaders" do
      # The nil is what makes "no shaders" unable to be trusted at all --
      # see `Store#trusted?`, which refuses a nil digest outright.
      Burl::UI::ShaderTrust.digest([] of String).should be_nil
    end

    it "is stable for the same sources" do
      a = Burl::UI::ShaderTrust.digest(["#version 330\nvoid main(){}"])
      b = Burl::UI::ShaderTrust.digest(["#version 330\nvoid main(){}"])
      a.should eq b
    end

    it "moves when a shader's source changes" do
      a = Burl::UI::ShaderTrust.digest(["void main(){ gl_FragColor = vec4(1); }"])
      b = Burl::UI::ShaderTrust.digest(["void main(){ for(;;); }"])
      a.should_not eq b
    end

    it "moves when a shader is added" do
      a = Burl::UI::ShaderTrust.digest(["one"])
      b = Burl::UI::ShaderTrust.digest(["one", "two"])
      a.should_not eq b
    end

    # The reason each source is length-prefixed. Without it these two
    # sets concatenate to identical bytes, so "add a shader whose source
    # is the tail of the trusted one" would change what runs without
    # changing the digest -- a trusted file that quietly grows new code.
    it "distinguishes sets that concatenate to the same bytes" do
      a = Burl::UI::ShaderTrust.digest(["ab", "c"])
      b = Burl::UI::ShaderTrust.digest(["a", "bc"])
      a.should_not eq b
    end
  end

  describe ".file_key" do
    it "resolves a symlink to the file it points at" do
      # Two names for one file are one trust decision, exactly as
      # `Database#lock_path` treats them as one lock.
      with_test_dir do |dir|
        real = File.join(dir, "notes.burl")
        File.write(real, "x")
        link = File.join(dir, "link.burl")
        File.symlink(real, link)
        Burl::UI::ShaderTrust.file_key(link).should eq Burl::UI::ShaderTrust.file_key(real)
      end
    end

    it "falls back to an absolute path for a file that does not exist" do
      key = Burl::UI::ShaderTrust.file_key("./nothing-here.burl")
      Path[key].absolute?.should be_true
    end
  end

  describe ".default_path" do
    it "honours BURL_UI_SHADER_TRUST" do
      with_trust_store do |path|
        Burl::UI::ShaderTrust.default_path.should eq path
      end
    end

    it "sits beside settings.json in the XDG config directory" do
      previous_trust = ENV["BURL_UI_SHADER_TRUST"]?
      previous_xdg = ENV["XDG_CONFIG_HOME"]?
      ENV.delete("BURL_UI_SHADER_TRUST")
      ENV["XDG_CONFIG_HOME"] = "/tmp/burl-spec-xdg"
      begin
        Burl::UI::ShaderTrust.default_path.should eq "/tmp/burl-spec-xdg/burl/shader_trust.json"
      ensure
        ENV["BURL_UI_SHADER_TRUST"] = previous_trust if previous_trust
        if previous_xdg
          ENV["XDG_CONFIG_HOME"] = previous_xdg
        else
          ENV.delete("XDG_CONFIG_HOME")
        end
      end
    end
  end

  describe Burl::UI::ShaderTrust::Store do
    it "trusts nothing when there is no file" do
      with_trust_store do |path|
        store = Burl::UI::ShaderTrust::Store.load(path)
        store.trusted?("/some/notes.burl", "abc").should be_false
      end
    end

    it "trusts nothing when the file cannot be parsed" do
      # Fail-closed, and this is the whole reason the rescue is there:
      # a store nobody can read is a record of what was agreed to that
      # nobody has, and the answer to that is to ask again.
      with_trust_store do |path|
        File.write(path, "{ this is not json")
        store = Burl::UI::ShaderTrust::Store.load(path)
        store.trusted?("/some/notes.burl", "abc").should be_false
      end
    end

    it "remembers a grant across a save and a load" do
      with_trust_store do |path|
        store = Burl::UI::ShaderTrust::Store.new
        store.trust!("/some/notes.burl", "abc")
        store.save(path)

        Burl::UI::ShaderTrust::Store.load(path)
          .trusted?("/some/notes.burl", "abc").should be_true
      end
    end

    # The central claim of the design: trust is the *pair*.
    it "does not trust the same file once its shaders change" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/some/notes.burl", "abc")
      store.trusted?("/some/notes.burl", "def").should be_false
    end

    it "does not trust a different file carrying the same shaders" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/mine/notes.burl", "abc")
      store.trusted?("/from-a-stranger/notes.burl", "abc").should be_false
    end

    it "never treats a file with no shaders as trusted" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/some/notes.burl", "abc")
      store.trusted?("/some/notes.burl", nil).should be_false
    end

    it "forgets a revoked file" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/some/notes.burl", "abc")
      store.revoke!("/some/notes.burl")
      store.trusted?("/some/notes.burl", "abc").should be_false
    end

    it "evicts the oldest record past the cap" do
      store = Burl::UI::ShaderTrust::Store.new
      (Burl::UI::ShaderTrust::MAX_RECORDS + 1).times { |i| store.trust!("/f#{i}.burl", "d#{i}") }
      store.trusted?("/f0.burl", "d0").should be_false
      store.trusted?("/f#{Burl::UI::ShaderTrust::MAX_RECORDS}.burl",
        "d#{Burl::UI::ShaderTrust::MAX_RECORDS}").should be_true
    end

    it "keeps a re-granted file rather than evicting it as the oldest" do
      # A re-grant moves the record to the back of the insertion order,
      # so the notebook somebody opens every day is not the one the cap
      # throws away.
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!("/daily.burl", "abc")
      (Burl::UI::ShaderTrust::MAX_RECORDS - 1).times { |i| store.trust!("/f#{i}.burl", "d#{i}") }
      store.trust!("/daily.burl", "abc")
      store.trust!("/one-more.burl", "zzz")
      store.trusted?("/daily.burl", "abc").should be_true
    end
  end
end

describe Burl::UI::ShaderInventory do
  it "finds no shaders in a file that carries none" do
    # Schema v7 has landed, so a fresh `.burl` has an *empty* `shaders`
    # table rather than none at all -- and the answer has to be the same
    # either way.
    #
    # Since the flip (plan 186 slice 12) this is what keeps the offer
    # strip invisible for a file that carries no GLSL: `ShaderFeature`
    # is on, so `ShaderInventory.by_name` answers what the table holds,
    # and an empty table is an empty answer. Before the flip a gate
    # answered empty for every file, and this comment said the empty
    # table was the weaker reason; it is now the only one.
    with_test_db do |db|
      live_sources(db).should eq([] of String)
      live_by_name(db).should be_empty
      Burl::UI::ShaderTrust.digest(live_sources(db)).should be_nil
    end
  end

  it "reads the shaders a file really carries, by name" do
    # The half #121 added: the digest is over what would run, but the
    # compile cache has to resolve a `notes.icon` *name* to source, and
    # both come from this one read of the table.
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.create("diamond", "#version 330\n// diamond")
      shaders.create("flame", "#version 330\n// flame")
      by_name = live_by_name(db)
      by_name.keys.sort.should eq ["diamond", "flame"]
      by_name["diamond"].should eq "#version 330\n// diamond"
      live_sources(db).should eq [
        "#version 330\n// diamond", "#version 330\n// flame",
      ]
    end
  end

  it "keeps both copies when two shaders share a source" do
    # The digest is length-prefixed per source, so two names holding
    # identical GLSL must contribute twice -- collapsing them would make
    # "delete one of the two" invisible to the trust boundary. (The
    # compile cache does the opposite on purpose: one content hash, one
    # program.)
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.create("a", "#version 330\n// same")
      shaders.create("b", "#version 330\n// same")
      live_sources(db).size.should eq 2
    end
  end

  it "reads the stand-in directory when BURL_UI_SHADER_SOURCES is set" do
    with_test_db do |db|
      with_shader_sources(["#version 330\n// a", "#version 330\n// b"]) do
        live_sources(db).size.should eq 2
        Burl::UI::ShaderTrust.digest(live_sources(db)).should_not be_nil
      end
    end
  end

  it "names a stand-in shader after its file" do
    # So the stand-in can drive the compile path too, not only the trust
    # offer: `notes.icon` would hold exactly this string.
    with_test_db do |db|
      with_shader_sources(["#version 330\n// a"]) do
        live_by_name(db).keys.should eq ["s0.frag"]
      end
    end
  end

  it "answers in a stable order" do
    # The digest is taken over this list, so two readers of one file have
    # to agree on the order byte for byte.
    with_test_db do |db|
      with_shader_sources(["bbb", "aaa"]) do
        live_sources(db).should eq ["aaa", "bbb"]
      end
    end
  end

  it "finds no shaders when the stand-in directory does not exist" do
    with_test_db do |db|
      previous = ENV["BURL_UI_SHADER_SOURCES"]?
      ENV["BURL_UI_SHADER_SOURCES"] = "/nonexistent/burl-shader-spec"
      begin
        live_sources(db).should eq([] of String)
      ensure
        if previous
          ENV["BURL_UI_SHADER_SOURCES"] = previous
        else
          ENV.delete("BURL_UI_SHADER_SOURCES")
        end
      end
    end
  end
end

# **The public readers the app calls, with the feature on.** Until plan
# 186's flip (slice 12) these asserted the opposite: that
# `ShaderInventory.by_name` answered empty for a file carrying GLSL and
# for the `BURL_UI_SHADER_SOURCES` stand-in, so that nothing could put a
# trust prompt in front of a person by accident. That property is gone on
# purpose, and `ShaderFeature::ENABLED` being a constant means the off
# arm can no longer be run. What these pin now is that the two methods
# the app calls (`.by_name`, `.sources`) agree with the real reader
# (`.inventory`), because a digest taken over the wrong sources would
# ask about, or run, shaders the file does not carry.
describe "ADR-0023 is on" do
  it "reports the shaders a file carries, and a digest over them" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.create("diamond", "#version 330\n// diamond")
      shaders.create("flame", "#version 330\n// flame")

      Burl::UI::ShaderInventory.by_name(db).keys.sort.should eq ["diamond", "flame"]
      Burl::UI::ShaderInventory.by_name(db).should eq(live_by_name(db))
      Burl::UI::ShaderInventory.sources(db).should eq(live_sources(db))
      Burl::UI::ShaderTrust.digest(Burl::UI::ShaderInventory.sources(db)).should_not be_nil
    end
  end

  it "reports the stand-in directory's shaders when BURL_UI_SHADER_SOURCES is set" do
    with_test_db do |db|
      with_shader_sources(["#version 330\n// a", "#version 330\n// b"]) do
        Burl::UI::ShaderInventory.by_name(db).size.should eq 2
        Burl::UI::ShaderInventory.sources(db).should eq(live_sources(db))
        Burl::UI::ShaderTrust.digest(Burl::UI::ShaderInventory.sources(db)).should_not be_nil
      end
    end
  end

  it "reports nothing for a file that carries none (absence control)" do
    with_test_db do |db|
      Burl::UI::ShaderInventory.by_name(db).should be_empty
      Burl::UI::ShaderTrust.digest(Burl::UI::ShaderInventory.sources(db)).should be_nil
    end
  end
end
