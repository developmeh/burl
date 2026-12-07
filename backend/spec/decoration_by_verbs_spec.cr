require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-11 (ADR-0069, records decided R1): the decoration rows
# (`shaders`, `bindings` and `shader_writes`) are reached through
# `Shaders`, `Bindings` and `ShaderWrites`, never by table name, from the
# fork, the drain and the drain's decoration helper (`DecorDrain`).
#
# The signing key comes from a fixed seed, so its fingerprint is the same
# on every run. A signature covers ids minted per run, so it is written
# `<sig>`.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/decoration_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. Helpers are
# prefixed `dcv_`, since every backend spec shares one binary.

# The files this kind moves out of, as compiled.
DCV_SOURCES = {
  "decor_drain.cr" => {{ read_file("#{__DIR__}/../src/burl/decor_drain.cr") }},
  "fork_carry.cr"  => {{ read_file("#{__DIR__}/../src/burl/fork_carry.cr") }},
  "fork_fresh.cr"  => {{ read_file("#{__DIR__}/../src/burl/fork_fresh.cr") }},
  "import.cr"      => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
}

# A decoration table by name in a statement, or `shader_writes` handed to
# a generic reader by name.
DCV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:shaders|bindings|shader_writes)\b|"shader_writes"/

private DCV_BASELINE = "#{__DIR__}/fixtures/decoration_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private DCV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

# An Ed25519 signature, as `DrainCanon` writes a blob: 128 hex digits.
private DCV_SIGNATURE = /\b[0-9a-f]{128}\b/

private DCV_DRIFT  = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(1.0); }\n"
private DCV_GRAIN  = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(0.5); }\n"
private DCV_GLOW   = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(0.25); }\n"
private DCV_DRIFT2 = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(0.75); }\n"

# A machine's key from a fixed seed, signing as a key file would.
private class DcvKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(name : String, seed : UInt8)
    @seed = Bytes.new(32, seed)
    public_key = OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

private def dcv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  saved = Burl::Attribution.process
  ENV[Burl::DeviceId::ENV_VAR] = DCV_PINNED_DEVICE
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  begin
    yield
  ensure
    Burl::Attribution.process = saved
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# Each write that names a checkpoint waits for the next millisecond, as
# sync_by_verbs_spec's `sbv_tick` says why.
private def dcv_tick : Nil
  sleep 2.milliseconds
end

private def dcv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  rows = DrainCanon.rows(db, "#{prefix}.").reject(&.table.starts_with?("#{prefix}.notes_fts")).map do |row|
    text = String.build do |io|
      row.parts.each_with_index do |part, i|
        io << part
        io << row.ids[i] if i < row.ids.size
      end
    end
    DrainCanon.row(row.table, text.gsub(DCV_SIGNATURE, "<sig>"))
  end
  all = rows + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["DCV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(DCV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

# The decoration as a reader lists it: each shader and binding with its
# times written by whether they are set, and each reach.
private def dcv_decoration(db : Burl::Database) : String
  shaders = Burl::Shaders.new(db.db).all.map { |s| "#{s.name}=#{Digest::SHA256.hexdigest(s.source)[0, 8]}" }
  bindings = Burl::Bindings.new(db.db).all.map { |b| "#{b.region}->#{b.shader}" }
  "#{shaders.join(",")} | #{bindings.join(",")}"
end

# Home, decorated: "drift" signed by lenovo, "grain" unsigned, the divider
# bound to drift with a reach, the footer rule to grain; a note "Forked".
private def dcv_home(&)
  lenovo = DcvKey.new("lenovo", 7_u8)
  dcv_pinned do
    with_test_db do |home|
      Burl::WriteTransaction.open(home.db) { |conn| Burl::Identity.record_root!(conn, lenovo.root) }
      note = Burl::Notes.new(home.db).create(nil, "Forked", body: "a line")
      dcv_tick
      saved = Burl::Attribution.device_signer
      Burl::Attribution.device_signer = lenovo
      begin
        Burl::Shaders.new(home.db, Burl::Attribution::Writer.new("lenovo", "ui", "lenovo")).create("drift", DCV_DRIFT)
      ensure
        Burl::Attribution.device_signer = saved
      end
      Burl::Shaders.new(home.db).create("grain", DCV_GRAIN)
      bindings = Burl::Bindings.new(home.db)
      bindings.set("divider", "drift")
      bindings.set("footer.rule", "grain")
      Burl::FileSettings.new(home.db, home.merkle).set!("decor.reach.divider", "32")
      dcv_tick
      home.save
      dcv_tick
      yield home, note
    end
  end
end

describe "decoration reached through its owners (plan 2184, RECORDS-11)" do
  it "names no decoration table in the fork, drain and decor-drain files" do
    touches = {} of String => Array(String)
    DCV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ DCV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A fork carries every shader and binding with home's times, each
  # binding's reach, the base it was given, and the shader writers for
  # home's shaders; and its digest matches home's.
  it "round-trips a fork's decoration" do
    dcv_home do |home, note|
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, note.id, fork_path)
        dcv_tick
        fork = Burl::Database.open(fork_path)
        begin
          matches = Burl::Fork::Fresh.of_copy(fork) == Burl::Fork::Fresh.of_home(home, note.id)
          dcv_baseline("fork", fork, "fork", [{"matches-home", matches.to_s}, {"decoration", dcv_decoration(fork)}])
        ensure
          fork.close
        end
      end
    end
  end

  # The fork changes drift's source, adds glow and binds the header to it,
  # unbinds the footer rule and removes grain; drained home, each of the
  # five writes lands, and the preview names them.
  it "round-trips a drain of a fork's decoration" do
    dcv_home do |home, note|
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, note.id, fork_path)
        dcv_tick
        fork = Burl::Database.open(fork_path)
        begin
          shaders = Burl::Shaders.new(fork.db)
          shaders.set_source("drift", DCV_DRIFT2)
          dcv_tick
          shaders.create("glow", DCV_GLOW)
          bindings = Burl::Bindings.new(fork.db)
          bindings.set("header", "glow")
          bindings.delete("footer.rule")
          dcv_tick
          shaders.delete("grain")
          fork.save
        ensure
          fork.close
        end
        dcv_tick
        report = Burl::Import.report(home, fork_path)
        home.import_from!(fork_path)
        dcv_tick
        dcv_baseline("drain", home, "home", [{"preview", report.decoration.inspect}, {"decoration", dcv_decoration(home)}])
      end
    end
  end
end
