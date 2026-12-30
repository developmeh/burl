require "./spec_helper"

# A pull of a whole notebook (`SyncExchange.tree_down`) with a save made
# between its tree and each of the reads that follow it: the pull, the
# merge, the next pull, then an edit on the puller sent back. Helpers are
# prefixed `tm_`, since every backend spec shares one binary.

private STEPS = ["notes", "retired", "identity", "shortcuts", "copies"]
private SAVES = ["a line and its file moved", "a note moved", "a note deleted for good", "a remark removed"]

private def tm_notes(db : Burl::Database) : Burl::Notes
  Burl::Notes.new(db.db)
end

private def tm_note(db : Burl::Database, title : String) : Burl::Note
  tm_notes(db).all.find! { |note| note.title == title }
end

private def tm_set(db : Burl::Database, title : String, body : String) : Nil
  tm_notes(db).set_body(tm_note(db, title).id, body)
end

# Every note but Deleted: its parent, lines, files, shortcuts and remarks.
private def tm_state(db : Burl::Database) : Array(String)
  notes = tm_notes(db).all
  attachments = Burl::Attachments.new(db.db)
  remarks = Burl::Annotations.new(db.db)
  notes.reject { |n| n.title == "Deleted" }.map do |note|
    parent = note.parent_id.try { |id| notes.find { |n| n.id == id }.try(&.title) } || "-"
    lines = note.body.split('\n').reject(&.empty?)
    files = attachments.list(note.id).map { |a| a.kind.shortcut? ? "#{a.filename}(shortcut)" : a.filename }.sort!
    said = remarks.of(note.id).map(&.text).sort!
    "#{note.title} under #{parent}: lines=#{lines} files=#{files} remarks=#{said}"
  end.sort!
end

private def tm_seed(home : Burl::Database, linked : String) : Nil
  notes = tm_notes(home)
  work = notes.create(nil, "Work", body: "w1")
  log = notes.create(work.id, "Log", body: "log\n\nmoving line")
  other = notes.create(work.id, "Other", body: "other\n\nremarked line")
  doomed = notes.create(work.id, "Doomed", body: "doomed\n\ndoomed line")
  attachments = Burl::Attachments.new(home.db)
  attachments.add(log.id, "keep.txt", "kept bytes".to_slice)
  attachments.add(log.id, "moved.txt", "moved bytes".to_slice)
  attachments.add(doomed.id, "doomed.txt", "doomed bytes".to_slice)
  attachments.add_shortcut(log.id, linked, "linked.txt")
  attachments.add_shortcut(doomed.id, linked, "gone.txt")
  line = home.db.query_one("SELECT stable_id FROM blocks WHERE note_id = ? AND text = ?",
    other.id, "remarked line", as: String)
  Burl::Annotations.new(home.db).annotate(other.id, line, "a remark")
end

private def tm_save_made(home : Burl::Database, which : String) : Nil
  notes = tm_notes(home)
  case which
  when "a line and its file moved"
    tm_set(home, "Other", "other\n\nremarked line\n\nmoving line")
    tm_set(home, "Log", "log")
    attachments = Burl::Attachments.new(home.db)
    moved = attachments.list(tm_note(home, "Log").id).find! { |a| a.filename == "moved.txt" }
    bytes = attachments.open_bytes(moved)
    attachments.add(tm_note(home, "Other").id, "moved.txt", bytes)
    attachments.remove(moved)
  when "a note moved"
    notes.move(tm_note(home, "Log").id, tm_note(home, "Other").id,
      Burl::SortKey.key_between(nil, nil, Burl::DeviceId.current))
  when "a note deleted for good"
    id = tm_note(home, "Doomed").id
    Burl::Deleted.trash!(notes, id)
    Burl::Deleted.purge!(notes, id)
  else
    remarks = Burl::Annotations.new(home.db)
    remarks.remove(remarks.of(tm_note(home, "Other").id).first.stable_id)
  end
end

private def tm_rows(db : Burl::Database) : Array(Burl::SyncExchange::RootRow)
  db.merkle.roots.map { |r| Burl::SyncExchange::RootRow.new(r.name, r.hash, r.kind, r.created_at) }
end

# `merge PATH DEST` as the CLI verb runs it.
private def tm_merge(desk : Burl::Database, dest : String) : Nil
  desk.import_from!(dest)
  Burl::SyncExchange.keep_pulled!(desk, dest)
  desk.save
end

# `send`: home drains a snapshot of the desk.
private def tm_send(desk : Burl::Database, home : Burl::Database) : Nil
  with_scratch_path do |snapshot|
    desk.publish_snapshot_to(snapshot)
    home.import_from!(snapshot)
    home.save
  end
end

# A pull and its merge. `between` is run between the tree being taken and
# the file being rebuilt. Returns the rebuilt file's state, or why there
# is no file.
private def tm_pull(home : Burl::Database, desk : Burl::Database,
                    between : Proc(Nil)? = nil) : Array(String) | String
  plan = Burl::SyncExchange.plan_pull(desk, tm_rows(home))
  tree = Burl::SyncExchange.tree_down(home, plan.want, plan.held)
  between.try &.call
  with_scratch_path do |dest|
    begin
      Burl::SyncExchange.rebuild!(desk, tree, plan, dest) do |hash|
        Burl::Attachments.local_bytes(home.db, hash) || raise "home no longer has #{hash}"
      end
    rescue ex
      return "no file: #{ex.message}"
    end
    pulled = Burl::Database.open(dest)
    state = begin
      tm_state(pulled)
    ensure
      pulled.close
    end
    tm_merge(desk, dest)
    state
  end
end

private def tm_say(label : String, what : String, got : Array(String), want : Array(String)) : Nil
  return STDERR.puts("SYNCMOMENT #{label}: #{what}: as expected") if got == want
  STDERR.puts "SYNCMOMENT #{label}: #{what}: has #{got - want} lacks #{want - got}"
end

# `step` nil is the control: the save lands after the pull's reads.
private def tm_case(step : String?, which : String) : Nil
  label = "#{which}, #{step || "after the reads"}"
  saved = Burl::Attribution.process
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  with_scratch_path(".txt") do |linked|
    File.write(linked, "linked")
    with_test_db do |home|
      tm_seed(home, linked)
      home.save
      with_scratch_path do |desk_path|
        home.publish_snapshot_to(desk_path)
        desk = Burl::Database.open(desk_path)
        begin
          tm_set(home, "Work", "w1\nw2")
          home.save
          before = tm_state(home)
          fired = false
          if step
            Burl::SyncExchange.on_tree_read = ->(name : String) do
              if name == step && !fired
                fired = true
                tm_save_made(home, which)
              end
              nil
            end
          end
          late = step ? nil : -> { tm_save_made(home, which) }
          pulled = begin
            tm_pull(home, desk, late)
          ensure
            Burl::SyncExchange.on_tree_read = nil
          end
          fired.should be_true if step
          home.save
          after = tm_state(home)

          one_moment = !pulled.is_a?(Array) || pulled == before || pulled == after
          if pulled.is_a?(Array)
            STDERR.puts "SYNCMOMENT #{label}: the pulled file is #{pulled == before ? "home before" : pulled == after ? "home after" : "a mix: has #{pulled - before} lacks #{before - pulled}"}"
          else
            STDERR.puts "SYNCMOMENT #{label}: #{pulled}"
          end

          tm_pull(home, desk)
          tm_say(label, "desk after the next pull", tm_state(desk), after)
          tm_set(desk, "Work", "w1\nw2\ndesk edit")
          desk.save
          want = after.map(&.sub(%(lines=["w1", "w2"]), %(lines=["w1", "w2", "desk edit"])))
          tm_send(desk, home)
          tm_say(label, "home after the send", tm_state(home), want)

          one_moment.should be_true
          tm_state(home).should eq(want)
          tm_state(desk).should eq(want)
        ensure
          desk.close
        end
      end
    end
  end
ensure
  Burl::Attribution.process = saved
end

describe "a pull of a whole notebook with a save made while it is read" do
  SAVES.each do |which|
    it "control, #{which} after the reads" do
      tm_case(nil, which)
    end

    STEPS.each do |step|
      it "#{which} before the #{step} read: one moment, then both sides alike" do
        tm_case(step, which)
      end
    end
  end
end
