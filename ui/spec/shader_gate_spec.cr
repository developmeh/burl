require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 411, REVIEW 2247, slice SHADER-TRUST: which of a file's shaders may
# draw, one at a time (`ShaderGate`), the decisions behind it
# (`ShaderTrust::Store`), the first-draw mark (`FirstDraw`), and the words
# Paul approved for the strip and the Settings row. Helpers are prefixed
# `sg_`, since every ui spec shares one binary.

private SG_FIRE  = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(1.0, 0.4, 0.0, 1.0); }\n"
private SG_DRIFT = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(0.2); }\n"
private SG_GRAIN = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(0.5); }\n"
private SG_FILE  = "/home/paul/notes.burl"

private def sg_hash(source : String) : String
  Burl::Shader.content_hash_of(source)
end

private def sg_dana : Burl::ShaderWrites::Signed
  Burl::ShaderWrites::Signed.new("dana-mbp", "SHA256:dana", "trusted")
end

# Every shader signed by `signer` (nil: none), with `writers` naming who
# changed each source, by source.
private def sg_decide(sources : Hash(String, String), store : Burl::UI::ShaderTrust::Store,
                      signed : Hash(String, Burl::ShaderWrites::Signed) = {} of String => Burl::ShaderWrites::Signed,
                      writers : Hash(String, String) = {} of String => String) : Hash(String, Burl::UI::ShaderGate::Verdict)
  Burl::UI::ShaderGate.decide(sources, store, SG_FILE,
    ->(source : String) { signed[source]? },
    ->(source : String) { writers[source]? })
end

private def sg_whys(verdicts : Hash(String, Burl::UI::ShaderGate::Verdict)) : Hash(String, String)
  verdicts.transform_values(&.why.to_s.downcase)
end

describe Burl::UI::ShaderGate do
  # Item 1 A: dana-mbp signed fire; jo-laptop changed drift. Fire draws,
  # drift waits, and the strip counts only drift.
  it "lets a signed shader draw and keeps the rest of the file's set waiting" do
    store = Burl::UI::ShaderTrust::Store.new
    verdicts = sg_decide({"fire" => SG_FIRE, "drift" => SG_DRIFT}, store,
      signed: {SG_FIRE => sg_dana}, writers: {SG_DRIFT => "jo-laptop"})
    sg_whys(verdicts).should eq({"fire" => "signed", "drift" => "waiting"})
    verdicts["fire"].draws?.should be_true
    verdicts["drift"].draws?.should be_false
    Burl::UI::ShaderGate.offer_message(verdicts.values.reject(&.draws?)).should eq(
      "jo-laptop changed 1 shader icon in this file. It is code, and it runs on your GPU.")
  end

  it "lets a shader allowed with Enable draw by its own hash, and nothing else" do
    store = Burl::UI::ShaderTrust::Store.new
    store.trust!(SG_FILE, "whole", [sg_hash(SG_FIRE)])
    sg_whys(sg_decide({"fire" => SG_FIRE, "drift" => SG_DRIFT}, store)).should eq(
      {"fire" => "allowed", "drift" => "waiting"})
  end

  # A record written before per-shader allows: the whole set's digest.
  it "still honors a whole-set digest trusted before per-shader allows" do
    sources = {"fire" => SG_FIRE, "drift" => SG_DRIFT}
    store = Burl::UI::ShaderTrust::Store.new
    store.trust!(SG_FILE, Burl::UI::ShaderTrust.digest(Burl::UI::ShaderInventory.sources_of(sources)).not_nil!)
    sg_whys(sg_decide(sources, store)).should eq({"fire" => "allowed", "drift" => "allowed"})
  end

  # Item 3 A, the coordinator's addition: Turn off beats trust. A trusted
  # person's signed shader in a file turned off stays off. Killed by a
  # mutant that lets a signature through before the off mark.
  it "keeps a trusted person's signed shader off in a file turned off" do
    store = Burl::UI::ShaderTrust::Store.new
    store.trust!(SG_FILE, "whole", [sg_hash(SG_DRIFT)])
    store.revoke!(SG_FILE)
    verdicts = sg_decide({"fire" => SG_FIRE, "drift" => SG_DRIFT}, store, signed: {SG_FIRE => sg_dana})
    sg_whys(verdicts).should eq({"fire" => "off", "drift" => "off"})
    verdicts.values.none?(&.draws?).should be_true
    # Enable is the way back, and brings back what was allowed.
    store.trust!(SG_FILE, "whole")
    sg_whys(sg_decide({"fire" => SG_FIRE, "drift" => SG_DRIFT}, store, signed: {SG_FIRE => sg_dana})).should eq(
      {"fire" => "signed", "drift" => "allowed"})
  end

  # Item 4 A: a shader burl died drawing stays off, signed or not.
  it "keeps a stopped shader off, signed or not, until turned on" do
    store = Burl::UI::ShaderTrust::Store.new
    store.stop!(SG_FILE, sg_hash(SG_FIRE))
    verdicts = sg_decide({"fire" => SG_FIRE}, store, signed: {SG_FIRE => sg_dana}, writers: {SG_FIRE => "dana-mbp"})
    sg_whys(verdicts).should eq({"fire" => "stopped"})
    Burl::UI::ShaderGate.stopped_message(verdicts.values).should eq(
      %(burl closed while drawing "fire", from dana-mbp. It stays off in this file until you turn it on.))
    store.unstop!(SG_FILE, sg_hash(SG_FIRE))
    sg_whys(sg_decide({"fire" => SG_FIRE}, store, signed: {SG_FIRE => sg_dana})).should eq({"fire" => "signed"})
  end

  describe ".offer_message (item 2 A)" do
    it "names one writer (a)" do
      waiting = sg_decide({"drift" => SG_DRIFT}, Burl::UI::ShaderTrust::Store.new, writers: {SG_DRIFT => "jo-laptop"}).values
      Burl::UI::ShaderGate.offer_message(waiting).should eq(
        "jo-laptop changed 1 shader icon in this file. It is code, and it runs on your GPU.")
    end

    it "names the first of several writers and counts the others (b)" do
      waiting = sg_decide({"drift" => SG_DRIFT, "fire" => SG_FIRE, "grain" => SG_GRAIN}, Burl::UI::ShaderTrust::Store.new,
        writers: {SG_DRIFT => "jo-laptop", SG_FIRE => "jo-laptop", SG_GRAIN => "sam-pc"}).values
      Burl::UI::ShaderGate.offer_message(waiting).should eq(
        "jo-laptop and 1 other changed 3 shader icons in this file. They are code, and they run on your GPU.")
    end

    it "names no one when nothing proves who changed it (c)" do
      waiting = sg_decide({"drift" => SG_DRIFT}, Burl::UI::ShaderTrust::Store.new).values
      Burl::UI::ShaderGate.offer_message(waiting).should eq(
        "This file carries 1 shader icon from someone you have not trusted. It is code, and it runs on your GPU.")
    end
  end

  describe ".settings_note (item 3 A)" do
    it "says who signed them when one person's signature lets every shader draw" do
      verdicts = sg_decide({"fire" => SG_FIRE, "drift" => SG_DRIFT}, Burl::UI::ShaderTrust::Store.new,
        signed: {SG_FIRE => sg_dana, SG_DRIFT => sg_dana}).values
      Burl::UI::ShaderGate.settings_note(verdicts).should eq("dana-mbp signed them. You trust dana-mbp.")
    end

    it "says who changed what waits when some draw and some do not" do
      verdicts = sg_decide({"fire" => SG_FIRE, "drift" => SG_DRIFT}, Burl::UI::ShaderTrust::Store.new,
        signed: {SG_FIRE => sg_dana}, writers: {SG_DRIFT => "jo-laptop"}).values
      Burl::UI::ShaderGate.settings_note(verdicts).should eq("jo-laptop changed 1. It waits for Enable.")
    end

    it "says nothing for a set allowed by hand" do
      store = Burl::UI::ShaderTrust::Store.new
      store.trust!(SG_FILE, "whole", [sg_hash(SG_FIRE)])
      Burl::UI::ShaderGate.settings_note(sg_decide({"fire" => SG_FIRE}, store).values).should be_nil
    end
  end
end

describe Burl::UI::ShaderTrust::Store do
  it "carries an authored edit's allow to the new source, and only from an allowed one" do
    store = Burl::UI::ShaderTrust::Store.new
    store.trust!(SG_FILE, "whole", [sg_hash(SG_FIRE)])
    edited = SG_FIRE.sub("0.4", "0.9")
    store.reauthor!(SG_FILE, "other", "after", sg_hash(SG_FIRE), sg_hash(edited)).should be_true
    store.allowed?(SG_FILE, sg_hash(edited)).should be_true
    # A shader nobody allowed is not carried by saving it.
    store.reauthor!(SG_FILE, "other", "after", sg_hash(SG_DRIFT), sg_hash(SG_GRAIN)).should be_false
    store.allowed?(SG_FILE, sg_hash(SG_GRAIN)).should be_false
  end

  # TR2's rule for the new decisions: a save replays this process's
  # decisions onto the file as it is now, so another burl's Turn off
  # survives this one's later save of something else.
  it "keeps another burl's Turn off through this one's save" do
    with_test_dir do |dir|
      path = File.join(dir, "shader_trust.json")
      mine = Burl::UI::ShaderTrust::Store.load(path)
      theirs = Burl::UI::ShaderTrust::Store.load(path)
      theirs.revoke!(SG_FILE)
      theirs.save(path)
      mine.drawn!([sg_hash(SG_FIRE)])
      mine.save(path)
      mine.off?(SG_FILE).should be_true
      Burl::UI::ShaderTrust::Store.load(path).drawn?(sg_hash(SG_FIRE)).should be_true
      Burl::UI::ShaderTrust::Store.load(path).off?(SG_FILE).should be_true
    end
  end

  it "reads a store an older burl wrote, with only trusted digests" do
    with_test_dir do |dir|
      path = File.join(dir, "shader_trust.json")
      File.write(path, %({"trusted":{"#{SG_FILE}":"d1"}}))
      store = Burl::UI::ShaderTrust::Store.load(path)
      store.trusted?(SG_FILE, "d1").should be_true
      store.off?(SG_FILE).should be_false
      store.allowed?(SG_FILE, sg_hash(SG_FIRE)).should be_false
    end
  end
end

describe Burl::UI::FirstDraw do
  it "marks a shader's first draw on disk, and clears the mark once the frame is done" do
    with_test_dir do |dir|
      path = File.join(dir, "shader_trust.json")
      store = Burl::UI::ShaderTrust::Store.load(path)
      first = Burl::UI::FirstDraw.new(path)
      first.mark!(store, SG_FILE, sg_hash(SG_FIRE), "fire")
      File.exists?(first.path).should be_true
      first.settle!(store, path)
      File.exists?(first.path).should be_false
      Burl::UI::ShaderTrust::Store.load(path).drawn?(sg_hash(SG_FIRE)).should be_true
      # Drawn once, never marked again.
      first.mark!(store, SG_FILE, sg_hash(SG_FIRE), "fire")
      File.exists?(first.path).should be_false
    end
  end

  # The crash: a mark still there at the next start stops that shader.
  it "stops the shader a mark names at the next start, once" do
    with_test_dir do |dir|
      path = File.join(dir, "shader_trust.json")
      store = Burl::UI::ShaderTrust::Store.load(path)
      Burl::UI::FirstDraw.new(path).mark!(store, SG_FILE, sg_hash(SG_FIRE), "fire")
      # burl dies here: nothing settles.
      after = Burl::UI::ShaderTrust::Store.load(path)
      marks = Burl::UI::FirstDraw.recover!(after, path)
      marks.map(&.name).should eq(["fire"])
      after.stopped_in(SG_FILE).should eq([sg_hash(SG_FIRE)])
      Burl::UI::ShaderTrust::Store.load(path).stopped_in(SG_FILE).should eq([sg_hash(SG_FIRE)])
      Burl::UI::FirstDraw.recover!(Burl::UI::ShaderTrust::Store.load(path), path).should be_empty
    end
  end
end
