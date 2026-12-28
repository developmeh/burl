require "./spec_helper"

# A merge that moves a file, SIGKILLed after it dropped the trigger and
# wrote, before it committed: the file reopens as it was, and the same merge
# then goes through.
#
# The writer is this spec binary run again with BURL_SPEC_KILL_MERGE_DB. It
# parks inside the merge's write and says so, and the spec kills it there.

private CONTENTS = "moved words".to_slice

private def merge_killed_writer(path : String, copy_path : String) : NoReturn
  Burl::Import.before_trigger_return = ->(conn : DB::Connection) do
    triggers = conn.scalar("SELECT COUNT(*) FROM main.sqlite_schema WHERE name = 'note_files_gc_delete'")
    STDOUT.puts "in-window #{triggers}"
    STDOUT.flush
    loop { sleep 1.second }
    nil
  end
  Burl::Database.open(path).import_from!(copy_path)
  STDOUT.puts "finished without reaching the window"
  STDOUT.flush
  LibC._exit(0)
end

if path = ENV["BURL_SPEC_KILL_MERGE_DB"]?
  merge_killed_writer(path, ENV["BURL_SPEC_KILL_MERGE_COPY"])
end

private def kill_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def kill_holders(db : Burl::Database) : Array(String)
  attachments = Burl::Attachments.new(db.db)
  Burl::Notes.new(db.db).all.select do |note|
    attachments.list(note.id).any? { |a| attachments.open_bytes(a) == CONTENTS }
  end.map(&.title)
end

private def kill_trigger(db : Burl::Database) : String
  db.db.query_one("SELECT sql FROM sqlite_schema WHERE name = 'note_files_gc_delete'", as: String)
end

describe "a merge that moves a file, killed before it committed" do
  {false, true}.each do |large|
    it "leaves the notebook as it was, and goes through the second time, " \
       "#{large ? "in the large format" : "embedded"}" do
      with_test_db do |home|
        with_scratch_path do |copy_path|
          notes = Burl::Notes.new(home.db)
          older = notes.create(nil, "Older", body: "older")
          notes.create(nil, "Newer", body: "newer")
          if large
            Burl::WriteTransaction.open(home.db) do |conn|
              file_id = Burl::Attachments.store_file(conn, "kept.bin", CONTENTS, nil)[0]
              Burl::Attachments.attach_file!(conn, older.id, file_id, "kept.bin")
              Burl::Merkle.new(conn).touch!(older.id)
            end
          else
            Burl::Attachments.new(home.db).add(older.id, "kept.bin", CONTENTS)
          end
          home.save
          home.publish_copy_to(copy_path)
          copy = Burl::Database.open(copy_path)
          attachments = Burl::Attachments.new(copy.db)
          attachments.move(attachments.list(kill_note(copy, "Older").id)[0], kill_note(copy, "Newer").id)
          copy.save
          copy.close
          trigger = kill_trigger(home)

          child = Process.new(Process.executable_path.not_nil!,
            env: {"BURL_SPEC_KILL_MERGE_DB" => home.path, "BURL_SPEC_KILL_MERGE_COPY" => copy_path},
            output: Process::Redirect::Pipe, error: Process::Redirect::Inherit)
          said = child.output.gets.to_s
          child.signal(Signal::KILL) unless child.terminated?
          child.wait
          said.should eq("in-window 0")

          again = Burl::Database.open(home.path)
          begin
            kill_trigger(again).should eq(trigger)
            kill_holders(again).should eq(["Older"])
            again.db.query_one("PRAGMA integrity_check", as: String).should eq("ok")
            again.import_from!(copy_path)
            again.save
            kill_holders(again).should eq(["Newer"])
            kill_trigger(again).should eq(trigger)
          ensure
            again.close
          end
        end
      end
    end
  end
end
