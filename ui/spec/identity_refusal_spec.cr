require "./spec_helper"

# A change to identity.json that could not be written is said in the
# footer as a refusal (plan 186 backlog, identity.json through
# `AtomicReplace`; burl-identity asked for the line). Before, a held lock
# did not exist, and an unwritable identity.json was renamed over.

# A store whose update hits a full disk once `full` is set: a plain
# IO::Error, not File::Error, which is what ENOSPC raises from the write
# or the fsync (burl-support2, I2).
private class IdentityRefusalFullDisk < Burl::Identity::Store
  property full = false

  def update!(&) : String?
    raise IO::Error.new("Error writing file: No space left on device") if full
    super { |config| yield config }
  end
end

private def with_refusal_app(&)
  dir = File.tempname("burl-spec-identity-refusal", "")
  Dir.mkdir_p(dir)
  saved = {"HOME" => ENV["HOME"]?, "BURL_UI_SETTINGS" => ENV["BURL_UI_SETTINGS"]?}
  saved_identity = Burl::Attribution.identity
  ENV["HOME"] = dir
  ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
  config = File.join(dir, "config")
  store = IdentityRefusalFullDisk.new(config, nil, lock_wait: 50.milliseconds)
  Burl::Attribution.identity = store
  begin
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Welcome", body: "Start here.")
      db.save
      app = Burl::UI::App.new(notes, db)
      root = Burl::Identity::Root.new("SHA256:spec", Bytes[1, 2, 3], "lenovo", "/keys/spec")
      store.update! { |c| c.pin!(db.path, root) }
      yield app, store, db, File.join(config, Burl::Identity::FILE)
    end
  ensure
    Burl::Attribution.identity = saved_identity
    saved.each { |k, v| v ? (ENV[k] = v) : ENV.delete(k) }
    FileUtils.rm_rf(dir)
  end
end

describe "a change to identity.json that cannot be written (plan 186)" do
  it "says so in the footer while another burl holds the lock, keeps the pin, and goes through once it is let go" do
    with_refusal_app do |app, store, db, path|
      lock = File.join(File.dirname(path), ".#{Burl::Identity::FILE}.lock")
      File.open(lock, "a") do |held|
        held.flock_exclusive
        app.identity_unpin!
        app.link_status_refusal.should eq("identity not saved: identity.json is busy")
        store.config.pinned?(db.path).should be_true
      end
      # The control: the same unpin with nobody holding the lock.
      app.identity_unpin!
      store.config.pinned?(db.path).should be_false
    end
  end

  it "says so in the footer when the disk is full, rather than raising into the frame" do
    with_refusal_app do |app, store, db, _path|
      store.full = true
      app.identity_unpin!
      app.link_status_refusal.should eq("identity not saved: Error writing file: No space left on device")
      store.full = false
      store.config.pinned?(db.path).should be_true
    end
  end

  it "says so in the footer when identity.json is not writable, and keeps the pin" do
    with_refusal_app do |app, store, db, path|
      File.chmod(path, 0o400)
      app.identity_unpin!
      app.link_status_refusal.to_s.should start_with("identity not saved: ")
      app.link_status_refusal.to_s.should contain("identity.json")
      store.config.pinned?(db.path).should be_true
    end
  end
end
