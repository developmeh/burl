require "./spec_helper"
require "../src/burl/serve"
require "../src/burl/cli"
require "../src/burl/mcp"
require "../src/burl/phone_engine"

# An id from outside is 32 hex characters: a note's, a line's, a guidance
# line's and a remark's. Each way in is held to it, names the note and brings
# nothing in, and each has a control where the same notebook, its ids as burl
# made them, comes in. Helpers are prefixed `oid_`, since every backend spec
# shares one binary.

private OID_KINDS = ["note", "line", "guidance", "remark"]

# The right length and not hex.
private OID_ODD = "Q" * 32

private OID_SENTENCE = %(The note "Theirs" has an id that burl did not make, so nothing was brought in. ) +
                       "On the computer it came from: copy its text to a new note, delete the old one, empty Deleted, and try again."

# Adds a note "Theirs" to `db`, under "Top", with a guidance line and a
# remark, then gives one of its rows the id `odd`, and saves the tree that
# holds it. With `kind` nil every id stays as burl made it.
private def oid_theirs!(db : Burl::Database, kind : String?, odd : String = OID_ODD) : Nil
  notes = Burl::Notes.new(db.db)
  top = notes.all.find! { |n| n.title == "Top" }
  note = notes.create(top.id, "Theirs", body: "one\ntwo")
  Burl::Guidance.new(db.db).set(note.id, ["Ask first."])
  Burl::Annotations.new(db.db).annotate(note.id, notes.blocks.of(note.id).first.stable_id, "a remark")
  statement = case kind
              when "note"     then "UPDATE notes SET stable_id = ? WHERE id = ?"
              when "line"     then "UPDATE blocks SET stable_id = ? WHERE id = (SELECT max(id) FROM blocks WHERE note_id = ?)"
              when "guidance" then "UPDATE guidance_blocks SET stable_id = ? WHERE note_id = ?"
              when "remark"   then "UPDATE annotations SET stable_id = ? WHERE note_stable_id = (SELECT stable_id FROM notes WHERE id = ?)"
              end
  if statement
    db.db.exec("UPDATE annotations SET note_stable_id = ?", odd) if kind == "note"
    db.db.exec(statement, odd, note.id).rows_affected.should eq(1)
    db.merkle.rebuild!
  end
  db.save
end

# Home with "Top", and a snapshot of it that then took "Theirs".
private def oid_pair(kind : String?, &)
  with_test_db do |home|
    Burl::Notes.new(home.db).create(nil, "Top", body: "top")
    home.save
    with_scratch_path do |path|
      home.publish_snapshot_to(path)
      theirs = Burl::Database.open(path)
      begin
        oid_theirs!(theirs, kind)
        yield home, theirs
      ensure
        theirs.close
      end
    end
  end
end

# Gives `db` a live tree in which "Theirs" says its parent is `parent`, every
# object and list under the hash it has.
private def oid_parent!(db : Burl::Database, parent : String) : Nil
  merkle = db.merkle
  root = merkle.root_hash
  tops = merkle.edges_of(root)
  top = tops.find! { |hash| merkle.object_kind(hash) == "note" && merkle.note_object(hash).title == "Top" }
  under = merkle.edges_of(top)
  note = under.find! { |hash| merkle.object_kind(hash) == "note" && merkle.note_object(hash).title == "Theirs" }
  body = merkle.object(note).not_nil!
  own = "+32:#{merkle.note_object(top).stable_id},"
  body.scan(own).size.should eq(1)
  put = ->(kind : String, text : String, edges : Array(String)) do
    blob = Burl::Merkle::Blob.of(kind, text, edges)
    merkle.ingest!(blob.hash, blob.kind, blob.text, blob.children)
    blob.hash
  end
  changed = put.call("note", body.sub(own, "+#{parent.bytesize}:#{parent},"), merkle.edges_of(note))
  above = put.call("note", merkle.object(top).not_nil!, under.map { |hash| hash == note ? changed : hash })
  live = put.call("root", merkle.object(root).not_nil!, tops.map { |hash| hash == top ? above : hash })
  db.db.exec("UPDATE merkle_roots SET hash = ? WHERE name = 'live'", Burl::Merkle.bin(live))
  merkle.root_hash.should eq(live)
  merkle.note_object(changed).parent_stable_id.should eq(parent)
end

private def oid_state(db : Burl::Database) : {String, Array(String), Int64}
  {db.merkle.root_hash, db.db.query_all("SELECT title FROM notes ORDER BY id", as: String),
   db.db.query_one("SELECT count(*) FROM imports", as: Int64)}
end

private def oid_titles(db : Burl::Database) : Array(String)
  db.db.query_all("SELECT title FROM notes ORDER BY id", as: String)
end

# `db` served on loopback, with an app folder and a config of their own.
private def oid_served(db : Burl::Database, &)
  saved = {"HOME", "XDG_CONFIG_HOME", "XDG_CACHE_HOME", "XDG_STATE_HOME", "XDG_DATA_HOME",
           Burl::Attribution::HOST_ENV_VAR}.map { |v| {v, ENV[v]?} }
  previous = Burl::Attribution.process
  with_scratch_path(".app") do |app|
    with_scratch_path(".spool") do |spool|
      Dir.mkdir_p(spool)
      Burl::PhoneEngine.home!(app)
      gate = Burl::Serve::Gate.new
      host = Burl::Serve::Host.new(db, gate, spool: spool, log: nil, host_key: Burl::Serve::HostKey.generate,
        receive_enabled: true, forks_enabled: true)
      host.sync_enabled = true
      host.bind("127.0.0.1", 0)
      spawn { host.listen }
      Fiber.yield
      begin
        yield host.base_url, gate, app
      ensure
        host.close
        saved.each { |(var, value)| value ? (ENV[var] = value) : ENV.delete(var) }
        Burl::Attribution.process = previous
      end
    end
  end
end

# The file at `path`, sent with the page's form as a browser sends it.
private def oid_browser_upload(url : String, gate : Burl::Serve::Gate, path : String) : HTTP::Client::Response
  boundary = MIME::Multipart.generate_boundary
  io = IO::Memory.new
  HTTP::FormData.build(io, boundary) do |form|
    File.open(path) { |file| form.file("burl", file, HTTP::FormData::FileMetadata.new(filename: "theirs.burl")) }
  end
  signed_in = OnChannel.post("#{url}/session", form: {"code" => gate.code})
  token = signed_in.cookies[Burl::Serve::Host::SESSION_COOKIE]?.try(&.value)
  OnChannel.post("#{url}#{Burl::Serve::Host::RECEIVE_ROUTE}", body: io.to_s, headers: HTTP::Headers{
    "Cookie"       => "#{Burl::Serve::Host::SESSION_COOKIE}=#{token}",
    "Content-Type" => "multipart/form-data; boundary=#{boundary}",
  })
end

# What `theirs` holds that `home` lacks, sent as objects.
private def oid_objects_upload(url : String, gate : Burl::Serve::Gate, home : Burl::Database, theirs : Burl::Database) : HTTP::Client::Response
  up = Burl::SyncExchange.up(theirs, home.merkle.roots.map(&.hash).uniq!)
  OnChannel.post("#{url}#{Burl::Serve::Host::SYNC_UP_ROUTE}", body: up.to_json,
    headers: HTTP::Headers{Burl::Serve::Host::CODE_HEADER => gate.code})
end

private def oid_cli(argv : Array(String)) : {Int32, String}
  stdout, stderr = IO::Memory.new, IO::Memory.new
  {Burl::CLI.run(argv, stdout, stderr), stderr.to_s}
end

describe Burl::OutsideIds do
  it "takes 32 lowercase hex characters and nothing else" do
    made = [Burl::Notes.new_stable_id, Burl::Blocks.new_stable_id, Burl::Annotations.new_stable_id,
            Burl::Archive::SECTION_STABLE_ID, Burl::Deleted::SECTION_STABLE_ID, "0123456789abcdef" * 2]
    made.reject { |id| Burl::OutsideIds.valid?(id) }.should be_empty
    others = ["", "a" * 31, "a" * 33, "A" * 32, OID_ODD, "#{"a" * 31}g", "#{"a" * 31}\n", "#{"a" * 31}\u0000",
              "é" * 16, Burl::Notes.new_stable_id.insert(8, '-')]
    others.select { |id| Burl::OutsideIds.valid?(id) }.should be_empty
  end

  it "asks a file's rows as it asks a string" do
    ["a" * 31, "a" * 33, "A" * 32, "#{"a" * 31}g", "é" * 16, "#{"a" * 32}\u0000z", "#{"a" * 31}\u0000"].each do |odd|
      with_test_db do |db|
        Burl::Notes.new(db.db).create(nil, "Top")
        oid_theirs!(db, nil)
        db.db.using_connection { |conn| Burl::Notes.outside_id_title(conn) }.should be_nil
        db.db.exec("UPDATE blocks SET stable_id = ? WHERE id = (SELECT max(id) FROM blocks)", odd)
        Burl::OutsideIds.valid?(odd).should be_false
        db.db.using_connection { |conn| Burl::Notes.outside_id_title(conn) }.should eq("Theirs")
      end
    end
  end

  it "quotes a title on one line, cut short, and never the id" do
    said = Burl::OutsideIds.sentence("a\nb" + "c" * 100)
    said.lines.size.should eq(1)
    said.should start_with(%(The note "a\\nb#{"c" * 57}..." has an id that burl did not make, so nothing was brought in. ))
  end
end

describe "an id of another shape on its way in" do
  OID_KINDS.each do |kind|
    it "is not taken from a merged file (#{kind})" do
      oid_pair(kind) do |home, theirs|
        before = oid_state(home)
        objects = home.db.scalar("SELECT count(*) FROM objects")
        expect_raises(Burl::Import::OutsideId) { home.import_report(theirs.path) }.message.should eq(OID_SENTENCE)
        expect_raises(Burl::Import::OutsideId) { home.import_from!(theirs.path) }.message.should eq(OID_SENTENCE)
        oid_state(home).should eq(before)
        home.db.scalar("SELECT count(*) FROM objects").should eq(objects)
      end
    end

    it "is not taken from a send by objects (#{kind})" do
      oid_pair(kind) do |home, theirs|
        before = oid_state(home)
        oid_served(home) do |url, gate, _|
          answer = oid_objects_upload(url, gate, home, theirs)
          answer.status_code.should eq(409)
          answer.body.strip.should eq(OID_SENTENCE)
          oid_state(home).should eq(before)
          # The sender then sends its whole file, whose answer it shows.
          status, said = oid_cli(["send", theirs.path, url, "--code=#{gate.code}"])
          status.should_not eq(0)
          said.should contain(OID_SENTENCE)
        end
        oid_state(home).should eq(before)
        home.merkle.roots.count(&.name.starts_with?(Burl::SyncExchange::UP_PIN_PREFIX)).should eq(0)
      end
    end

    it "is not taken from a browser's upload (#{kind})" do
      oid_pair(kind) do |home, theirs|
        before = oid_state(home)
        oid_served(home) do |url, gate, _|
          answer = oid_browser_upload(url, gate, theirs.path)
          answer.status_code.should eq(409)
          answer.body.strip.should eq(OID_SENTENCE)
        end
        oid_state(home).should eq(before)
      end
    end

    it "is not taken by a pull, and leaves no file (#{kind})" do
      oid_pair(kind) do |home, theirs|
        oid_served(theirs) do |url, gate, app|
          pulled = File.join(app, "pulled.burl")
          status, said = oid_cli(["pull", home.path, url, pulled, "--code=#{gate.code}"])
          status.should_not eq(0)
          said.should contain(OID_SENTENCE)
          File.exists?(pulled).should be_false
        end
      end
    end

    it "is not kept in a fetched file (#{kind})" do
      oid_pair(kind) do |_, theirs|
        oid_served(theirs) do |url, gate, app|
          fetched = File.join(app, "fetched.burl")
          said = expect_raises(Burl::Serve::Client::Corrupt) { Burl::Serve::Client.fetch(url, gate.code, fetched) }
          said.message.should eq(OID_SENTENCE)
          File.exists?(fetched).should be_false
        end
      end
    end

    it "is not taken by a phone's first copy, nor by its sync (#{kind})" do
      with_test_db do |home|
        top = Burl::Notes.new(home.db).create(nil, "Top", body: "top")
        home.save
        oid_served(home) do |url, gate, app|
          path = File.join(app, "phone.burl")
          Burl::PhoneEngine.pull_first(url, gate.code, top.stable_id, path)
          engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
          begin
            before = {engine.db.merkle.root_hash, oid_titles(engine.db)}
            before[1].should contain("Top")
            oid_theirs!(home, kind)
            expect_raises(Burl::Import::OutsideId) { engine.sync(url, gate.code, top.stable_id) }.message.should eq(OID_SENTENCE)
            {engine.db.merkle.root_hash, oid_titles(engine.db)}.should eq(before)
          ensure
            engine.close
          end
          second = File.join(app, "second.burl")
          said = expect_raises(Burl::Serve::Client::Corrupt) { Burl::PhoneEngine.pull_first(url, gate.code, top.stable_id, second) }
          said.message.should eq(OID_SENTENCE)
          File.exists?(second).should be_false
        end
      end
    end
  end
end

describe "an id of another shape, sent as objects or synced again" do
  it "is not taken from a send by objects as a note's parent" do
    oid_pair(nil) do |home, theirs|
      oid_parent!(theirs, OID_ODD)
      before = oid_state(home)
      oid_served(home) do |url, gate, _|
        answer = oid_objects_upload(url, gate, home, theirs)
        answer.status_code.should eq(409)
        answer.body.strip.should eq(OID_SENTENCE)
      end
      oid_state(home).should eq(before)
    end
  end

  OID_KINDS.each do |kind|
    it "stops a phone's sync until the note is mended as the sentence says (#{kind})" do
      with_test_db do |home|
        notes = Burl::Notes.new(home.db)
        top = notes.create(nil, "Top", body: "top")
        home.save
        oid_served(home) do |url, gate, app|
          path = File.join(app, "phone.burl")
          Burl::PhoneEngine.pull_first(url, gate.code, top.stable_id, path)
          engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
          begin
            oid_theirs!(home, kind)
            expect_raises(Burl::Import::OutsideId) { engine.sync(url, gate.code, top.stable_id) }
            old = notes.all.find! { |n| n.title == "Theirs" }
            notes.create(top.id, "Mended", body: old.body)
            Burl::Deleted.trash!(notes, old.id)
            Burl::Deleted.empty!(notes).should eq(1)
            home.save
            engine.sync(url, gate.code, top.stable_id).forked.should_not be_nil
            oid_titles(engine.db).sort!.should eq(["Mended", "Top"])
            engine.db.db.query_one("SELECT body FROM notes WHERE title = 'Mended'", as: String).should eq("one\ntwo")
            engine.db.merkle.consistent?.should be_true
          ensure
            engine.close
          end
        end
      end
    end
  end
end

describe "the same notebook with burl's own ids" do
  it "comes in by a merge, a send, an upload, a pull and a fetch" do
    oid_pair(nil) do |home, theirs|
      home.import_from!(theirs.path).conflict_count.should eq(0)
      oid_titles(home).should contain("Theirs")
    end
    oid_pair(nil) do |home, theirs|
      oid_served(home) do |url, gate, _|
        Burl::Serve::Client.send_up(url, gate.code, theirs, home.merkle.roots.map(&.hash).uniq!).should_not be_nil
      end
      oid_titles(home).should contain("Theirs")
    end
    oid_pair(nil) do |home, theirs|
      oid_served(home) { |url, gate, _| oid_browser_upload(url, gate, theirs.path).status_code.should eq(200) }
      oid_titles(home).should contain("Theirs")
    end
    oid_pair(nil) do |home, theirs|
      oid_served(theirs) do |url, gate, app|
        pulled, fetched = File.join(app, "pulled.burl"), File.join(app, "fetched.burl")
        oid_cli(["pull", home.path, url, pulled, "--code=#{gate.code}"]).should eq({0, ""})
        Burl::Serve::Client.fetch(url, gate.code, fetched)
        {pulled, fetched}.each { |path| File.exists?(path).should be_true }
      end
    end
  end

  it "comes in by a phone's sync" do
    with_test_db do |home|
      top = Burl::Notes.new(home.db).create(nil, "Top", body: "top")
      home.save
      oid_served(home) do |url, gate, app|
        path = File.join(app, "phone.burl")
        Burl::PhoneEngine.pull_first(url, gate.code, top.stable_id, path)
        engine = Burl::PhoneEngine.open(path, "SM-S921U", app)
        begin
          oid_theirs!(home, nil)
          engine.sync(url, gate.code, top.stable_id)
          oid_titles(engine.db).should contain("Theirs")
        ensure
          engine.close
        end
      end
    end
  end
end

describe "burl_note_restore's ids" do
  it "takes back 32 hex characters, and nothing of a payload with another shape" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db)
      payload = ->(note : String, line : String) do
        JSON.parse({notes:  [{id: 900, title: "Back", body: "one", stable_id: note}],
                    blocks: [{note_id: 900, ordinal: "V", text: "one", stable_id: line}]}.to_json)
      end
      own = Burl::Notes.new_stable_id
      { {OID_ODD, "b" * 32}, {own, OID_ODD}, {own, ""} }.each do |(note, line)|
        said = expect_raises(Burl::MCP::Tools::ToolFailure) { tools.call("burl_note_restore", payload.call(note, line)) }
        said.message.should eq("stable_id must be 32 lowercase hex characters, as burl gave it. Nothing was restored.")
        notes.all.should be_empty
      end
      tools.call("burl_note_restore", payload.call(own, "b" * 32))
      notes.all.map(&.stable_id).should eq([own])
      notes.blocks.of(notes.all.first.id).map(&.stable_id).should eq(["b" * 32])
    end
  end
end

describe "a notebook that already holds an id of another shape" do
  it "opens, reads and saves, and its page escapes the note's id" do
    with_test_db do |db|
      Burl::Notes.new(db.db).create(nil, "Top", body: "top")
      oid_theirs!(db, "note", odd: %(a"b<c>&'d))
      again = Burl::Database.open(db.path)
      begin
        notes = Burl::Notes.new(again.db)
        note = notes.all.find! { |n| n.title == "Theirs" }
        notes.append_body(note.id, "three")
        again.save
        notes.find(note.id).not_nil!.body.should contain("three")
        with_scratch_path(".html-export") do |directory|
          again.export_html(directory)
          page = File.read(File.join(directory, "notes", Burl::HtmlExport.filename_for(note)))
          page.should contain(%(<article class="burl-note" data-note-id="a&quot;b&lt;c&gt;&amp;&#39;d" data-format="markdown">))
        end
      ensure
        again.close
      end
    end
  end
end
