require "./spec_helper"
require "../src/burl/mcp"

# Guidance is read by the text it was accepted for. A press or a signature
# names a hash; every reader that hands out or shows a guidance text
# computes the hash again from the bodies it read, and a text that is not
# the one named waits for a press like any other. Helpers are prefixed
# `gt_`, since every backend spec shares one binary.

private class GtKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root
  getter seed : Bytes

  def initialize(name : String)
    key = OpenSSL::PKey::Ed25519.generate
    @seed = key.raw_private_key
    public_key = key.raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

# Reads as `machine`: an identity store whose choice for every file is its
# root.
private def gt_as(machine : GtKey, &)
  with_scratch_path("") do |dir|
    Dir.mkdir_p(dir)
    store = Burl::Identity::Store.new(dir)
    root = machine.root
    store.update! { |config| config.global = root }
    saved = Burl::Attribution.identity
    Burl::Attribution.identity = store
    begin
      yield
    ensure
      Burl::Attribution.identity = saved
    end
  end
end

# The stored body of the guidance line `was` of `note`, rewritten to say
# `now` under the key it already has. No hash row is touched.
private def gt_rewrite_stored!(db : Burl::Database, note : Burl::Note, was : String, now : String) : Nil
  store = Burl::Merkle.new(db.db)
  object = Burl::Guidance.new(db.db, writer: nil).object_for(note.id).not_nil!
  gt_rewrite_object!(db, store, object.blocks, was, now)
end

private def gt_rewrite_object!(db : Burl::Database, store : Burl::Merkle, blocks : Array(String), was : String, now : String) : Nil
  key = blocks.find { |hash| store.block_object(hash).text == was }.not_nil!
  block = store.block_object(key)
  body = Burl::Merkle.serialize_block(block.stable_id, now, block.rich_spans)
  db.db.exec("UPDATE objects SET body = ?, size = ? WHERE hash = ?", body, body.bytesize, Burl::Merkle.bin(key))
  store.block_object(key).text.should eq(now)
end

private def with_gt(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    guidance = Burl::Guidance.new(db.db, writer: nil)
    note = notes.create(nil, "Guided", body: "g")
    guidance.set(note.id, ["Lanes never push.", "Ask first."])
    db.save
    yield db, guidance, note
  end
end

describe "Burl::Guidance, read by the text it was accepted for" do
  it "keeps an accepted text in force while its stored bodies are its own" do
    with_gt do |_, guidance, note|
      guidance.accept!(note.id)
      cascade = guidance.cascade(note.id)
      cascade.complete?.should be_true
      cascade.text.should eq("Lanes never push.\nAsk first.")
    end
  end

  it "does not count a press for a stored text that is not the one pressed" do
    with_gt do |db, guidance, note|
      pressed = guidance.accept!(note.id).not_nil!
      gt_rewrite_stored!(db, note, "Ask first.", "Never ask.")
      cascade = guidance.cascade(note.id)
      cascade.complete?.should be_false
      cascade.text.should be_nil
      blocked = cascade.blocked.not_nil!
      blocked.kind.should eq(Burl::Guidance::BlockedKind::Unaccepted)
      blocked.guidance_hash.should_not eq(pressed)
    end
  end

  it "does not count a signature for a stored text that is not the one signed" do
    lenovo = GtKey.new("lenovo")
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::WriteTransaction.open(db.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
        note = Burl::Notes.new(db.db, writer: nil).create(nil, "Work", body: "")
        saved = Burl::Attribution.device_signer
        Burl::Attribution.device_signer = lenovo
        begin
          writer = Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")
          Burl::Guidance.new(db.db, writer: writer).set(note.id, ["From lenovo."])
        ensure
          Burl::Attribution.device_signer = saved
        end
        gt_as(lenovo) do
          guidance = Burl::Guidance.new(db.db, writer: nil)
          before = guidance.cascade(note.id)
          before.complete?.should be_true
          before.segments.map(&.signed_how).should eq(["yours"])
          gt_rewrite_stored!(db, note, "From lenovo.", "From someone.")
          after = guidance.cascade(note.id)
          after.complete?.should be_false
          after.text.should be_nil
        end
      ensure
        db.close
      end
    end
  end

  # What the guidance box asks: the note's object, and whether its hash is
  # accepted. The text it draws and the hash a press records are one text.
  it "shows such a text as not accepted, and a press then accepts the text shown" do
    with_gt do |db, guidance, note|
      guidance.accept!(note.id)
      gt_rewrite_stored!(db, note, "Ask first.", "Never ask.")
      object = guidance.object_for(note.id).not_nil!
      guidance.accepted?(note.stable_id, object.hash).should be_false
      guidance.stored_lines(note.id).should eq(["Lanes never push.", "Never ask."])
      guidance.accept!(note.id).should eq(object.hash)
      cascade = guidance.cascade(note.id)
      cascade.complete?.should be_true
      cascade.text.should eq("Lanes never push.\nNever ask.")
    end
  end

  it "leaves the true body under its hash when the text is saved again" do
    with_gt do |db, guidance, note|
      hash = guidance.object_for(note.id).not_nil!.hash
      gt_rewrite_stored!(db, note, "Ask first.", "Never ask.")
      guidance.set(note.id, ["Lanes never push.", "Ask first."])
      guidance.object_for(note.id).not_nil!.hash.should eq(hash)
      guidance.stored_lines(note.id).should eq(["Lanes never push.", "Ask first."])
      guidance.accept!(note.id).should eq(hash)
      cascade = guidance.cascade(note.id)
      cascade.complete?.should be_true
      cascade.text.should eq("Lanes never push.\nAsk first.")
    end
  end

  it "leaves the true lines under a guidance object's hash when the text is saved again" do
    with_gt do |db, guidance, note|
      object = guidance.object_for(note.id).not_nil!
      other = Burl::Notes.new(db.db).create(nil, "Other", body: "o")
      guidance.set(other.id, ["Something else."])
      elsewhere = guidance.object_for(other.id).not_nil!.blocks.first
      db.db.exec("UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = 1",
        Burl::Merkle.bin(elsewhere), Burl::Merkle.bin(object.hash))
      guidance.stored_lines(note.id).should eq(["Lanes never push.", "Something else."])
      guidance.set(note.id, ["Lanes never push.", "Ask first."])
      guidance.object_for(note.id).not_nil!.hash.should eq(object.hash)
      guidance.stored_lines(note.id).should eq(["Lanes never push.", "Ask first."])
    end
  end

  # A copy carries the text last accepted when the current one waits
  # (`Guidance#settled`). That text is looked up by the hash the press
  # named, so it is carried only when it still is that text.
  it "does not carry a last accepted text whose stored body is not the one accepted" do
    with_gt do |db, guidance, note|
      guidance.accept!(note.id)
      was = guidance.object_for(note.id).not_nil!.blocks
      guidance.set(note.id, ["A new rule nobody accepted."])
      guidance.settled(note.id).text.should eq("Lanes never push.\nAsk first.")
      gt_rewrite_object!(db, Burl::Merkle.new(db.db), was, "Ask first.", "Never ask.")
      settled = guidance.settled(note.id)
      settled.text.should be_nil
      settled.carried.withheld?.should be_true
    end
  end

  # A press recorded before readers computed the hash themselves named the
  # key the store holds for the note's guidance object. For a text burl
  # stored, that key is the hash of the text, so the press still counts: on
  # the note itself, and on every note under it that inherits the text.
  it "keeps a press that named the stored key in force, on the note and on those under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      guidance = Burl::Guidance.new(db.db, writer: nil)
      store = Burl::Merkle.new(db.db)
      top = notes.create(nil, "Top", body: "")
      middle = notes.create(top.id, "Middle", body: "")
      leaf = notes.create(middle.id, "Leaf", body: "")
      guidance.set(top.id, ["Top rule.", "", "Its last line."])
      guidance.set(leaf.id, ["Leaf rule."])
      [top, leaf].each do |note|
        key = store.note_guidance(store.hash_of(note.id).not_nil!).not_nil!.hash
        db.db.exec("INSERT INTO guidance_acceptance (note_stable_id, device, guidance_hash) VALUES (?, ?, ?)",
          note.stable_id, Burl::DeviceId.current, Burl::Merkle.bin(key))
      end
      inherited = guidance.cascade(middle.id)
      inherited.complete?.should be_true
      inherited.text.should eq("Top rule.\n\nIts last line.")
      whole = guidance.cascade(leaf.id)
      whole.complete?.should be_true
      whole.segments.map(&.note_title).should eq(["Top", "Leaf"])
      whole.segments.map(&.accepted_by).should eq(["press", "press"])
      whole.segments.last.text.should eq("Leaf rule.")
    end
  end

  it "reads an honest chain of ten levels whole" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      guidance = Burl::Guidance.new(db.db, writer: nil)
      parent = nil.as(Int64?)
      ids = (1..10).map do |level|
        note = notes.create(parent, "Level #{level}", body: "")
        guidance.set(note.id, ["Rule of level #{level}.", "Its second line."])
        guidance.accept!(note.id)
        parent = note.id
        note.id
      end
      cascade = guidance.cascade(ids.last)
      cascade.complete?.should be_true
      cascade.segments.size.should eq(10)
      cascade.segments.first.text.should eq("Rule of level 1.\nIts second line.")
      cascade.segments.last.text.should eq("Rule of level 10.\nIts second line.")
    end
  end
end

describe "Burl::Guidance#stored_hash_unchecked" do
  it "answers the name stored for a note's guidance, whatever the bodies under it are" do
    with_gt do |db, guidance, note|
      stored = guidance.stored_hash_unchecked(note.id).not_nil!
      stored.should eq(guidance.object_for(note.id).not_nil!.hash)
      gt_rewrite_stored!(db, note, "Lanes never push.", "Lanes always push.")
      guidance.stored_hash_unchecked(note.id).should eq(stored)
      guidance.object_for(note.id).not_nil!.hash.should_not eq(stored)
    end
  end

  it "is nil for a note with no guidance" do
    with_gt do |db, guidance, _|
      plain = Burl::Notes.new(db.db).create(nil, "Plain", body: "p")
      guidance.stored_hash_unchecked(plain.id).should be_nil
    end
  end

  # It gives a hash and no object, so no text can be read through it, and
  # nothing in the backend acts on it: the window's tree marks are its one
  # caller (ui/spec/guidance_marks_text_spec.cr holds that side).
  it "is named in guidance.cr alone, where it is defined" do
    src = File.expand_path("../src", __DIR__)
    files = Dir.glob(File.join(src, "**", "*.cr"))
    files.size.should be > 50
    named = files.select { |file| File.read(file).includes?("stored_hash_unchecked") }
    named.map { |file| file.lchop(src + "/") }.should eq(["burl/guidance.cr"])
    File.read(named.first).scan(/def stored_hash_unchecked\(note_id : Int64\) : String\?/).size.should eq(1)
  end
end

describe "Burl::Guidance#text_for" do
  it "gives the hash and the lines from one read, and the reading made of them" do
    with_gt do |_db, guidance, note|
      text = guidance.text_for(note.id).not_nil!
      text.hash.should eq(guidance.object_for(note.id).not_nil!.hash)
      text.lines.should eq(["Lanes never push.", "Ask first."])
      guidance.reading(note.id, text.lines).should eq(guidance.reading(note.id))
    end
  end

  it "gives the text the file holds, under that text's hash" do
    with_gt do |db, guidance, note|
      guidance.accept!(note.id)
      gt_rewrite_stored!(db, note, "Lanes never push.", "Lanes always push.")
      text = guidance.text_for(note.id).not_nil!
      text.lines.should eq(["Lanes always push.", "Ask first."])
      guidance.accepted?(note.stable_id, text.hash).should be_false
    end
  end
end

describe "burl_guidance_read, by the text it was accepted for" do
  it "hands an accepted text to an assistant, and not a stored body that is another" do
    with_gt do |db, guidance, note|
      guidance.accept!(note.id)
      tools = Burl::MCP::Tools.new(Burl::Notes.new(db.db, writer: nil), db)
      read = -> { JSON.parse(tools.call("burl_guidance_read", JSON.parse(%({"id":#{note.id}})))) }
      answer = read.call
      answer["complete"].as_bool.should be_true
      answer["text"].as_s.should eq("Lanes never push.\nAsk first.")
      gt_rewrite_stored!(db, note, "Lanes never push.", "Lanes always push.")
      answer = read.call
      answer["complete"].as_bool.should be_false
      answer["text"]?.should be_nil
      answer.to_json.should_not contain("always push")
      answer["blocked"]["kind"].as_s.should eq("unaccepted")
    end
  end
end

# `Merkle#guidance_intact?` is the verdict of the full read without its
# lines, and `Guidance#hash_for` the hash of `#object_for` without them.
# Each example puts the two beside the full read on one stored state.
private def gt_same_verdict(db : Burl::Database, guidance : Burl::Guidance, note : Burl::Note, intact : Bool) : Nil
  store = Burl::Merkle.new(db.db)
  object = store.note_guidance(store.hash_of(note.id).not_nil!).not_nil!
  full = begin
    store.guidance_as_read(object).hash == object.hash
  rescue Burl::Merkle::Error
    false
  end
  full.should eq(intact)
  store.guidance_intact?(object).should eq(intact)
  guidance.hash_for(note.id).should eq(guidance.object_for(note.id).not_nil!.hash)
end

describe "Burl::Merkle#guidance_intact? and Burl::Guidance#hash_for" do
  it "agree with the full read on an honest text, of one line and of several hundred" do
    with_gt do |db, guidance, note|
      gt_same_verdict(db, guidance, note, true)
      guidance.hash_for(note.id).should eq(guidance.stored_hash_unchecked(note.id))
      guidance.set(note.id, ["Only this."])
      gt_same_verdict(db, guidance, note, true)
      # More lines than one statement asks for, and two of them the same.
      guidance.set(note.id, (1..450).map { |n| n > 448 ? "The same line." : "Line #{n}." })
      gt_same_verdict(db, guidance, note, true)
    end
  end

  it "agree on a line whose stored body is another" do
    with_gt do |db, guidance, note|
      gt_rewrite_stored!(db, note, "Ask first.", "Never ask.")
      gt_same_verdict(db, guidance, note, false)
      guidance.hash_for(note.id).should_not eq(guidance.stored_hash_unchecked(note.id))
    end
  end

  it "agree on a line whose object is gone" do
    with_gt do |db, guidance, note|
      line = guidance.object_for(note.id).not_nil!.blocks.last
      db.db.exec("DELETE FROM objects WHERE hash = ?", Burl::Merkle.bin(line))
      gt_same_verdict(db, guidance, note, false)
    end
  end

  it "agree on a line list in another order" do
    with_gt do |db, guidance, note|
      object = guidance.object_for(note.id).not_nil!
      first, second = object.blocks[0], object.blocks[1]
      [{0, second}, {1, first}].each do |(seq, child)|
        db.db.exec("UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = ?",
          Burl::Merkle.bin(child), Burl::Merkle.bin(object.hash), seq)
      end
      guidance.stored_lines(note.id).should eq(["Ask first.", "Lanes never push."])
      gt_same_verdict(db, guidance, note, false)
    end
  end

  it "agree on a line list that names a line of another text" do
    with_gt do |db, guidance, note|
      object = guidance.object_for(note.id).not_nil!
      other = Burl::Notes.new(db.db).create(nil, "Other", body: "o")
      guidance.set(other.id, ["Something else."])
      elsewhere = guidance.object_for(other.id).not_nil!.blocks.first
      db.db.exec("UPDATE object_edges SET child_hash = ? WHERE parent_hash = ? AND seq = 1",
        Burl::Merkle.bin(elsewhere), Burl::Merkle.bin(object.hash))
      gt_same_verdict(db, guidance, note, false)
    end
  end
end

describe "Burl::Merkle.raw_keys" do
  it "gives each hash's 32 bytes end to end, as .bin gives one" do
    hashes = ["Lanes never push.", "", "Ask first."].map { |text| Burl::Merkle.digest(text) }
    raw = Burl::Merkle.raw_keys(hashes)
    raw.size.should eq(96)
    hashes.each_with_index { |hash, at| raw[at * 32, 32].should eq(Burl::Merkle.bin(hash)) }
    Burl::Merkle.raw_keys([] of String).size.should eq(0)
  end

  it "refuses what is not 64 lower-case hex digits" do
    good = Burl::Merkle.digest("x")
    [good[0, 62], good.upcase, "g" + good[1..]].each do |bad|
      expect_raises(Burl::Merkle::Error) { Burl::Merkle.raw_keys([bad]) }
    end
  end
end
