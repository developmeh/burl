require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-8b (ADR-0069, records decided R1): an attachment
# conflict's answer, a checkout and a strip reach attachments through
# `Attachments`, never by table name. RECORDS-8a moved the drains.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/attachments_resolve_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. Helpers are
# prefixed `arv_`, since every backend spec shares one binary.

# The files this part moves, as compiled.
ARV_SOURCES = {
  "checkout.cr"  => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "conflicts.cr" => {{ read_file("#{__DIR__}/../src/burl/conflicts.cr") }},
  "strip.cr"     => {{ read_file("#{__DIR__}/../src/burl/strip.cr") }},
}

ARV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:sqlar|note_files|files|file_chunks|shortcuts)\b/

private ARV_BASELINE = "#{__DIR__}/fixtures/attachments_resolve_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private ARV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def arv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = ARV_PINNED_DEVICE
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
private def arv_tick : Nil
  sleep 2.milliseconds
end

private def arv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def arv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

private def arv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["ARV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(ARV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def arv_pending(home : Burl::Database) : String
  Burl::Conflicts.pending(home).map { |p| {p.attachment, p.attachment_mine.try(&.filename), p.attachment_theirs.try { |t| {t.filename, t.size, t.present} }} }.inspect
end

private def arv_listed(db : Burl::Database) : String
  files = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.sort_by(&.title).flat_map do |n|
    files.list(n.id).map { |a| "#{n.title}/#{a.filename}/#{a.kind}" }
  end.sort.inspect
end

private def arv_home(&)
  arv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one")
      arv_tick
      files = Burl::Attachments.new(home.db)
      files.add(alpha.id, "x.txt", "base x".to_slice)
      arv_tick
      files.add(alpha.id, "y.txt", "base y".to_slice)
      arv_tick
      home.save
      arv_tick
      yield home
    end
  end
end

describe "attachment answers, checkouts and strips through Attachments (plan 2184, RECORDS-8b)" do
  it "names no attachment table in the conflict, checkout and strip files" do
    touches = {} of String => Array(String)
    ARV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ ARV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # Both sides replace x.txt and y.txt; the drain parks theirs' bytes and
  # queues two rows. x.txt is answered theirs, which writes theirs' bytes
  # and drops what was parked; y.txt is answered mine.
  it "round-trips two attachment conflicts, one answered each way" do
    arv_home do |home|
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        arv_tick
        arv_open(copy_path) do |copy|
          files = Burl::Attachments.new(copy.db)
          alpha = arv_note(copy, "Alpha").id
          files.replace(files.list(alpha).find! { |a| a.filename == "x.txt" }, "copy x".to_slice)
          files.replace(files.list(alpha).find! { |a| a.filename == "y.txt" }, "copy y".to_slice)
        end
        arv_tick
        files = Burl::Attachments.new(home.db)
        alpha = arv_note(home, "Alpha").id
        files.replace(files.list(alpha).find! { |a| a.filename == "x.txt" }, "home x".to_slice)
        files.replace(files.list(alpha).find! { |a| a.filename == "y.txt" }, "home y".to_slice)
        arv_tick
        home.save
        arv_tick
        home.import_from!(copy_path)
        arv_tick
        queued = arv_pending(home)
        Burl::Conflicts.pending(home).each do |p|
          answer = p.attachment == "x.txt" ? Burl::Conflicts::Resolution::Theirs : Burl::Conflicts::Resolution::Mine
          Burl::Conflicts.resolve!(home, p.id, answer)
          arv_tick
        end
        arv_baseline("answered", home, "home", [{"queued", queued}, {"listed", arv_listed(home)}])
      end
    end
  end

  # A revert to a tree from before two attachments were added takes them
  # out again.
  it "round-trips a revert that drops attachments" do
    arv_home do |home|
      notes = Burl::Notes.new(home.db)
      gone = notes.create(nil, "Gone", body: "x")
      arv_tick
      home.save
      arv_tick
      notes.delete(gone.id)
      arv_tick
      retained = home.merkle.roots("history").find! { |r| r.reason == "delete #{gone.stable_id}" }
      files = Burl::Attachments.new(home.db)
      alpha = arv_note(home, "Alpha").id
      files.add(alpha, "later.txt", "added later".to_slice)
      arv_tick
      files.add_chunked(alpha, "later.bin", ("later chunk " * 20).to_slice)
      arv_tick
      home.save
      arv_tick
      home.revert_to!(retained.name)
      arv_baseline("revert", home, "home", [{"listed", arv_listed(home)}])
    end
  end

  # A strip turns a copy's embedded files into handles and drops every
  # chunk, and reports what it did.
  it "round-trips a strip" do
    arv_home do |home|
      files = Burl::Attachments.new(home.db)
      alpha = arv_note(home, "Alpha").id
      files.add_chunked(alpha, "big.bin", ("big chunk " * 40).to_slice)
      arv_tick
      files.add_shortcut(alpha, "/Users/paul/huge.mov")
      arv_tick
      home.save
      arv_tick
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        arv_tick
        report = Burl::Strip.apply!(copy_path)
        copy = Burl::Database.open(copy_path)
        begin
          arv_baseline("strip", copy, "copy", [{"report", report.inspect}, {"listed", arv_listed(copy)}])
        ensure
          copy.close
        end
      end
    end
  end
end
