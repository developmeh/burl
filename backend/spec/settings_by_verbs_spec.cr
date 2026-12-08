require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-1 (ADR-0069, records decided R1): the file's settings
# are reached through `FileSettings`'s methods and the note log through
# `NoteLog`'s, never by table name from the code that uses them.
#
# The modules that own each table, and the interface's implementation the
# ADR names (`merkle.cr`, `migrate.cr`, `seen.cr`), keep their SQL. Every
# other file that named `file_settings` or `note_log` on the base is read
# here and must name neither.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/settings_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, which label ids by the rows they sit in and blank clock times.
# Helpers are prefixed `rsv_`, since every backend spec shares one binary.

# The files that named either table on the base, as compiled.
RSV_SOURCES = {
  "checkout.cr"     => {{ read_file("#{__DIR__}/../src/burl/checkout.cr") }},
  "fork.cr"         => {{ read_file("#{__DIR__}/../src/burl/fork.cr") }},
  "fork_fresh.cr"   => {{ read_file("#{__DIR__}/../src/burl/fork_fresh.cr") }},
  "guidance.cr"     => {{ read_file("#{__DIR__}/../src/burl/guidance.cr") }},
  "import.cr"       => {{ read_file("#{__DIR__}/../src/burl/import.cr") }},
  "notes.cr"        => {{ read_file("#{__DIR__}/../src/burl/notes.cr") }},
  "phone_engine.cr" => {{ read_file("#{__DIR__}/../src/burl/phone_engine.cr") }},
  "read_only.cr"    => {{ read_file("#{__DIR__}/../src/burl/read_only.cr") }},
}

RSV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(file_settings|note_log)\b/

private RSV_BASELINE = "#{__DIR__}/fixtures/settings_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private RSV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private RSV_SHADER = "#version 330\nout vec4 finalColor;\nvoid main() { finalColor = vec4(1.0); }\n"

private def rsv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = RSV_PINNED_DEVICE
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

private def rsv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def rsv_settings(db : Burl::Database) : Burl::FileSettings
  Burl::FileSettings.new(db.db, db.merkle)
end

# `rows`, and any answers given as `{name, text}`, as digests held to the
# record under `key`, or appended to the path in `RSV_RECORD`.
private def rsv_baseline(key : String, rows : Array(DrainCanon::Row),
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = rows + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["RSV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(RSV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def rsv_open(path : String, & : Burl::Database ->) : Nil
  db = Burl::Database.open(path)
  begin
    yield db
  ensure
    db.save
    db.close
  end
end

# MINT-TIE (plan 2184): notes made back to back are minted a millisecond
# apart, so their UUID v7 stable ids sort in the order they were made.
# Two minted in one millisecond sort by their random tail, and a drain
# writes its notes' lines in stable-id order, so `blocks.id` -- which
# DrainCanon reads as text -- would follow a coin flip
# (`drains_by_verbs`' `drv_tick`, MR-HOLD).
private def rsv_tick : Nil
  sleep 2.milliseconds
end

describe "the file's settings and the note log reached through their modules (plan 2184, RECORDS-1)" do
  it "names neither file_settings nor note_log outside the modules that own them" do
    touches = {} of String => Array(String)
    RSV_SOURCES.each do |file, source|
      touches[file] = source.lines.select { |line| line =~ RSV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
    end
    touches.should eq(RSV_SOURCES.keys.to_h { |file| {file, [] of String} })
  end

  # A revert puts back the target root's pins, stamped by this device
  # (`Checkout.restore_settings`): a pin added since goes, a pin changed
  # since takes its old value.
  it "round-trips a revert's settings" do
    rsv_pinned do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        notes.create(nil, "Kept", body: "one")
        rsv_tick
        gone = notes.create(nil, "Gone", body: "two")
        rsv_settings(home).set!("font_size", "14")
        rsv_settings(home).set!("theme", "burl")
        notes.delete(gone.id)
        retained = home.merkle.roots("history").find! { |r| r.reason == "delete #{gone.stable_id}" }
        rsv_settings(home).set!("font_size", "16")
        rsv_settings(home).set!("wrap_at", "80")
        home.revert_to!(retained.name)
        rsv_settings(home).all.map { |pin| {pin.key, pin.value} }.should eq([{"font_size", "14"}, {"theme", "burl"}])
        rsv_baseline("revert", DrainCanon.rows(home, "home."))
      end
    end
  end

  # A fork is written with an empty note log and its own pins; read
  # back, it answers which note it forks, whether its guidance is home's,
  # and its digest. Drained home after a shader edit, home records the
  # fork's decoration as consumed (`decor_base.<copy_id>`), and a second
  # drain of the same fork brings nothing. The fork also edits a note, so
  # the drain takes the full path, recording the drain and stamping the
  # copy consumed. A decoration-only drain takes the tree-unchanged path,
  # which writes neither (CANON-NULLS, plan 2184).
  it "round-trips a fork's pins and log, and its decoration drained home" do
    rsv_pinned do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        top = notes.create(nil, "Forked", body: "a line")
        rsv_tick
        notes.create(top.id, "Under", body: "b line")
        guidance = Burl::Guidance.new(home.db)
        guidance.set(top.id, ["a rule from home"])
        guidance.accept!(top.id)
        Burl::Shaders.new(home.db).create("drift", RSV_SHADER)
        Burl::Bindings.new(home.db).set("divider", "drift")
        rsv_settings(home).set!("decor.reach.divider", "32")
        home.save
        with_scratch_path do |fork_path|
          Burl::Fork.write!(home, top.id, fork_path)
          answers = [] of {String, String}
          fork = Burl::Database.open(fork_path)
          begin
            fork.db.scalar("SELECT count(*) FROM note_log").should eq(0)
            answers << {"matches-home", (Burl::Fork::Fresh.of_copy(fork) == Burl::Fork::Fresh.of_home(home, top.id)).to_s}
            answers << {"from_home", Burl::ReadOnly.from_home?(fork.db, rsv_note(fork, "Forked").id).to_s}
            answers << {"under_from_home", Burl::ReadOnly.from_home?(fork.db, rsv_note(fork, "Under").id).to_s}
            answers << {"guidance_enabled", Burl::Guidance.new(fork.db).guidance_enabled?.to_s}
            rsv_baseline("fork", DrainCanon.rows(fork, "fork."), answers)
          ensure
            fork.close
          end
          rsv_open(fork_path) do |fork|
            Burl::Shaders.new(fork.db).set_source("drift", RSV_SHADER.sub("1.0", "0.25"))
            Burl::Bindings.new(fork.db).set("context.rule", "drift")
            Burl::Notes.new(fork.db).set_body(rsv_note(fork, "Under").id, "b line, edited in the fork")
          end
          result = Burl::Import.apply!(home, fork_path, RSV_PINNED_DEVICE)
          result.decoration_changed.should eq(2)
          Burl::Import.report(home, fork_path, RSV_PINNED_DEVICE).decoration.should be_empty
          rsv_baseline("fork-drain", DrainCanon.rows(home, "home."))
        end
      end
    end
  end

  # A pin turning guidance off for the file is what `guidance_enabled?`
  # reads; a note's roll back turns its `save` row into a `rollback` row
  # naming the entry it went back to.
  it "round-trips the guidance switch and a roll back" do
    rsv_pinned do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        note = notes.create(nil, "Rolled", body: "first")
        notes.set_body(note.id, "second")
        notes.set_body(note.id, "third")
        target = Burl::NoteLog.entries(home.db, note.stable_id).find! { |e| e.kind == "save" }.seq
        notes.roll_back!(note.id, target).should be_true
        notes.roll_back!(note.id, target).should be_false
        rsv_settings(home).set!("guidance_enable", "false")
        answers = [{"guidance_enabled", Burl::Guidance.new(home.db).guidance_enabled?.to_s},
                   {"body", notes.find(note.id).not_nil!.body}]
        rsv_baseline("rollback", DrainCanon.rows(home, "home."), answers)
      end
    end
  end
end
