require "./spec_helper"
require "./support/drain_canon"
require "./support/router_pair_rig"
require "../src/burl/phone_engine"

# Plan 2184 RECORDS-10 (ADR-0069, records decided R1): the identity rows
# (`identity_keys`, `alias_certificates`, `cross_signatures`,
# `key_revocations`, `trust_records`, `guidance_writes`,
# `line_attributions` and `attribution_writes`) are reached through
# `Identity::Rows`, `Identity::Link` and `Attribution`, never by table
# name, from the fork, the drain, the sync, the phone and the pairing
# server. `Attribution.line_author` reads a line's drain through `Drains`
# and its conflict through `Conflicts`, which ends the one statement
# drains_by_verbs_spec and conflicts_by_verbs_spec held for this kind.
#
# The keys come from fixed seeds, so fingerprints and public keys are the
# same on every run. A signature covers ids minted per run, so it is
# written `<sig>`; whether it verifies is asked of the readers. The
# pairing round trip's keys are the router rig's, minted per run, so its
# fingerprints are written by role.
#
# The phone side of that round trip holds both halves and still reads its
# link as `None`. That is the rig, not the product: the halves name the
# rig's notebook "a", and the phone's file here is a scratch notebook with
# an id of its own, so neither half verifies for it. The rows are what
# the record holds; the state only says the rig's file is not "a".
#
# The drain's "plan-edited" author is nil because the copy's line is
# edited with `Blocks#set_text`, which records no attribution. An edit the
# app makes (`Notes#set_body`) does, and the drain then carries it home
# (plan 2184 backlog, DRAIN-AUTHOR).
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/identity_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, and the answers the readers give. Helpers are prefixed `idv_`,
# since every backend spec shares one binary.

# The files this kind moves out of, as compiled.
IDV_SOURCES = {
  "fork_carry.cr"        => {{ read_file("#{__DIR__}/../src/burl/fork_carry.cr") }},
  "fork_fresh.cr"        => {{ read_file("#{__DIR__}/../src/burl/fork_fresh.cr") }},
  "import.cr"            => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
  "phone_engine.cr"      => {{ read_file("#{__DIR__}/../src/burl/phone_engine.cr") }},
  "serve/client_pair.cr" => {{ read_file("#{__DIR__}/../src/burl/serve/client_pair.cr") }},
  "serve/host_pair.cr"   => {{ read_file("#{__DIR__}/../src/burl/serve/host_pair.cr") }},
  "sync_exchange.cr"     => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
  "sync_tree.cr"         => {{ read_file("#{__DIR__}/../src/burl/sync_tree.cr") }},
}

# An identity table by name, or any table by a variable, which is how the
# copies named them, or a list of identity tables kept beside a caller.
IDV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:(?:identity_keys|alias_certificates|cross_signatures|key_revocations|trust_records|guidance_writes|line_attributions|attribution_writes)\b|#\{table\})|IDENTITY_TABLES\s*=/

# `Attribution`, which owns the attribution rows, and the drain and
# conflict tables its join named.
IDV_AUTHOR_SOURCE = {{ read_file("#{__DIR__}/../src/burl/attribution.cr") }}
IDV_AUTHOR_TOUCH  = /\b(?:FROM|JOIN)\s+(?:imports|merge_conflicts)\b/

private IDV_BASELINE = "#{__DIR__}/fixtures/identity_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private IDV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

# An Ed25519 signature, as `DrainCanon` writes a blob: 128 hex digits.
private IDV_SIGNATURE = /\b[0-9a-f]{128}\b/

# A machine's key from a fixed seed, signing as a key file would.
private class IdvKey
  include Burl::Identity::Signs

  getter root : Burl::Identity::Root

  def initialize(name : String, seed : UInt8)
    @seed = Bytes.new(32, seed)
    public_key = OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).raw_public_key
    @root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, name, "/nonexistent/#{name}")
  end

  def fingerprint : String
    @root.fingerprint
  end

  def sign(statement : Bytes) : Bytes
    OpenSSL::PKey::Ed25519.from_raw_private_key(@seed).sign(Burl::Identity.signed_data(statement))
  end
end

private record IdvKeys, lenovo : IdvKey, mac : IdvKey, dana : IdvKey, air : IdvKey

private def idv_keys : IdvKeys
  IdvKeys.new(IdvKey.new("lenovo", 1_u8), IdvKey.new("pauls-mbp", 2_u8), IdvKey.new("dana-mbp", 3_u8), IdvKey.new("dana-air", 4_u8))
end

private def idv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  saved = Burl::Attribution.process
  ENV[Burl::DeviceId::ENV_VAR] = IDV_PINNED_DEVICE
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
private def idv_tick : Nil
  sleep 2.milliseconds
end

# `block` run with `machine` signing its writes, as a person's are.
private def idv_as(machine : IdvKey, &)
  saved = Burl::Attribution.device_signer
  Burl::Attribution.device_signer = machine
  begin
    yield Burl::Attribution::Writer.new(machine.root.name, "ui", machine.root.name)
  ensure
    Burl::Attribution.device_signer = saved
  end
end

private def idv_roots(db : Burl::Database, *machines : IdvKey) : Nil
  Burl::WriteTransaction.open(db.db) do |conn|
    machines.each { |m| Burl::Identity.record_root!(conn, m.root) }
  end
end

private def idv_link(db : Burl::Database, a : IdvKey, b : IdvKey) : Nil
  idv_roots(db, a, b)
  Burl::Identity::Link.sign_half!(db.db, a, b.fingerprint)
  Burl::Identity::Link.sign_half!(db.db, b, a.fingerprint)
end

# Every row of `db` as `DrainCanon` labels it, less the full-text index
# (nfv_baseline says why), with each signature written `<sig>` and each
# fingerprint in `roles` written as its role.
private def idv_rows(db : Burl::Database, prefix : String, roles : Hash(String, String)) : Array(DrainCanon::Row)
  DrainCanon.rows(db, "#{prefix}.").reject(&.table.starts_with?("#{prefix}.notes_fts")).map do |row|
    text = String.build do |io|
      row.parts.each_with_index do |part, i|
        io << part
        io << row.ids[i] if i < row.ids.size
      end
    end
    DrainCanon.row(row.table, idv_roles(text.gsub(IDV_SIGNATURE, "<sig>"), roles))
  end
end

# `text` with each value in `roles` written as its role, only where it
# stands alone: a copy's id prefix is also the start of the copy's id.
private def idv_roles(text : String, roles : Hash(String, String)) : String
  roles.reduce(text) do |acc, (value, role)|
    acc.gsub(Regex.new("(?<![A-Za-z0-9+/])#{Regex.escape(value)}(?![A-Za-z0-9+/])"), "<#{role}>")
  end
end

private def idv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String},
                         roles : Hash(String, String) = {} of String => String) : Nil
  all = idv_rows(db, prefix, roles) + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", idv_roles(text, roles)) }
  got = DrainCanon.digest(all)
  if path = ENV["IDV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(IDV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def idv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def idv_line(db : Burl::Database, title : String, index : Int32) : String
  Burl::Blocks.new(db.db).of(idv_note(db, title).id)[index].stable_id
end

# What the card says of a line's author, with a copy's id prefix written
# by whether it is there: it is minted per run.
private def idv_author(db : Burl::Database, stable_id : String) : String
  block = Burl::Blocks.new(db.db).find(stable_id).not_nil!
  author = Burl::Attribution.line_author(db.db, stable_id, block.text, block.rich_spans)
  author.inspect.gsub(/copy: "[0-9a-f]{8}"/, %(copy: "<copy>"))
end

# Home, lenovo's: linked with pauls-mbp, trusting dana-mbp, with "Plan"
# (three lines, and guidance lenovo signed), a child dana-mbp wrote, and a
# note "Other" outside every fork.
private def idv_home(&)
  keys = idv_keys
  idv_pinned do
    with_test_db do |home|
      idv_link(home, keys.lenovo, keys.mac)
      idv_roots(home, keys.dana)
      Burl::Identity::Trust.record!(home.db, keys.lenovo, keys.dana.fingerprint, "trusted")
      idv_tick
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "p1\np2\np3")
      idv_tick
      idv_as(keys.dana) { |writer| Burl::Notes.new(home.db, writer: writer).create(plan.id, "From dana", body: "dana's line") }
      idv_tick
      idv_as(keys.lenovo) do |writer|
        guidance = Burl::Guidance.new(home.db, writer: writer)
        guidance.set(plan.id, ["a rule lenovo wrote"])
        guidance.accept!(plan.id)
      end
      idv_tick
      notes.create(nil, "Other", body: "o1\no2")
      idv_tick
      home.save
      idv_tick
      yield home, plan, keys
    end
  end
end

describe "identity rows reached through their owners (plan 2184, RECORDS-10)" do
  it "names no identity table in the fork, drain, sync, phone and pairing files" do
    touches = {} of String => Array(String)
    IDV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ IDV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  it "names no drain or conflict table in Attribution" do
    IDV_AUTHOR_SOURCE.lines.select { |line| line =~ IDV_AUTHOR_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      .should eq([] of String)
  end

  # A fork of "Plan": every key, half and trust record, the attributions
  # of its lines, the writes they name, and the guidance writers of its
  # notes; and whether its digest matches home's.
  it "round-trips a fork's identity rows" do
    idv_home do |home, plan, _keys|
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, plan.id, fork_path)
        idv_tick
        fork = Burl::Database.open(fork_path)
        begin
          matches = Burl::Fork::Fresh.of_copy(fork) == Burl::Fork::Fresh.of_home(home, plan.id)
          idv_baseline("fork", fork, "fork", [{"matches-home", matches.to_s}])
        ensure
          fork.close
        end
      end
    end
  end

  # A copy that links dana's two machines, has lenovo end pauls-mbp's
  # key, edits one line and takes the other side of a conflict, drained
  # home: the union, the preview's link rows, and each line's author as
  # the card reads it, the conflicted line once its theirs is kept.
  it "round-trips a drain's identity rows and the authors it leaves" do
    idv_home do |home, _plan, keys|
      with_scratch_path do |copy_path|
        copy_id = home.publish_copy_to(copy_path)
        idv_tick
        copy = Burl::Database.open(copy_path)
        begin
          idv_link(copy, keys.dana, keys.air)
          Burl::Identity::Link.revoke_key!(copy.db, keys.lenovo, keys.mac.fingerprint)
          blocks = Burl::Blocks.new(copy.db)
          blocks.set_text(idv_line(copy, "Plan", 1), "p2, on the copy")
          blocks.set_text(idv_line(copy, "Other", 0), "o1, on the copy")
          copy.save
        ensure
          copy.close
        end
        idv_tick
        Burl::Blocks.new(home.db).set_text(idv_line(home, "Other", 0), "o1, at home")
        home.save
        idv_tick
        report = Burl::Import.report(home, copy_path)
        result = home.import_from!(copy_path)
        idv_tick
        pending = Burl::Conflicts.pending(home)
        pending.each { |c| Burl::Conflicts.resolve!(home, c.id, Burl::Conflicts::Resolution::Theirs) }
        idv_tick
        authors = {"plan-edited" => idv_line(home, "Plan", 1), "plan-kept" => idv_line(home, "Plan", 0),
                   "dana" => idv_line(home, "From dana", 0), "other-theirs" => idv_line(home, "Other", 0),
                   "other-home" => idv_line(home, "Other", 1)}
        answers = [{"links", report.identity_links.inspect}, {"kept", report.identity_kept.inspect},
                   {"revocations", report.revocations_arrived.to_s}, {"conflicts", result.conflict_count.to_s}]
        authors.each { |(name, sid)| answers << {"author-#{name}", idv_author(home, sid)} }
        idv_baseline("drain", home, "home", answers, {copy_id[0, 8] => "copy"})
      end
    end
  end

  # A phone's copy: how many answers home has not confirmed, with no
  # baseline (its own host's writes) and with one, and its last write.
  it "round-trips the phone's count of unconfirmed writes" do
    idv_pinned do
      with_scratch_path do |path|
        db = Burl::Database.create(path)
        begin
          here = Burl::Attribution::Writer.new("paul", "ui", Burl::Attribution.host)
          there = Burl::Attribution::Writer.new("paul", "ui", "elsewhere")
          Burl::Notes.new(db.db, writer: here).create(nil, "Here", body: "h1\nh2")
          Burl::Notes.new(db.db, writer: there).create(nil, "There", body: "t1")
          db.save
        ensure
          db.close
        end
        answers = [] of {String, String}
        answers << {"pending-no-baseline", Burl::PhoneEngine.pending_at(path).to_s}
        last = Burl::PhoneEngine.last_write(path)
        answers << {"last-write", last.to_s}
        File.write("#{path}#{Burl::PhoneEngine::QUEUE_SUFFIX}", "#{last - 1}\n")
        answers << {"pending-baseline", Burl::PhoneEngine.pending_at(path).to_s}
        File.write("#{path}#{Burl::PhoneEngine::QUEUE_SUFFIX}", "#{last}\n")
        answers << {"pending-confirmed", Burl::PhoneEngine.pending_at(path).to_s}
        reopened = Burl::Database.open(path)
        begin
          idv_baseline("phone", reopened, "phone", answers)
        ensure
          reopened.close
        end
      end
    end
  end

  # The pairing server: a phone asks, home accepts, and home ends the
  # phone's key; the phone records its half and home's. Home's file and
  # the phone's, with each link's state as read on either side.
  it "round-trips a pairing's halves and a revocation, on both sides" do
    # Pinned before the rig makes its notebook: its line carries the device.
    idv_pinned do
      with_pair_rig(["a"]) do |rig|
        roles = {rig.home.fingerprint => "desk", rig.phone.fingerprint => "pixel"}
        with_scratch_path do |phone_path|
          phone = Burl::Database.create(phone_path)
          begin
            ticket = rig.ask("a")
            Burl::Serve::Client.record_asked!(phone.db, rig.phone, ticket)
            rig.cli("accept", ticket.id)[0].should eq(0)
            answer = Burl::Serve::Client.pair_poll(rig.url("a"), ticket, rig.phone.fingerprint)
            Burl::Serve::Client.record_accepted!(phone.db, rig.phone, ticket, answer.home_half.not_nil!)
            phone.save
            rig.cli("revoke-key", "a", rig.phone.fingerprint)[0].should eq(0)
            idv_baseline("pair-phone", phone, "phone",
              [{"state", Burl::Identity::Link.state(phone.db, rig.phone.fingerprint, rig.home.fingerprint).to_s}], roles)
          ensure
            phone.close
          end
        end
        rig.control.call("pause", {"name" => "a"})
        home = Burl::Database.open(rig.paths["a"])
        begin
          idv_baseline("pair-home", home, "home",
            [{"state", Burl::Identity::Link.state(home.db, rig.home.fingerprint, rig.phone.fingerprint).to_s},
             {"revoked", Burl::Identity::Link.revoked?(home.db, rig.phone.fingerprint).to_s}], roles)
        ensure
          home.close
          rig.control.call("resume", {"name" => "a"})
        end
      end
    end
  end
end
