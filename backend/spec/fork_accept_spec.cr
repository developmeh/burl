require "./spec_helper"
require "../src/burl/phone_engine"
require "../src/burl/cli"

# A computed sync answer (`Fork.answer`) as home takes it: over the pipe
# from the child, checked and pinned (`Fork.accept!`), and served by
# `/sync` with no fork file. Helpers are prefixed `fc_`.

private FC_WHEN = "2026-01-02T03:04:05.000Z"

private def fc_notes(db : Burl::Database) : Burl::Notes
  Burl::Notes.new(db.db)
end

private def fc_id(db : Burl::Database, title : String) : Int64
  fc_notes(db).all.find! { |n| n.title == title }.id
end

private def fc_line(db : Burl::Database, note_id : Int64) : String
  fc_notes(db).blocks.of(note_id)[0].stable_id
end

# Top > Plan > Deep; Elsewhere > Linked, which Plan links to; Left out.
private def fc_home(&)
  with_test_db do |home|
    notes = fc_notes(home)
    top = notes.create(nil, "Top", body: "top line")
    plan = notes.create(top.id, "Plan", body: "plan line\nsee [[Linked]]")
    notes.create(plan.id, "Deep", body: "deep line")
    elsewhere = notes.create(nil, "Elsewhere", body: "elsewhere words")
    notes.create(elsewhere.id, "Linked", body: "linked line")
    notes.create(nil, "Left out", body: "left out words")
    home.save
    yield home, top
  end
end

private def fc_objects(home : Burl::Database) : Int64
  home.db.scalar("SELECT count(*) FROM objects").as(Int64)
end

# Nothing of `answer` was taken: no record, no pin and no object.
private def fc_refused(home : Burl::Database, answer : Burl::Fork::Answer, note_id : Int64,
                       choices : Burl::Fork::Choices = Burl::Fork::SERVED_CHOICES) : Nil
  before = fc_objects(home)
  expect_raises(Burl::Fork::NotAsChosen) { Burl::Fork.accept!(home, answer, note_id, choices) }
  Burl::Copies.published?(home.db, answer.copy_id).should be_false
  home.merkle.root_named("fork:#{answer.copy_id}").should be_nil
  fc_objects(home).should eq(before)
end

# Every object under the pinned root is in home's store.
private def fc_whole(home : Burl::Database, copy_id : String) : Int32
  todo = [home.merkle.root_hash_named("fork:#{copy_id}").not_nil!]
  seen = Set(String).new
  while hash = todo.pop?
    next unless seen.add?(hash)
    home.merkle.object(hash).should_not be_nil
    todo.concat(home.merkle.edges_of(hash))
  end
  seen.size
end

private def fc_bytes(answer : Burl::Fork::Answer) : Bytes
  io = IO::Memory.new
  Burl::Fork.write_answer(answer, io)
  io.to_slice
end

describe "Burl::Fork.accept!" do
  it "pins the answer with everything under its root in the store, and records the copy" do
    fc_home do |home, top|
      Burl::Annotations.new(home.db).annotate(fc_id(home, "Plan"), fc_line(home, fc_id(home, "Plan")), "a remark", at: FC_WHEN)
      Burl::Guidance.new(home.db).set(fc_id(home, "Deep"), ["on a child"])
      Burl::Guidance.new(home.db).set(top.id, ["from the top"])
      home.save
      answer = Burl::Fork.answer(home, fc_id(home, "Plan"))
      Burl::Fork.accept!(home, answer, fc_id(home, "Plan"))
      Burl::Copies.published?(home.db, answer.copy_id).should be_true
      home.merkle.root_hash_named("fork:#{answer.copy_id}").should eq(answer.root)
      fc_whole(home, answer.copy_id).should eq(answer.objects.map(&.hash).to_set.size)
    end
  end

  it "stores again what was collected since the read" do
    fc_home do |home, top|
      answer = Burl::Fork.answer(home, top.id)
      fc_notes(home).set_body(fc_id(home, "Deep"), "other words")
      home.merkle.drop_checkpoints!
      home.merkle.gc!
      # The fixture fired: something the answer names is gone.
      answer.objects.any? { |o| home.merkle.object_kind(o.hash).nil? }.should be_true
      Burl::Fork.accept!(home, answer, top.id)
      fc_whole(home, answer.copy_id)
    end
  end

  it "refuses a copy id that is not 32 hex characters" do
    fc_home do |home, top|
      answer = Burl::Fork.answer(home, top.id)
      ["", "a" * 31, "a" * 33, "g" * 32, "A" * 32, "#{"a" * 32}\n"].each do |id|
        fc_refused(home, answer.copy_with(copy_id: id), top.id)
      end
    end
  end

  it "refuses a note the copy does not take" do
    fc_home do |home, _|
      plan = fc_id(home, "Plan")
      notes = fc_notes(home)
      notes.create(nil, "Pointer", body: "see [[Plan]]")
      home.save
      wide = Burl::Fork::Choices.new(backlinks: true, last_accepted: true)
      fc_refused(home, Burl::Fork.answer(home, plan, wide), plan)
    end
  end

  it "refuses a note that left the selection since the read" do
    fc_home do |home, top|
      answer = Burl::Fork.answer(home, top.id)
      Burl::Deleted.trash!(fc_notes(home), fc_id(home, "Deep"))
      fc_refused(home, answer, top.id)
    end
  end

  it "refuses the linked folder when nothing is linked any more" do
    fc_home do |home, _|
      plan = fc_id(home, "Plan")
      answer = Burl::Fork.answer(home, plan)
      # The fixture fired: the answer carries the linked note.
      answer.objects.any?(&.text.includes?("linked line")).should be_true
      fc_notes(home).set_body(plan, "plan line")
      fc_refused(home, answer, plan)
    end
  end

  it "refuses a remark that is not live" do
    fc_home do |home, top|
      plan = fc_id(home, "Plan")
      remarks = Burl::Annotations.new(home.db)
      remark = remarks.annotate(plan, fc_line(home, plan), "goes", at: FC_WHEN)
      answer = Burl::Fork.answer(home, top.id)
      remarks.remove(remark.stable_id)
      fc_refused(home, answer, top.id)
    end
  end

  it "refuses guidance the copy would not be given" do
    fc_home do |home, top|
      deep = fc_id(home, "Deep")
      Burl::Guidance.new(home.db).set(deep, ["on a child"])
      answer = Burl::Fork.answer(home, top.id)
      Burl::Guidance.new(home.db).set(deep, [] of String)
      fc_refused(home, answer, top.id)
    end
  end

  it "refuses a note that lists a shortcut" do
    with_test_db do |home|
      note = fc_notes(home).create(nil, "Alone", body: "one")
      home.save
      answer = Burl::Fork.answer(home, note.id)
      row = Burl::Merkle::Row.new(note.id, nil, note.stable_id, note.sort_key, note.title, note.format,
        note.extension, note.icon, note.rich_spans, false, false)
      attached = {note.id => Burl::Merkle::Attached.new([] of Burl::Merkle::FileEntry, [] of Burl::Merkle::LinkedEntry,
        [Burl::Merkle::ShortcutEntry.new("/nowhere/doc.pdf")])}
      tree = Burl::Merkle.tree([row], {} of Int64 => Array(Burl::Blocks::Block), {} of Int64 => Array(Burl::Blocks::Block),
        {} of String => Array(Burl::Annotations::Annotation), attached, [] of {String, String})
      fc_refused(home, answer.copy_with(root: tree.root_hash, objects: tree.blobs), note.id)
    end
  end
end

describe "the computed answer over a pipe" do
  it "arrives as it was sent, with each object's hash taken again" do
    fc_home do |home, top|
      answer = Burl::Fork.answer(home, top.id)
      read = Burl::Fork.read_answer(IO::Memory.new(fc_bytes(answer)))
      read.objects.should eq(answer.objects)
      read.root.should eq(answer.root)
      read.notes.map(&.to_json).should eq(answer.notes.map(&.to_json))
      read.identity.map(&.to_json).should eq(answer.identity.map(&.to_json))
    end
  end

  it "is refused when cut off anywhere, or over the size allowed" do
    fc_home do |home, top|
      bytes = fc_bytes(Burl::Fork.answer(home, top.id))
      {0, 10, bytes.size // 4, bytes.size // 2, bytes.size - 40, bytes.size - 1}.each do |size|
        expect_raises(Burl::Fork::Error) { Burl::Fork.read_answer(IO::Memory.new(bytes[0, size])) }
      end
      expect_raises(Burl::Fork::Error) { Burl::Fork.read_answer(IO::Memory.new(bytes), bytes.size // 2) }
    end
  end

  it "is what `fork --answer=` writes, and nothing is recorded at home" do
    fc_home do |home, top|
      sid = top.stable_id
      printed = IO::Memory.new
      err = IO::Memory.new
      args = ["fork", home.path, sid, "-", "--stamp=false", "--answer=#{Burl::Migrate::CURRENT_VERSION}"]
      Burl::CLI.run(args, printed, err).should eq(Burl::CLI::OK)
      printed.rewind
      read = Burl::Fork.read_answer(printed)
      read.note_count.should eq(Burl::Fork.answer(home, top.id).note_count)
      Burl::Copies.published(home.db).should be_empty

      {["fork", home.path, sid, "-", "--answer=45"],
       ["fork", home.path, sid, "x.burl", "--stamp=false", "--answer=45"],
       ["fork", home.path, sid, "-", "--stamp=false", "--answer=new"]}.each do |wrong|
        Burl::CLI.run(wrong, IO::Memory.new, IO::Memory.new).should_not eq(Burl::CLI::OK)
      end
    end
  end

  it "is not had from a child that fails" do
    with_scratch_path(".sh") do |exe|
      File.write(exe, "#!/bin/sh\necho 'burl-backend: unknown option \"--answer=45\"' >&2\nexit 64\n")
      File.chmod(exe, 0o755)
      expect_raises(Burl::Fork::Child::Unavailable, "unknown option") do
        Burl::Fork::Child.answer(exe, "home.burl", "a" * 32, 45)
      end
    end
  end
end

describe "Burl::Fork.answer's one reading" do
  it "holds the notebook at one moment while a save lands" do
    fc_home do |home, top|
      saved = false
      Burl::Fork.on_read = ->(_id : Int64) do
        unless saved
          saved = true
          fc_notes(home).set_body(fc_id(home, "Deep"), "written meanwhile")
        end
      end
      begin
        answer = Burl::Fork.answer(home, top.id)
        saved.should be_true
        texts = answer.objects.map(&.text).join
        texts.should contain("deep line")
        texts.should_not contain("written meanwhile")
        # The fixture fired: the write is there for the next reading.
        Burl::Fork.answer(home, top.id).objects.map(&.text).join.should contain("written meanwhile")
      ensure
        Burl::Fork.on_read = nil
      end
    end
  end

  it "gives way when it takes too long" do
    fc_home do |home, top|
      expect_raises(Burl::Fork::Error, "too long") do
        Burl::Fork.answer(home, top.id, read_limit: -1.second)
      end
    end
  end

  # An older version of a carried note, a removed remark and the notes left
  # out are all in home's store.
  it "holds nothing of a left-out note, a deleted line or a removed remark" do
    fc_home do |home, top|
      plan = fc_id(home, "Plan")
      notes = fc_notes(home)
      notes.set_body(plan, "plan line\nsee [[Linked]]\nsince deleted words")
      home.save
      remarks = Burl::Annotations.new(home.db)
      remark = remarks.annotate(plan, fc_line(home, plan), "withdrawn remark words", at: FC_WHEN)
      home.save
      remarks.remove(remark.stable_id)
      notes.set_body(plan, "plan line\nsee [[Linked]]")
      home.save
      # The fixture fired: home still holds the older version.
      home.db.scalar("SELECT count(*) FROM objects WHERE instr(body, 'since deleted words') > 0").as(Int64).should be > 0

      sent = String.new(fc_bytes(Burl::Fork.answer(home, top.id))).scrub
      sent.should contain("plan line")
      {"left out words", "Left out", "elsewhere words", "since deleted words", "withdrawn remark words"}.each do |words|
        sent.should_not contain(words)
      end
    end
  end
end

describe "/sync with no fork file" do
  it "answers a sync without building one" do
    saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
             Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
    previous = Burl::Attribution.process
    log = IO::Memory.new
    built = 0
    begin
      with_scratch_path(".app") do |app|
        Burl::PhoneEngine.home!(app)
        fc_home do |home, top|
          with_scratch_path(".spool") do |spool|
            Dir.mkdir_p(spool)
            gate = Burl::Serve::Gate.new
            host = Burl::Serve::Host.new(home, gate, spool: spool, log: log, host_key: Burl::Serve::HostKey.generate,
              receive_enabled: true, forks_enabled: true)
            host.sync_enabled = true
            host.bind("127.0.0.1", 0)
            spawn { host.listen }
            Fiber.yield
            begin
              path = File.join(app, "phone.burl")
              Burl::PhoneEngine.pull_first(host.base_url, gate.code, top.stable_id, path)
              engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
              begin
                Burl::Fork.on_create = ->(_conn : DB::Connection) { built += 1; nil }
                fc_notes(home).set_body(fc_id(home, "Deep"), "changed at home")
                home.save
                engine.sync(host.base_url, gate.code, top.stable_id)
                engine.db.db.query_one("SELECT body FROM notes WHERE title = 'Deep'", as: String).should eq("changed at home")
              ensure
                engine.close
              end
            ensure
              host.close
            end
          end
        end
      end
    ensure
      Burl::Fork.on_create = nil
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous
    end
    log.to_s.should_not contain("not computed")
    built.should eq(0)
  end

  # The child here gives an answer with such a copy id, and knows no option of
  # any other call, so the file is built in this process.
  it "builds the file when the answer's copy id is not 32 hex characters" do
    saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
             Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
    previous = Burl::Attribution.process
    log = IO::Memory.new
    built = 0
    begin
      with_scratch_path(".app") do |app|
        Burl::PhoneEngine.home!(app)
        fc_home do |home, top|
          with_scratch_path(".spool") do |spool|
            with_scratch_path(".sh") do |exe|
              with_scratch_path(".answer") do |sent|
                Dir.mkdir_p(spool)
                File.write(exe, "#!/bin/sh\ncase \"$*\" in *--answer=*) exec cat '#{sent}';; esac\necho 'burl-backend: unknown option' >&2\nexit 64\n")
                File.chmod(exe, 0o755)
                gate = Burl::Serve::Gate.new
                host = Burl::Serve::Host.new(home, gate, spool: spool, log: log, host_key: Burl::Serve::HostKey.generate,
                  receive_enabled: true, forks_enabled: true, fork_exe: exe)
                host.sync_enabled = true
                host.bind("127.0.0.1", 0)
                spawn { host.listen }
                Fiber.yield
                begin
                  path = File.join(app, "phone.burl")
                  Burl::PhoneEngine.pull_first(host.base_url, gate.code, top.stable_id, path)
                  engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
                  begin
                    Burl::Fork.on_create = ->(_conn : DB::Connection) { built += 1; nil }
                    fc_notes(home).set_body(fc_id(home, "Deep"), "changed at home")
                    home.save
                    answer = Burl::Fork.answer(home, top.id).copy_with(copy_id: "not a copy id")
                    File.write(sent, fc_bytes(answer))
                    engine.sync(host.base_url, gate.code, top.stable_id)
                    engine.db.db.query_one("SELECT body FROM notes WHERE title = 'Deep'", as: String).should eq("changed at home")
                    Burl::Copies.published?(home.db, "not a copy id").should be_false
                    home.merkle.root_named("fork:not a copy id").should be_nil
                  ensure
                    engine.close
                  end
                ensure
                  host.close
                end
              end
            end
          end
        end
      end
    ensure
      Burl::Fork.on_create = nil
      saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
      Burl::Attribution.process = previous
    end
    log.to_s.should contain("not computed")
    built.should eq(1)
  end
end
