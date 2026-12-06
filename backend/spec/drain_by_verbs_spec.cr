require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 STORE-1: the file drain reads a copy through the store's own
# verbs (`Import.prepare_file`), not by attaching it to home. Every
# example drains one copy twice, into two snapshots of one home: once by
# the drain that attaches the copy (`Import::Attached.apply!`, kept
# until STORE-1b with no production caller) and once by `Import.apply!`.
# The two must agree on the outcome, the live tree and every row of every
# table, but for the columns a drain stamps with a clock or a fresh id.
# Helpers are prefixed `dbv_`, since every backend spec shares one binary.

private DBV_DEVICE = "drain-by-verbs-device"

# A column a drain fills from a clock or a random id, so two drains of
# the same inputs never agree on it.
private DBV_VOLATILE = /(^|_)at$|^import_id$|^mtime$/

# An import id inside a root's name or reason: `history:<id>` and
# `import:<id>:consumed` name the drain's history snapshot and its
# consumed record, and `import <id>` is the snapshot's reason.
private DBV_IMPORT_ID = /(history:|import:|import )[0-9a-f]{32}/

# SQLite's SQLITE_LIMIT_ATTACHED, which the red example sets to 0.
lib LibSQLite3
  fun limit = sqlite3_limit(db : SQLite3, id : Int32, value : Int32) : Int32
end

private DBV_LIMIT_ATTACHED = 7

# Every table's rows as text, sorted, without the volatile columns.
private def dbv_tables(db : Burl::Database) : Hash(String, Array(String))
  out = {} of String => Array(String)
  db.db.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
    as: String).each do |table|
    columns = db.db.query_all("SELECT name FROM pragma_table_info(?) ORDER BY cid", table, as: String)
      .reject(&.matches?(DBV_VOLATILE))
    next if columns.empty?
    rows = [] of String
    db.db.query("SELECT #{columns.map { |c| %("#{c}") }.join(", ")} FROM \"#{table}\"") do |rs|
      rs.each do
        row = columns.map { (v = rs.read).is_a?(Bytes) ? v.hexstring : v.to_s }.join("|")
        # A root a drain names after its import id, and the reason that
        # cites it.
        rows << row.gsub(DBV_IMPORT_ID, "\\1<import>")
      end
    end
    out[table] = rows.sort!
  end
  out
end

# A drain's outcome as text: its result but for the import id, or what
# it raised.
private def dbv_outcome(& : -> Burl::Import::Result) : String
  r = yield
  "#{r.merged_root} conflicts=#{r.conflict_count} nothing=#{r.nothing_to_do} detail=#{r.detail.inspect} " \
  "declined=#{r.reorders_declined} settings=#{r.settings_carried} notes=#{r.note_count} blocks=#{r.block_count} " \
  "att=#{r.attachment_count}/#{r.attachment_bytes} runs=#{r.runs_carried} stamped=#{r.answers_stamped} " \
  "answer_conflicts=#{r.answers_conflicted} decor=#{r.decoration_changed}"
rescue ex
  "raised #{ex.class}: #{ex.message}"
end

# Drains `copy_path` into two snapshots of `home`, once each way, and
# requires the same outcome, tree and rows; yields the drain by verbs
# and its outcome for the example's own checks. Each way drains a copy of
# its own, since a drain stamps the copy it read (`record_consumption_on_copy`).
# `times` drains it that many times each way, as a second drain of a
# consumed copy must agree too.
private def dbv_both_ways(key : String, home : Burl::Database, copy_path : String, times : Int32 = 1,
                          & : Burl::Database, String ->) : Nil
  with_scratch_path do |attached_path|
    with_scratch_path do |verbs_path|
      with_scratch_path do |attached_copy|
        with_scratch_path do |verbs_copy|
          File.copy(copy_path, attached_copy)
          File.copy(copy_path, verbs_copy)
          home.save
          home.publish_snapshot_to(attached_path)
          home.publish_snapshot_to(verbs_path)
          attached = Burl::Database.open(attached_path)
          verbs = Burl::Database.open(verbs_path)
          begin
            dbv_compare(key, attached, verbs, attached_copy, verbs_copy, times) { |db, outcome| yield db, outcome }
          ensure
            attached.close
            verbs.close
          end
        end
      end
    end
  end
end

private def dbv_compare(key : String, attached : Burl::Database, verbs : Burl::Database, attached_copy : String,
                        verbs_copy : String, times : Int32, & : Burl::Database, String ->) : Nil
  old_outcome = ""
  new_outcome = ""
  outcomes = [] of String
  times.times do
    old_outcome = dbv_outcome { Burl::Import::Attached.apply!(attached, attached_copy, device: DBV_DEVICE, origin: "copy") }
    new_outcome = dbv_outcome { Burl::Import.apply!(verbs, verbs_copy, device: DBV_DEVICE, origin: "copy") }
    new_outcome.should eq(old_outcome)
    outcomes << new_outcome
  end
  dbv_baseline(key, verbs, verbs_copy, outcomes)
  attached.save
  verbs.save
  verbs.merkle.root_hash.should eq(attached.merkle.root_hash)
  theirs = dbv_tables(attached)
  mine = dbv_tables(verbs)
  mine.keys.should eq(theirs.keys)
  theirs.each { |table, rows| {table, mine[table]}.should eq({table, rows}) }
  # The copies each drain stamped, too.
  dbv_tables_of(verbs_copy).should eq(dbv_tables_of(attached_copy))
  yield verbs, new_outcome
end

# The recorded baseline (STORE-1b): what the drain by verbs left in home
# and in the copy it stamped, and its outcomes, as `DrainCanon` digests,
# against `fixtures/drain_by_verbs_baseline.txt`. With `DBV_RECORD` set
# to a path, the digests are appended there instead.
private DBV_BASELINE = "#{__DIR__}/fixtures/drain_by_verbs_baseline.txt"

private def dbv_baseline(key : String, home : Burl::Database, copy_path : String?,
                         extra : Array(String)) : Nil
  rows = DrainCanon.rows(home, "home.")
  if copy_path
    copy = Burl::Database.open(copy_path)
    begin
      rows.concat(DrainCanon.rows(copy, "copy."))
    ensure
      copy.close
    end
  end
  extra.each_with_index { |text, i| rows << DrainCanon.row("outcome.#{i}", text) }
  got = DrainCanon.digest(rows)
  if path = ENV["DBV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(DBV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def dbv_tables_of(path : String) : Hash(String, Array(String))
  db = Burl::Database.open(path)
  begin
    dbv_tables(db)
  ensure
    db.close
  end
end

# A home with a few notes, a guidance set and a remark, published as a
# fork copy.
#
# Under a pinned device id, so the line ordinals `SortKey` writes, which
# carry a suffix from the device, are the same on every machine: the
# baseline recorded on the laptop failed every example on the desk on
# its blocks rows alone.
private DBV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def dbv_fork(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = DBV_PINNED_DEVICE
  begin
    dbv_fork_unpinned { |home, copy_path, copy_id| yield home, copy_path, copy_id }
  ensure
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

private def dbv_fork_unpinned(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      alpha = notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      notes.create(nil, "Beta", body: "(A) task\n(B) other")
      parent = notes.create(nil, "Parent")
      notes.create(parent.id, "Child", body: "leaf")
      Burl::Guidance.new(home.db).set(alpha.id, ["rule one", "rule two"])
      home.save
      copy_id = home.publish_copy_to(copy_path)
      yield home, copy_path, copy_id
    end
  end
end

# Opens the copy, changes it through the yielded handle, and leaves it at
# rest, as a second device hands it back.
private def dbv_change(copy_path : String, & : Burl::Database ->) : Nil
  copy = Burl::Database.open(copy_path)
  begin
    yield copy
  ensure
    copy.save
    copy.close
  end
end

private def dbv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

describe "the file drain read through the store's verbs" do
  # The red example: SQLite refuses every ATTACH on home's connection, so
  # a drain that attaches the copy fails, and one that reads it through
  # its own connection drains.
  it "drains a copy without attaching it to home" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) { |copy| Burl::Notes.new(copy.db).append_body(dbv_note(copy, "Alpha").id, "four") }
      home.db.using_connection do |conn|
        LibSQLite3.limit(conn.as(SQLite3::Connection).to_unsafe, DBV_LIMIT_ATTACHED, 0)
      end
      begin
        expect_raises(Exception, /too many attached databases/) { Burl::Import::Attached.apply!(home, copy_path, device: DBV_DEVICE) }
        outcome = dbv_outcome { home.import_from!(copy_path) }
        outcome.should contain("nothing=false")
        dbv_note(home, "Alpha").body.should contain("four")
        home.save
        dbv_baseline("no-attach", home, copy_path, [outcome])
      ensure
        home.db.using_connection do |conn|
          LibSQLite3.limit(conn.as(SQLite3::Connection).to_unsafe, DBV_LIMIT_ATTACHED, 10)
        end
      end
    end
  end

  it "agrees on a fork's edits, inserts, deletes and moves" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) do |copy|
        notes = Burl::Notes.new(copy.db)
        notes.append_body(dbv_note(copy, "Alpha").id, "four")
        notes.create(nil, "Gamma", body: "new on the copy")
        notes.delete(dbv_note(copy, "Beta").id)
        notes.move(dbv_note(copy, "Child").id, nil, Burl::SortKey.key_between(nil, nil, DBV_DEVICE))
      end
      Burl::Notes.new(home.db).append_body(dbv_note(home, "Alpha").id, "home's line")
      dbv_both_ways("fork-edits", home, copy_path, times: 2) do |verbs, outcome|
        outcome.should_not start_with("raised")
        dbv_note(verbs, "Gamma").body.should eq("new on the copy")
      end
    end
  end

  it "agrees on a conflict both sides wrote" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) do |copy|
        block = Burl::Blocks.new(copy.db).of(dbv_note(copy, "Alpha").id)[1]
        Burl::Blocks.new(copy.db).set_text(block.stable_id, "two, said the copy")
      end
      block = Burl::Blocks.new(home.db).of(dbv_note(home, "Alpha").id)[1]
      Burl::Blocks.new(home.db).set_text(block.stable_id, "two, said home")
      dbv_both_ways("conflict", home, copy_path) do |_, outcome|
        outcome.should contain("conflicts=1")
      end
    end
  end

  it "agrees on guidance, remarks, settings and decoration" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) do |copy|
        alpha = dbv_note(copy, "Alpha")
        Burl::Guidance.new(copy.db).set(alpha.id, ["rule one", "rule two, said the copy", "rule three"])
        line = Burl::Blocks.new(copy.db).of(alpha.id).first
        Burl::Annotations.new(copy.db).annotate(alpha.id, line.stable_id, "a remark from the copy")
        Burl::FileSettings.new(copy.db, copy.merkle).set!(Burl::FileSettings.reach_key("divider"), "32")
        Burl::Shaders.new(copy.db).create("drift", "void main() {}")
        Burl::Bindings.new(copy.db).set("context.rule", "drift")
      end
      dbv_both_ways("guidance-remarks-settings-decoration", home, copy_path) { |_, outcome| outcome.should_not start_with("raised") }
    end
  end

  it "agrees on every kind of attachment" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) do |copy|
        alpha = dbv_note(copy, "Alpha")
        attachments = Burl::Attachments.new(copy.db)
        attachments.add_sqlar(alpha.id, "shot.png", "png bytes".to_slice)
        attachments.add_chunked(alpha.id, "big.bin", ("chunked bytes " * 4096).to_slice)
        attachments.add_shortcut(alpha.id, "/Users/paul/huge.mov")
      end
      dbv_both_ways("attachments", home, copy_path) do |verbs, outcome|
        outcome.should_not start_with("raised")
        Burl::Attachments.new(verbs.db).list(dbv_note(verbs, "Alpha").id).size.should eq(3)
      end
    end
  end

  it "agrees on a sibling copied with cp, which has no stamp" do
    dbv_fork do |home, _, _|
      with_scratch_path do |sibling|
        home.save
        home.publish_snapshot_to(sibling)
        dbv_change(sibling) { |copy| Burl::Notes.new(copy.db).create(nil, "Delta", body: "from a sibling") }
        Burl::Notes.new(home.db).create(nil, "Epsilon", body: "home's own")
        dbv_both_ways("cp-sibling", home, sibling, times: 2) { |_, outcome| outcome.should_not start_with("raised") }
      end
    end
  end

  it "agrees on a copy already drained, and one with nothing new" do
    dbv_fork do |home, copy_path, _|
      dbv_both_ways("nothing-new", home, copy_path) { |_, outcome| outcome.should contain("nothing=true") }
    end
  end

  it "agrees on a stranger's notebook, which has no common root" do
    dbv_fork do |home, _, _|
      with_test_db do |stranger|
        Burl::Notes.new(stranger.db).create(nil, "Not yours", body: "x")
        stranger.save
        with_scratch_path do |path|
          stranger.publish_snapshot_to(path)
          dbv_both_ways("stranger", home, path) { |_, outcome| outcome.should start_with("raised Burl::Import::NoCommonRoot") }
        end
      end
    end
  end

  it "agrees on a copy whose ordinal SortKey never writes" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) do |copy|
        copy.db.exec("UPDATE blocks SET ordinal = 'a0' WHERE id = (SELECT MIN(id) FROM blocks)")
      end
      dbv_both_ways("bad-ordinal", home, copy_path) { |_, outcome| outcome.should start_with("raised Burl::Import::Refused") }
    end
  end

  # #218, #224: a copy of the copy inherits its parent's claim, and is
  # provably a descendant of it, so it drains by discovery.
  it "agrees on a copy of the copy" do
    dbv_fork do |home, copy_path, _|
      with_scratch_path do |grandchild|
        copy = Burl::Database.open(copy_path)
        begin
          copy.publish_copy_to(grandchild)
        ensure
          copy.close
        end
        dbv_change(grandchild) { |g| Burl::Notes.new(g.db).create(nil, "Zeta", body: "two hops out") }
        dbv_both_ways("copy-of-copy", home, grandchild) { |_, outcome| outcome.should_not start_with("raised") }
      end
    end
  end

  # #224 gate two: a cp of the stamped copy, drained after the copy, no
  # longer names the base home recorded for the lineage.
  it "agrees on a cp of the stamped copy, drained after it" do
    dbv_fork do |home, copy_path, _|
      with_scratch_path do |sibling|
        File.copy(copy_path, sibling)
        dbv_change(copy_path) { |copy| Burl::Notes.new(copy.db).create(nil, "First", body: "drained first") }
        dbv_change(sibling) { |copy| Burl::Notes.new(copy.db).create(nil, "Second", body: "drained after") }
        home.import_from!(copy_path)
        dbv_both_ways("cp-of-stamped-copy", home, sibling) { |_, outcome| outcome.should_not start_with("raised") }
      end
    end
  end

  it "agrees on a copy whose object store is damaged" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) { |copy| Burl::Notes.new(copy.db).append_body(dbv_note(copy, "Alpha").id, "four") }
      raw = DB.open("sqlite3://#{copy_path}")
      begin
        raw.exec("UPDATE objects SET size = size + 1 WHERE hash = (SELECT hash FROM merkle_roots WHERE name = 'live')")
      ensure
        raw.close
      end
      dbv_both_ways("damaged-store", home, copy_path) { |_, outcome| outcome.should contain("object store is damaged") }
    end
  end

  # The dry run reads the copy the way the drain does.
  it "agrees on what a drain would do" do
    dbv_fork do |home, copy_path, _|
      dbv_change(copy_path) do |copy|
        notes = Burl::Notes.new(copy.db)
        notes.append_body(dbv_note(copy, "Alpha").id, "four")
        notes.create(nil, "Gamma", body: "new on the copy")
        Burl::Attachments.new(copy.db).add_chunked(dbv_note(copy, "Alpha").id, "big.bin", "chunked".to_slice)
      end
      report = Burl::Import.report(home, copy_path).inspect
      report.should eq(Burl::Import::Attached.report(home, copy_path).inspect)
      dbv_baseline("dry-run", home, nil, [report])
    end
  end
end
