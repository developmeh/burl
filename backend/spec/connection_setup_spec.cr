require "./spec_helper"

describe Burl::ConnectionSetup do
  # crystal-db keeps one hook per pool and `setup_connection` replaces it,
  # so a raw call anywhere else would silently drop the steps set here,
  # the registry's "held-key" among them. Only backend/src is read: it is
  # all this suite's sandbox has.
  it "is the only caller of setup_connection in src" do
    sources = Dir.glob(File.join(__DIR__, "..", "src", "**", "*.cr"))
    callers = sources.select do |file|
      File.read_lines(file).any? { |line| !line.lstrip.starts_with?('#') && line.includes?(".setup_connection") }
    end
    # The control: the scan sees the one call there is.
    callers.map { |file| File.basename(file) }.should eq(["connection_setup.cr"])
  end

  # `upgrade_if_free!` installs WriteAudit's hook again on a pool that is
  # already open. Installed raw, that would drop the registry's step and
  # leave every notebook that was opened held able to grow its pool onto a
  # replacement. Without the step the helper's new connection is not
  # refused.
  it "keeps the registry's held-key step through a later WriteAudit install" do
    {% unless flag?(:linux) %}
      pending!("reads /proc/self/fd, which only Linux has")
    {% end %}
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        Burl::WriteAudit.install(db.db) { }
        replace_and_refuse_a_new_connection(db)
      ensure
        db.close
      end
    end
  end

  # A hook installed again re-runs the held-key step over idle
  # connections, so it can stat the path in the moment a tool has renamed
  # the notebook away and not yet back. Nothing at the path is not a
  # different file. A key let go for it stays gone, and
  # `.database_file?` would then open and close a descriptor on the
  # notebook, dropping SQLite's lock (burl-ff, 2026-10-17).
  it "keeps the key when the path is briefly absent" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        File.rename(path, "#{path}.away")
        Burl::WriteAudit.install(db.db) { }
        File.rename("#{path}.away", path)
        db.holding?.should be_true
        Burl::Database.held_by_this_process?(path).should be_true
      ensure
        db.close
      end
    end
  end

  it "runs every named step on a new connection, and a step set again replaces only itself" do
    with_scratch_path do |path|
      db = DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}")
      begin
        ran = [] of String
        Burl::ConnectionSetup.set(db, "a") { ran << "a1" }
        Burl::ConnectionSetup.set(db, "b") { ran << "b" }
        Burl::ConnectionSetup.set(db, "a") { ran << "a2" }
        ran.clear

        first = db.pool.checkout
        second = db.pool.checkout # a new physical connection
        ran.should eq(["a2", "b"])
        db.pool.release(first)
        db.pool.release(second)
      ensure
        db.close
        Burl::ConnectionSetup.forget(db)
      end
    end
  end
end
