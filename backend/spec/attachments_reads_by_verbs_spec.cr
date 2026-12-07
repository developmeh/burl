require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-8c (ADR-0069, records decided R1): the sync, the
# phone's switch, a fork's digest, a picture's bytes and the server's blobs
# reach attachments through `Attachments`, never by table name. RECORDS-8a
# and 8b moved the drains, the conflict answers, a checkout and a strip.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/attachments_reads_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. Helpers are
# prefixed `atr_`, since every backend spec shares one binary.

# The files this part moves, as compiled.
ATR_SOURCES = {
  "fork_fresh.cr"    => {{ read_file("#{__DIR__}/../src/burl/fork_fresh.cr") }},
  "picture_bytes.cr" => {{ read_file("#{__DIR__}/../src/burl/picture_bytes.cr") }},
  "serve/blobs.cr"   => {{ read_file("#{__DIR__}/../src/burl/serve/blobs.cr") }},
  "sync_exchange.cr" => {{ read_file("#{__DIR__}/../src/burl/sync_exchange.cr") }},
  "sync_up.cr"       => {{ read_file("#{__DIR__}/../src/burl/sync_up.cr") }},
}

ATR_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:sqlar|note_files|files|file_chunks|shortcuts)\b/

private ATR_BASELINE = "#{__DIR__}/fixtures/attachments_reads_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private ATR_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def atr_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = ATR_PINNED_DEVICE
  begin
    yield
  ensure
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# Each write that names a checkpoint waits for the next millisecond, as
# sync_by_verbs_spec's `sbv_tick` says why.
private def atr_tick : Nil
  sleep 2.milliseconds
end

private def atr_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def atr_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["ATR_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(ATR_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def atr_listed(db : Burl::Database) : String
  files = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.sort_by(&.title).flat_map do |n|
    files.list(n.id).map { |a| "#{n.title}/#{a.filename}/#{a.kind}" }
  end.sort.inspect
end

private SMALL = "small bytes".to_slice
private LARGE = ("large chunk " * 40).to_slice

private def atr_home(&)
  atr_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one")
      atr_tick
      files = Burl::Attachments.new(home.db)
      files.add(alpha.id, "small.txt", SMALL)
      atr_tick
      files.add_chunked(alpha.id, "large.bin", LARGE)
      atr_tick
      home.save
      atr_tick
      yield home
    end
  end
end

describe "the sync, the phone, a fork's digest and the readers of bytes through Attachments (plan 2184, RECORDS-8c)" do
  it "names no attachment table in the sync, fork, picture and blob files" do
    touches = {} of String => Array(String)
    ATR_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ ATR_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A phone forked with home's attachments; home removes one and adds
  # another; the switch onto a fresh fork matches the phone's to home's.
  # The fork's digest covers each attachment's bytes.
  it "round-trips a phone's switch matching attachments, and a fork's digest" do
    atr_home do |home|
      alpha = atr_note(home, "Alpha")
      with_scratch_path do |phone_path|
        Burl::Fork.write!(home, alpha.id, phone_path)
        atr_tick
        phone = Burl::Database.open(phone_path)
        begin
          digest_before = Burl::Fork::Fresh.of_copy(phone).to_s
          files = Burl::Attachments.new(home.db)
          files.remove(files.list(alpha.id).find! { |a| a.filename == "small.txt" })
          atr_tick
          files.add(alpha.id, "added.txt", "added at home".to_slice)
          atr_tick
          home.save
          atr_tick
          with_scratch_path do |fresh_path|
            result = Burl::Fork.write!(home, alpha.id, fresh_path)
            atr_tick
            fresh = Burl::Database.open(fresh_path)
            begin
              payload = Burl::SyncExchange.down(home, "SHA256:phone", alpha.stable_id,
                held_roots: [phone.merkle.root_hash], fork: fresh, copy_id: result.copy_id)
              Burl::SyncExchange.apply!(phone, payload)
              bytes = {Burl::Attachments.content_digest("added at home".to_slice) => "added at home".to_slice}
              Burl::SyncExchange.switch!(phone, payload.live.not_nil!) { |hash| bytes[hash]? || raise "asked for #{hash}" }
            ensure
              fresh.close
            end
          end
          atr_baseline("switch", phone, "phone", [{"listed", atr_listed(phone)},
                                                  {"fork-digest-before", digest_before},
                                                  {"fork-digest-after", Burl::Fork::Fresh.of_copy(phone).to_s}])
        ensure
          phone.close
        end
      end
    end
  end

  # What a send says about attachments: whether each digest's bytes are
  # held here, and each embedded file's mode alongside its row.
  it "round-trips what a send reads of attachments" do
    atr_home do |home|
      up = Burl::SyncExchange.up(home, [] of String, false)
      empty = Burl::SyncExchange::EMPTY_DIGEST
      answers = [{"held-small", Burl::SyncExchange.held_bytes?(home, Burl::Attachments.content_digest(SMALL)).to_s},
                 {"held-large", Burl::SyncExchange.held_bytes?(home, Burl::Attachments.content_digest(LARGE)).to_s},
                 {"held-none", Burl::SyncExchange.held_bytes?(home, "f" * 64).to_s},
                 {"held-empty", Burl::SyncExchange.held_bytes?(home, empty).to_s},
                 {"modes", up.notes.flat_map(&.attachments).map { |a| "#{a.filename}:#{a.kind}:#{a.mode}" }.sort.inspect}]
      atr_baseline("send", home, "home", answers)
    end
  end

  # A picture's bytes and name, read by its digest, from either layout.
  it "round-trips a picture's bytes and name by digest" do
    atr_home do |home|
      pictures = Burl::PictureBytes.new(home.db)
      answers = [SMALL, LARGE, "absent".to_slice].map_with_index do |bytes, i|
        hash = Burl::Attachments.content_digest(bytes)
        {"picture#{i}", {pictures.filename(hash), pictures.read(hash).try(&.size)}.inspect}
      end
      atr_baseline("pictures", home, "home", answers)
    end
  end
end
