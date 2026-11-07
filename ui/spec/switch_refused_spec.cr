require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285's backlog (lane-busywrites' audit, item (e); lane-busy2):
# opening another file, a new file, or Save As, while another program
# holds the outgoing file's write lock. The switch waits for the lock, as
# ruled, and when it is still refused it must leave the person in their
# own file with nothing behind it: no connection to the target left open,
# no new file left on disk. Before lane-busy2 the target was opened (or
# created, or copied) before the outgoing save, and a refused save left it
# open with nothing to close it (probe P4 on master 74ae9602: 4 and 3 file
# descriptors on the target, and New's file on disk).
class Burl::UI::App
  def sr_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def sr_step(step : String) : Nil
    run_script(step)
  end
end

# Save As with the lock arriving between the copy and the switch: the
# next `save_copy_to` takes the outgoing file's lock on a second
# connection once its copy is written. `SR_HOLDS` keeps that connection
# until the spec lets it go.
SR_HOLDS = [] of Burl::Database

class Burl::Database
  class_property sr_hold_after_copy = false

  def save_copy_to(path : String) : String?
    result = previous_def
    if Burl::Database.sr_hold_after_copy
      Burl::Database.sr_hold_after_copy = false
      other = Burl::Database.open(self.path)
      other.db.exec "BEGIN IMMEDIATE"
      SR_HOLDS << other
    end
    result
  end
end

private def sr_release! : Nil
  SR_HOLDS.each do |other|
    other.db.exec "ROLLBACK"
    other.close
  end
  SR_HOLDS.clear
end

private def sr_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Mine", "body")
        db.save
        app = Burl::UI::App.new(notes, db)
        app.sr_select!(note.id)
        # Something owed, so the switch has an outgoing save to make.
        app.sr_step("create-sibling")
        app.sr_step("escape")
        begin
          yield app, db, dir
        ensure
          # A switch leaves the window on a connection only this closes.
          app.db.close unless app.db.same?(db)
        end
      end
    ensure
      sr_release!
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

private def holding(db : Burl::Database, &)
  other = Burl::Database.open(db.path)
  begin
    other.db.exec "BEGIN IMMEDIATE"
    yield
  ensure
    other.db.exec "ROLLBACK"
    other.close
  end
end

# This process's open file descriptors on `path` (its `-wal` and `-shm`
# included).
private def fds_on(path : String) : Int32
  Dir.children("/proc/self/fd").count do |fd|
    File.readlink("/proc/self/fd/#{fd}").starts_with?(path) rescue false
  end
end

private def switch(app : Burl::UI::App, verb : String, target : String) : Nil
  case verb
  when "open"    then app.open_database!(target)
  when "new"     then app.new_database!(target)
  when "save_as" then app.save_as!(target)
  end
end

describe "switching files when the outgoing save is refused (plan 285 (e), lane-busy2)" do
  {"open", "new", "save_as"}.each do |verb|
    it "#{verb}: leaves the person in their file, nothing open on the target, and no file behind" do
      sr_app do |app, db, dir|
        target = File.join(dir, "target-#{verb}.burl")
        Burl::Database.create(target).close if verb == "open"
        raised = nil
        holding(db) do
          switch(app, verb, target)
        rescue ex
          raised = ex
        end

        # The fixture fired: the switch was refused.
        raised.should_not be_nil
        app.db.path.should eq(db.path)
        fds_on(target).should eq(0)
        File.exists?(target).should eq(verb == "open")
      end
    end
  end

  # The lock arrives after Save As has saved home and written the copy.
  # The switch writes nothing more to home (the copy's fork row and pin are
  # already committed), so the lock cannot refuse it: the person lands in
  # the copy, and home records the copy that exists. Before lane-busy2 the
  # switch saved home again, was refused, and left the copy behind with
  # its connection open (four descriptors).
  it "save_as with the lock arriving after the copy: switches to the copy, which home records" do
    home = ""
    sr_app do |app, db, dir|
      home = db.path
      target = File.join(dir, "target-late.burl")
      Burl::Database.sr_hold_after_copy = true
      app.save_as!(target)
      # The fixture fired: the lock was taken after the copy.
      SR_HOLDS.size.should eq(1)
      sr_release!
      app.db.path.should eq(target)
      home_now = Burl::Database.open(home)
      begin
        home_now.db.query_one("SELECT count(*) FROM published_copies", as: Int64).should eq(1)
      ensure
        home_now.close
      end
    end
  end

  # The presence control: with nothing held, each switch lands on the
  # target, so `fds_on` sees a file this process has open.
  {"open", "new", "save_as"}.each do |verb|
    it "#{verb}: switches when nothing holds the lock" do
      sr_app do |app, _db, dir|
        target = File.join(dir, "free-#{verb}.burl")
        Burl::Database.create(target).close if verb == "open"
        switch(app, verb, target)
        app.db.path.should eq(target)
        fds_on(target).should be > 0
      end
    end
  end
end
