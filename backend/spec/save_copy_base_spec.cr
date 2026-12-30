require "./spec_helper"

# A copy that stays linked (`Database#save_copy_to`) with a save made after
# home records the copy's base and before the copy's image is taken: an
# edit on the copy, then the merge back. Each case has a control with the
# same save made before the copy is asked for. Helpers are prefixed `sc_`,
# since every backend spec shares one binary.

private record ScCase,
  name : String,
  # Home's save, the one made while the copy is written.
  saved : Proc(Burl::Database, Nil),
  # What is then done, on the copy or at home, before the merge.
  then_on_copy : Proc(Burl::Database, Nil)?,
  then_at_home : Proc(Burl::Database, Nil)?,
  want : Array(String)

private def sc_notes(db : Burl::Database) : Burl::Notes
  Burl::Notes.new(db.db)
end

private def sc_id(db : Burl::Database, title : String) : Int64
  sc_notes(db).all.find! { |note| note.title == title }.id
end

private def sc_set(db : Burl::Database, lines : Array(String)) : Nil
  sc_notes(db).set_body(sc_id(db, "Log"), lines.join("\n\n"))
  db.save
end

private def sc_attach(db : Burl::Database) : Burl::Attachments
  Burl::Attachments.new(db.db)
end

private def sc_add_file(db : Burl::Database) : Nil
  sc_attach(db).add(sc_id(db, "Log"), "added.txt", "added bytes".to_slice)
  db.save
end

private def sc_remove_file(db : Burl::Database) : Nil
  files = sc_attach(db)
  files.remove(files.list(sc_id(db, "Log")).find! { |a| a.filename == "added.txt" })
  db.save
end

private def sc_add_note(db : Burl::Database) : Nil
  sc_notes(db).create(nil, "New", body: "new")
  db.save
end

private def sc_delete_note(db : Burl::Database) : Nil
  notes = sc_notes(db)
  id = sc_id(db, "New")
  Burl::Deleted.trash!(notes, id)
  Burl::Deleted.purge!(notes, id)
  db.save
end

# Every note but Deleted: its lines and files; then the waiting conflicts.
private def sc_state(db : Burl::Database) : Array(String)
  files = sc_attach(db)
  state = sc_notes(db).all.reject { |n| n.title == "Deleted" }.map do |note|
    lines = note.body.split('\n').reject(&.empty?)
    "#{note.title}: lines=#{lines} files=#{files.list(note.id).map(&.filename).sort!}"
  end.sort!
  waiting = db.db.query_one("SELECT COUNT(*) FROM write_conflicts WHERE resolved_at IS NULL", as: Int64)
  state << "waiting conflicts=#{waiting}"
end

private def sc_log(lines : String, files : String = %("a.txt")) : String
  "Log: lines=[#{lines}] files=[#{files}]"
end

private START = %("one", "two", "three")

private def sc_cases : Array(ScCase)
  at_start = sc_log(START)
  none = "waiting conflicts=0"
  [
    ScCase.new("a line added, then removed on the copy",
      ->(db : Burl::Database) { sc_set(db, ["one", "two", "three", "added"]) },
      ->(db : Burl::Database) { sc_set(db, ["one", "two", "three"]) }, nil, [at_start, none]),
    ScCase.new("a line changed, then changed back on the copy",
      ->(db : Burl::Database) { sc_set(db, ["one", "TWO", "three"]) },
      ->(db : Burl::Database) { sc_set(db, ["one", "two", "three"]) }, nil, [at_start, none]),
    ScCase.new("a line changed, then changed again on the copy",
      ->(db : Burl::Database) { sc_set(db, ["one", "TWO", "three"]) },
      ->(db : Burl::Database) { sc_set(db, ["one", "two again", "three"]) }, nil,
      [sc_log(%("one", "two again", "three")), none]),
    ScCase.new("a line added, then removed at home",
      ->(db : Burl::Database) { sc_set(db, ["one", "two", "three", "added"]) },
      nil, ->(db : Burl::Database) { sc_set(db, ["one", "two", "three"]) }, [at_start, none]),
    ScCase.new("a file added, then removed on the copy",
      ->(db : Burl::Database) { sc_add_file(db) },
      ->(db : Burl::Database) { sc_remove_file(db) }, nil, [at_start, none]),
    ScCase.new("a file added, then removed at home",
      ->(db : Burl::Database) { sc_add_file(db) },
      nil, ->(db : Burl::Database) { sc_remove_file(db) }, [at_start, none]),
    ScCase.new("a note added, then deleted on the copy",
      ->(db : Burl::Database) { sc_add_note(db) },
      ->(db : Burl::Database) { sc_delete_note(db) }, nil, [at_start, none]),
    ScCase.new("a note added, then deleted at home",
      ->(db : Burl::Database) { sc_add_note(db) },
      nil, ->(db : Burl::Database) { sc_delete_note(db) }, [at_start, none]),
  ]
end

private def sc_run(one : ScCase, between : Bool) : Nil
  label = "#{one.name}, #{between ? "saved while the copy is written" : "control"}"
  with_test_db do |home|
    log = sc_notes(home).create(nil, "Log", body: "one\n\ntwo\n\nthree")
    sc_attach(home).add(log.id, "a.txt", "a bytes".to_slice)
    home.save
    with_scratch_path do |path|
      fired = false
      if between
        Burl::Database.window_hook = ->(point : String) do
          if point == "copy.before_image" && !fired
            fired = true
            one.saved.call(home)
          end
          nil
        end
      else
        one.saved.call(home)
      end
      begin
        home.save_copy_to(path)
      ensure
        Burl::Database.window_hook = nil
      end
      fired.should eq(between)
      copy = Burl::Database.open(path)
      begin
        one.then_on_copy.try &.call(copy)
        one.then_at_home.try &.call(home)
        copy.save
      ensure
        copy.close
      end
      home.import_from!(path)
      home.save
      got = sc_state(home)
      STDERR.puts "SYNCBASE #{label}: #{got == one.want ? "as expected" : "has #{got - one.want} lacks #{one.want - got}"}"
      sc_state(home).should eq(one.want)
    end
  end
end

describe "a linked copy and a save made while it is written" do
  sc_cases.each do |one|
    it "control: #{one.name}" do
      sc_run(one, false)
    end

    it "#{one.name}, the first made while the copy is written" do
      sc_run(one, true)
    end
  end
end

# Another program holding `home`'s write lock while the block runs.
private def sc_holding_lock(path : String, &)
  DB.open("sqlite3://#{path}") do |other|
    other.using_connection do |conn|
      conn.exec "BEGIN IMMEDIATE"
      begin
        yield
      ensure
        conn.exec "ROLLBACK"
      end
    end
  end
end

private def sc_home(&)
  with_test_db do |home|
    sc_notes(home).create(nil, "Log", body: "one")
    home.save
    with_scratch_path { |path| yield home, path }
  end
end

describe "a linked copy that home cannot record" do
  it "writes nothing when another program holds the write lock" do
    sc_home do |home, path|
      sc_holding_lock(home.path) do
        expect_raises(Burl::WriteRefused) do
          Burl::WriteTransaction.with_busy_timeout(0) { home.save_copy_to(path) }
        end
      end
      File.exists?(path).should be_false
    end
  end

  it "writes nothing from a notebook opened read-only" do
    sc_home do |home, path|
      reader = Burl::Database.open_reader(home.path, query_only: true, checkpoint_on_close: false, read_only: true)
      begin
        expect_raises(Exception) { reader.save_copy_to(path) }
      ensure
        reader.close
      end
      File.exists?(path).should be_false
    end
  end

  it "leaves no file when the later base cannot be recorded" do
    sc_home do |home, path|
      DB.open("sqlite3://#{home.path}") do |other|
        other.using_connection do |conn|
          held = false
          Burl::Database.window_hook = ->(point : String) do
            case point
            when "copy.before_image"
              sc_set(home, ["one", "two"])
            when "copy.after_image"
              conn.exec "BEGIN IMMEDIATE"
              held = true
            end
            nil
          end
          begin
            expect_raises(Burl::WriteRefused) do
              Burl::WriteTransaction.with_busy_timeout(0) { home.save_copy_to(path) }
            end
          ensure
            Burl::Database.window_hook = nil
            conn.exec "ROLLBACK" if held
          end
          held.should be_true
        end
      end
      File.exists?(path).should be_false
    end
  end
end

describe "a linked copy and a compaction made while it is written" do
  it "is refused when the tree it holds has gone from home" do
    sc_home do |home, path|
      Burl::Database.window_hook = ->(point : String) do
        case point
        when "copy.before_image"
          sc_set(home, ["one", "two"])
        when "copy.after_image"
          sc_set(home, ["one", "two", "three"])
          home.compact!(history_keep: 0, history_max_age_days: 0, checkpoint_dense_hours: 0,
            checkpoint_daily_keep_days: 0, checkpoint_monthly_keep_days: 0,
            checkpoint_now: "2099-01-01T00:00:00Z")
        end
        nil
      end
      begin
        expect_raises(Burl::Database::CopyBaseGone,
          "the notebook was compacted while the copy was written; save the copy again") do
          home.save_copy_to(path)
        end
      ensure
        Burl::Database.window_hook = nil
      end
      File.exists?(path).should be_false
      home.db.query_one("SELECT COUNT(*) FROM published_copies", as: Int64).should eq(0)
      home.db.query_one("SELECT COUNT(*) FROM merkle_roots WHERE name LIKE 'fork:%'", as: Int64).should eq(0)
      home.save_copy_to(path)
      File.exists?(path).should be_true
    end
  end
end

# The file a Save As leaves when the program ends at `cut`, with home's record
# as it then stands, merged back: the file is taken aside and home's lock held, so the
# later write and its undo are both refused.
private def sc_cut_off(one : ScCase, cut : String) : Nil
  with_test_db do |home|
    log = sc_notes(home).create(nil, "Log", body: "one\n\ntwo\n\nthree")
    sc_attach(home).add(log.id, "a.txt", "a bytes".to_slice)
    home.save
    with_scratch_path do |path|
      aside = "#{path}.aside"
      DB.open("sqlite3://#{home.path}") do |other|
        other.using_connection do |conn|
          held = false
          Burl::Database.window_hook = ->(point : String) do
            one.saved.call(home) if point == "copy.before_image"
            File.copy(path, aside) if point == cut
            if point == "copy.before_base"
              conn.exec "BEGIN IMMEDIATE"
              held = true
            end
            nil
          end
          begin
            expect_raises(Burl::WriteRefused) do
              Burl::WriteTransaction.with_busy_timeout(0) { home.save_copy_to(path) }
            end
          ensure
            Burl::Database.window_hook = nil
            conn.exec "ROLLBACK" if held
          end
        end
      end
      File.rename(aside, path)
      got = begin
        copy = Burl::Database.open(path)
        begin
          one.then_on_copy.try &.call(copy)
          one.then_at_home.try &.call(home)
          copy.save
        ensure
          copy.close
        end
        home.import_from!(path)
        home.save
        sc_state(home)
      rescue ex
        ["#{ex.class}: #{ex.message}"]
      end
      if cut == "copy.after_image"
        got.should eq(one.want)
      else
        got.first.should start_with("Burl::Import::NoCommonRoot: fork pins disagree")
      end
    end
  end
end

describe "the file a cut-off Save As leaves" do
  sc_cases.each do |one|
    {"copy.after_image", "copy.before_base"}.each do |cut|
      it "#{one.name}, cut at #{cut}" do
        sc_cut_off(one, cut)
      end
    end
  end
end
