require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-4 (ADR-0069, records decided R1): shortcuts, an
# attachment that is a path on one machine, are reached through
# `Attachments`, the class that owns the `shortcuts` table, never by table
# name from the code that uses them.
#
# `notes.cr` and `merkle.cr` keep their SQL, as the interface's
# implementation does. Two statements in `import_attachments.cr` read every
# attachment layout in one UNION, shortcuts among them. They move with the
# attachments kind, and the guard holds them until then.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/shortcuts_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, and the answers the readers give. Helpers are prefixed `scv_`,
# since every backend spec shares one binary.

# The files that named `shortcuts` on the base, as compiled.
SCV_SOURCES = {
  "checkout.cr"           => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "import_attachments.cr" => {{ read_file("#{__DIR__}/../src/burl/import_attachments.cr") }},
  "import_objects.cr"     => {{ read_file("#{__DIR__}/../src/burl/import_objects.cr") }},
  "strip.cr"              => {{ read_file("#{__DIR__}/../src/burl/strip.cr") }},
  "sync_tree.cr"          => {{ read_file("#{__DIR__}/../src/burl/sync_tree.cr") }},
}

SCV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?shortcuts\b|"shortcuts"\}/

# The two UNIONs over every attachment layout, for the attachments kind.
SCV_HELD = {"import_attachments.cr" => [
  "SELECT n.id, n.title, sc.filename FROM shortcuts sc JOIN notes n ON n.id = sc.note_id",
  "FROM \#{schema}.shortcuts sc JOIN \#{schema}.notes n ON n.id = sc.note_id \#{only}",
]}

private SCV_BASELINE = "#{__DIR__}/fixtures/shortcuts_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private SCV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def scv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = SCV_PINNED_DEVICE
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
# sync_by_verbs_spec's `sbv_tick` says why: a pull carries every shared row
# at or after the newest shared one's millisecond.
private def scv_tick : Nil
  sleep 2.milliseconds
end

private def scv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def scv_open(path : String, & : Burl::Database ->) : Nil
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
private def scv_named_path(name : String, &)
  with_scratch_path(".d") do |dir|
    Dir.mkdir_p(dir)
    yield File.join(dir, name)
  end
end

private def scv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["SCV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(SCV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def scv_answers(db : Burl::Database) : Array({String, String})
  [{"count", Burl::Strip.shortcut_count(db.db).to_s},
   {"listed", Burl::Notes.new(db.db).all.sort_by(&.title).map { |n|
     Burl::Attachments.new(db.db).list(n.id).select(&.kind.shortcut?).map { |a| {n.title, a.filename, a.external_path} }
   }.flatten.inspect}]
end

# Home's notes, two of them carrying a shortcut.
private def scv_home(&)
  scv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one")
      scv_tick
      beta = notes.create(nil, "Beta", body: "two")
      scv_tick
      files = Burl::Attachments.new(home.db)
      files.add_shortcut(alpha.id, "/Users/paul/huge.mov")
      scv_tick
      files.add_shortcut(beta.id, "/Users/paul/notes.pdf")
      scv_tick
      home.save
      yield home
    end
  end
end

describe "shortcuts reached through Attachments (plan 2184, RECORDS-4)" do
  it "names shortcuts outside Attachments only in the UNIONs held for the attachments kind" do
    touches = {} of String => Array(String)
    SCV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ SCV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq(SCV_HELD)
  end

  # A copy adds a shortcut and deletes one of home's; the drain brings the
  # new one with the copy's name as its origin, and takes the other away.
  it "round-trips a drain that adds a shortcut and removes one" do
    scv_home do |home|
      scv_named_path("laptop.burl") do |copy_path|
        home.publish_copy_to(copy_path)
        scv_open(copy_path) do |copy|
          files = Burl::Attachments.new(copy.db)
          files.add_shortcut(scv_note(copy, "Beta").id, "/Users/paul/clip.wav")
          files.remove(files.list(scv_note(copy, "Alpha").id).find!(&.kind.shortcut?))
        end
        home.import_from!(copy_path)
        scv_baseline("drain", home, "home", scv_answers(home))
      end
    end
  end

  # A revert to a tree from before a shortcut was added and another
  # deleted: the added one goes, and the deleted one comes back with the
  # path and origin another row of that name still holds.
  it "round-trips a revert's shortcuts" do
    scv_home do |home|
      gone = Burl::Notes.new(home.db).create(nil, "Gone", body: "x")
      scv_tick
      files = Burl::Attachments.new(home.db)
      files.add_shortcut(gone.id, "/Users/paul/huge.mov")
      scv_tick
      home.save
      Burl::Notes.new(home.db).delete(gone.id)
      scv_tick
      retained = home.merkle.roots("history").find! { |r| r.reason == "delete #{gone.stable_id}" }
      files.add_shortcut(scv_note(home, "Alpha").id, "/Users/paul/notes.pdf")
      scv_tick
      files.remove(files.list(scv_note(home, "Beta").id).find!(&.kind.shortcut?))
      scv_tick
      home.save
      home.revert_to!(retained.name)
      scv_baseline("revert", home, "home", scv_answers(home))
    end
  end

  # A desk's pull by diff: the rebuilt file holds home's shortcuts on its
  # notes, and none of its own.
  it "round-trips a desk's pull" do
    scv_home do |home|
      scv_named_path("desk.burl") do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          Burl::Attachments.new(desk.db).add_shortcut(scv_note(desk, "Alpha").id, "/home/paul/desk-only.txt")
          scv_tick
          desk.save
          Burl::Attachments.new(home.db).add_shortcut(scv_note(home, "Beta").id, "/Users/paul/home-new.txt")
          scv_tick
          home.save
          scv_named_path("rebuilt.burl") do |dest|
            rows = home.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
            plan = Burl::SyncExchange.plan_pull(desk, rows)
            tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
            Burl::SyncExchange.rebuild!(desk, tree, plan, dest) { |hash| raise "fetched #{hash}" }
            rebuilt = Burl::Database.open(dest)
            begin
              scv_baseline("desk-pull", rebuilt, "rebuilt", scv_answers(rebuilt))
            ensure
              rebuilt.close
            end
          end
        ensure
          desk.close
        end
      end
    end
  end
end
