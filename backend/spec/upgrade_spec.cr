require "./spec_helper"

# Plan 1723 UPGRADE (Paul, 2026-12-08; AC approved by burl-coordinator the
# same day): bringing a notebook older than this build up to its format,
# on purpose. Helpers are prefixed `upg_`, since every backend spec shares
# one binary.

# A notebook at this build's format, then stamped one format older. Every
# migration step probes the schema before it changes anything, so opening
# it again runs the migration and moves only the stamp.
private def upg_older(path : String) : Nil
  db = Burl::Database.create(path)
  begin
    Burl::Notes.new(db.db).create(nil, "Kept", body: "a line")
    db.save
  ensure
    db.close
  end
  upg_stamp(path, Burl::Migrate::CURRENT_VERSION - 1)
end

private def upg_stamp(path : String, version : Int32) : Nil
  DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |raw|
    raw.exec "PRAGMA user_version = #{version}"
  end
end

private def upg_version(path : String) : Int32?
  Burl::Migrate.stamped_version(path)
end

private UPG_OLD = Burl::Migrate::CURRENT_VERSION - 1
private UPG_NOW = Burl::Migrate::CURRENT_VERSION

describe "Burl::Upgrade (plan 1723 UPGRADE)" do
  it "upgrades an older notebook and keeps the file as it was beside it" do
    with_scratch_path do |path|
      upg_older(path)
      outcome = Burl::Upgrade.run(path)
      outcome.verdict.upgraded?.should be_true
      upg_version(path).should eq(UPG_NOW)
      backup = "#{path}.v#{UPG_OLD}-backup"
      outcome.backup.should eq(backup)
      upg_version(backup).should eq(UPG_OLD)
      outcome.sentence("notes").should eq("notes: upgraded v#{UPG_OLD} -> v#{UPG_NOW}; the file as it was is at " \
                                          "#{backup} (to go back, rename it to #{path})")
      db = Burl::Database.open(path)
      begin
        Burl::Notes.new(db.db).all.map(&.title).should contain("Kept")
      ensure
        db.close
      end
      File.delete?(backup)
    end
  end

  it "keeps no backup when asked not to" do
    with_scratch_path do |path|
      upg_older(path)
      outcome = Burl::Upgrade.run(path, backup: false)
      outcome.verdict.upgraded?.should be_true
      outcome.backup.should be_nil
      File.exists?("#{path}.v#{UPG_OLD}-backup").should be_false
    end
  end

  it "never touches a newer notebook, and says to update burl" do
    with_scratch_path do |path|
      upg_older(path)
      upg_stamp(path, UPG_NOW + 1)
      before = File.read(path)
      outcome = Burl::Upgrade.run(path)
      outcome.verdict.newer?.should be_true
      outcome.refused?.should be_true
      File.read(path).should eq(before)
      File.exists?("#{path}.v#{UPG_NOW + 1}-backup").should be_false
      outcome.sentence("notes").should eq("notes: format v#{UPG_NOW + 1} is newer than this burl (v#{UPG_NOW}); update burl to use it")
    end
  end

  it "leaves a notebook at this build's format alone" do
    with_scratch_path do |path|
      upg_older(path)
      upg_stamp(path, UPG_NOW)
      before = File.read(path)
      outcome = Burl::Upgrade.run(path)
      outcome.verdict.current?.should be_true
      outcome.refused?.should be_false
      File.read(path).should eq(before)
    end
  end

  # Measured first (plan 1723, 2026-12-08): a connection that is open and
  # idle in WAL mode is enough to refuse an exclusive lock taken without
  # waiting.
  it "skips a notebook another program holds open, idle, and names it" do
    with_scratch_path do |path|
      upg_older(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |other|
        other.scalar("SELECT count(*) FROM notes")
        outcome = Burl::Upgrade.run(path)
        outcome.verdict.held_open?.should be_true
        outcome.refused?.should be_true
        outcome.sentence("notes").should eq("notes: skipped, #{path} is open in another program; " \
                                            "close it and run the upgrade again")
      end
      upg_version(path).should eq(UPG_OLD)
      File.exists?("#{path}.v#{UPG_OLD}-backup").should be_false
      Burl::Upgrade.run(path).verdict.upgraded?.should be_true
      File.delete?("#{path}.v#{UPG_OLD}-backup")
    end
  end

  it "refuses to write over an earlier backup" do
    with_scratch_path do |path|
      upg_older(path)
      backup = "#{path}.v#{UPG_OLD}-backup"
      File.write(backup, "an earlier backup")
      outcome = Burl::Upgrade.run(path)
      outcome.verdict.backup_exists?.should be_true
      File.read(backup).should eq("an earlier backup")
      upg_version(path).should eq(UPG_OLD)
      File.delete?(backup)
    end
  end

  it "names a missing file and a file that is not a notebook" do
    with_scratch_path do |path|
      Burl::Upgrade.run(path).verdict.missing?.should be_true
      File.write(path, "not a notebook")
      Burl::Upgrade.run(path).verdict.unreadable?.should be_true
    end
  end

  it "names the backup so nothing takes it for a notebook" do
    Burl::Upgrade.backup_path("/home/p/notes.burl", 38).should eq("/home/p/notes.burl.v38-backup")
    Burl::Upgrade.backup_path("/home/p/notes.burl", 38).ends_with?(".burl").should be_false
  end
end
