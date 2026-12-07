require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-8a (ADR-0069, records decided R1): the drains reach
# attachments, all four layouts (`sqlar`, `note_files` with `files` and
# `file_chunks`, and `shortcuts`), through `Attachments`, never by table
# name. That includes the two UNIONs over every layout that RECORDS-4 held
# for this kind. Conflicts, a checkout, a strip, the sync and the phone
# move in RECORDS-8b and 8c.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/attachments_drain_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. Helpers are
# prefixed `adv_`, since every backend spec shares one binary.

# The files this part moves, as compiled.
ADV_SOURCES = {
  "import_attachments.cr" => {{ read_file("#{__DIR__}/../src/burl/import_attachments.cr") }},
  "import_objects.cr"     => {{ read_file("#{__DIR__}/../src/burl/import_objects.cr") }},
}

ADV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:sqlar|note_files|files|file_chunks|shortcuts)\b/

private ADV_BASELINE = "#{__DIR__}/fixtures/attachments_drain_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private ADV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def adv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = ADV_PINNED_DEVICE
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
private def adv_tick : Nil
  sleep 2.milliseconds
end

private def adv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def adv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

# A path whose file name is the same on every run: a drain records the
# copy's name as each shortcut's `origin`.
private def adv_named_path(name : String, &)
  with_scratch_path(".d") do |dir|
    Dir.mkdir_p(dir)
    yield File.join(dir, name)
  end
end

private def adv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["ADV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(ADV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def adv_listed(db : Burl::Database) : String
  files = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.sort_by(&.title).flat_map do |n|
    files.list(n.id).map { |a| "#{n.title}/#{a.filename}/#{a.kind}/#{a.external_path}" }
  end.sort.inspect
end

# Home's notes: Alpha with an embedded and a chunked file, Beta with a
# shortcut.
private def adv_home(&)
  adv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one")
      adv_tick
      beta = notes.create(nil, "Beta", body: "two")
      adv_tick
      files = Burl::Attachments.new(home.db)
      files.add(alpha.id, "small.txt", "small bytes".to_slice)
      adv_tick
      files.add_chunked(alpha.id, "large.bin", ("chunked " * 40).to_slice)
      adv_tick
      files.add_shortcut(beta.id, "/Users/paul/huge.mov")
      adv_tick
      home.save
      adv_tick
      yield home
    end
  end
end

describe "the drains reach attachments through Attachments (plan 2184, RECORDS-8a)" do
  it "names no attachment table in the drain files" do
    touches = {} of String => Array(String)
    ADV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ ADV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A copy adds an embedded and a chunked file, removes home's embedded
  # one, adds a shortcut, and renames home's chunked file; the drain
  # brings every change home.
  it "round-trips a file drain of every layout" do
    adv_home do |home|
      adv_named_path("laptop.burl") do |copy_path|
        home.publish_copy_to(copy_path)
        adv_tick
        adv_open(copy_path) do |copy|
          files = Burl::Attachments.new(copy.db)
          alpha = adv_note(copy, "Alpha").id
          files.add(alpha, "new.txt", "new bytes".to_slice)
          files.add_chunked(alpha, "new.bin", ("fresh " * 50).to_slice)
          files.remove(files.list(alpha).find! { |a| a.filename == "small.txt" })
          files.add_shortcut(adv_note(copy, "Beta").id, "/Users/paul/clip.wav")
          files.rename(files.list(alpha).find! { |a| a.filename == "large.bin" }, "renamed.bin")
        end
        adv_tick
        home.import_from!(copy_path)
        adv_baseline("file-drain", home, "home", [{"listed", adv_listed(home)}])
      end
    end
  end

  # A copy whose attachment row was edited outside burl, its name or its
  # bytes, is refused whole before anything is read out of it.
  it "round-trips the two refusals of a copy edited outside burl" do
    adv_home do |home|
      answers = [] of {String, String}
      {"name"        => "UPDATE sqlar SET filename = '../escape.txt', name = 'notes/' || note_id || '/../escape.txt' WHERE filename = 'small.txt'",
       "sqlar-bytes" => "UPDATE sqlar SET content_hash = '#{"0" * 64}' WHERE filename = 'small.txt'",
       "chunk-bytes" => "UPDATE files SET content_hash = '#{"0" * 64}' WHERE name_hint = 'large.bin'"}.each do |label, sql|
        adv_named_path("#{label}.burl") do |copy_path|
          home.publish_copy_to(copy_path)
          adv_tick
          DB.open("sqlite3://#{copy_path}") { |raw| raw.exec(sql) }
          message = begin
            home.import_from!(copy_path)
            "drained"
          rescue ex : Burl::Import::Refused
            ex.message.to_s.gsub(copy_path, "<copy>")
          end
          answers << {label, message}
        end
      end
      adv_baseline("refusals", home, "home", answers)
    end
  end

  # A desk's send by objects: home drains the attachments the desk added
  # from the objects and bytes it sent.
  it "round-trips a drain by objects" do
    adv_home do |home|
      adv_named_path("desk.burl") do |desk_path|
        home.publish_snapshot_to(desk_path)
        adv_tick
        desk = Burl::Database.open(desk_path)
        begin
          files = Burl::Attachments.new(desk.db)
          alpha = adv_note(desk, "Alpha").id
          small = "from the desk".to_slice
          large = ("desk chunk " * 30).to_slice
          files.add(alpha, "desk.txt", small)
          adv_tick
          files.add_chunked(alpha, "desk.bin", large)
          adv_tick
          desk.save
          adv_tick
          rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
          held = Burl::SyncExchange.plan_pull(desk, rows).held
          up = Burl::SyncExchange.up(desk, held, false)
          pin = Burl::SyncExchange.ingest_up!(home, up)
          begin
            # The bytes travel beside the objects, one spooled file per
            # digest, as a send uploads them.
            with_scratch_path(".spool") do |spool|
              Dir.mkdir_p(spool)
              [small, large].each { |bytes| File.write(File.join(spool, Burl::Attachments.content_digest(bytes)), bytes) }
              Burl::Import.apply_objects!(home, up, "desk", spool: spool)
            end
          ensure
            Burl::SyncExchange.release_up!(home, pin)
          end
          home.save
          adv_baseline("objects-drain", home, "home", [{"listed", adv_listed(home)}])
        ensure
          desk.close
        end
      end
    end
  end
end
