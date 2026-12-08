require "./spec_helper"
require "../src/burl/mcp"

# Plan 284's two burl-mcp write bugs: an answer that says a write failed
# when it landed (BUG MCPDEADCWD), and a write into a file another
# process upgraded past this build while it was open (BUG
# MCPFORMATCHECK).

private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

# One `tools/call` through the protocol, which is where a raise becomes
# an `isError` answer. Calling `Tools#call` directly would let the raise
# through, and the bug is what the client was told.
private def call(tools : Burl::MCP::Tools, name : String, arguments : String) : JSON::Any
  line = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
         %("params":{"name":#{name.to_json},"arguments":#{arguments}}})
  JSON.parse(Burl::MCP::Protocol.new(tools).handle_line(line).not_nil!)["result"]
end

private def answer_text(result : JSON::Any) : String
  result["content"][0]["text"].as_s
end

private def titled(notes : Burl::Notes, title : String) : Int32
  notes.all.count { |note| note.title == title }
end

# The working directory moved into a fresh directory that is then
# deleted, so `Dir.current` raises for as long as the block runs, and
# put back afterwards. The directory is process-wide; nothing else in
# this file runs while it is gone.
private def in_deleted_cwd(&)
  dir = File.join(Dir.tempdir, "burl-spec-deadcwd-#{Random.rand(UInt32)}")
  Dir.mkdir_p(dir)
  previous = Dir.current
  Dir.cd(dir)
  begin
    Dir.delete(dir)
    # The setup, checked: without this, a box where the delete failed
    # would pass every example below for the wrong reason.
    expect_raises(File::NotFoundError) { Dir.current }
    yield
  ensure
    Dir.cd(previous)
  end
end

# A second connection on the notebook's file, outside this `Database`
# and its pool, standing in for the newer burl in another process. What
# matters to the guard is that the change is committed to the file by a
# connection this pool does not own, which this is.
# A remark on a fresh note's first line, as burl_annotation_add's
# arguments: the probe write for the format-change examples.
private def mwg_remark_args(notes : Burl::Notes) : String
  note = notes.create(nil, "Anchor", body: "a line")
  %({"id":#{note.id},"line_stable_id":#{notes.blocks.of(note.id).first.stable_id.to_json},"text":"after"})
end

private def mwg_remarks(db : Burl::Database) : Int64
  db.db.scalar("SELECT COUNT(*) FROM annotations WHERE text = 'after'").as(Int64)
end

private def from_another_writer(db : Burl::Database, &)
  DB.open("sqlite3://#{URI.encode_path(db.path)}") { |other| yield other }
end

describe "BUG MCPDEADCWD: a write's answer after the working directory is deleted" do
  # **Tracing has to be recording, or this example is blind.** The raise
  # came from `Trace::Db.identify` hashing the notebook's path for the
  # `burl.db.save` span, and a span that is not recording never asks.
  # With tracing off the bug does not happen, which is the control
  # below.
  it "answers success, and the write lands once, while tracing records" do
    with_tools do |tools, notes|
      spans = [] of Burl::OTel::Span
      tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { spans << span; nil })

      result = in_deleted_cwd do
        Burl::Trace.with_tracer(tracer) do
          call(tools, "burl_note_create", %({"title":"after the cwd went"}))
        end
      end

      # The text first, so a failure here says which raise it was.
      answer_text(result).should_not contain("current directory")
      result["isError"].as_bool.should be_false
      JSON.parse(answer_text(result))["title"].should eq("after the cwd went")
      titled(notes, "after the cwd went").should eq(1)
      # And the save the answer waits on ran under a recording span,
      # which is the path the raise came from.
      spans.map(&.name).should contain("burl.db.save")
    end
  end

  it "answers success with tracing off, before the fix and after it" do
    with_tools do |tools, notes|
      result = in_deleted_cwd do
        call(tools, "burl_note_create", %({"title":"untraced"}))
      end

      result["isError"].as_bool.should be_false
      titled(notes, "untraced").should eq(1)
    end
  end

  it "expands an absolute path exactly as File.expand_path does, without a cwd" do
    ["/a/b", "/a/b/", "//a//b", "/a/./b/../c", "/"].each do |path|
      Burl::Database.expand_path(path).should eq(File.expand_path(path))
    end
    in_deleted_cwd do
      Burl::Database.expand_path("/a/b/../c").should eq("/a/c")
      # A relative path still needs the directory it is relative to.
      expect_raises(File::NotFoundError) { Burl::Database.expand_path("notes.burl") }
    end
  end
end

describe "BUG MCPFORMATCHECK: a write after another process changes the file's format" do
  # The probe is a remark, which the write log never keeps: a note
  # create or a save on such a file is kept and answered as kept
  # instead (ADR-0070, WLOG-3 and WLOG-6), and this is about the refusal.
  #
  # The incident's own shape. v1.70.0's migration to v32 added six
  # tables; a 1.69.1 server that had the file open kept writing. A
  # table this build has never heard of, added from outside, is that
  # migration as seen from the older build, and `user_version` is left
  # alone so that only the schema-cookie arm can be the one refusing.
  it "refuses a write after another process adds a table this build does not know" do
    with_tools do |tools, notes, db|
      call(tools, "burl_note_create", %({"title":"before"}))["isError"].as_bool.should be_false
      remark = mwg_remark_args(notes)

      from_another_writer(db) do |other|
        other.exec "CREATE TABLE from_a_newer_burl (id INTEGER PRIMARY KEY)"
      end

      result = call(tools, "burl_annotation_add", remark)
      result["isError"].as_bool.should be_true
      answer_text(result).should contain("table from_a_newer_burl")
      mwg_remarks(db).should eq(0)
      # And it stays refused, rather than letting the second try through.
      call(tools, "burl_annotation_add", remark)["isError"].as_bool.should be_true
      mwg_remarks(db).should eq(0)
    end
  end

  it "refuses a write after another process stamps a newer format, and names it" do
    with_tools do |tools, notes, db|
      remark = mwg_remark_args(notes)
      newer = Burl::Migrate::CURRENT_VERSION + 1
      from_another_writer(db) do |other|
        other.exec "PRAGMA user_version = #{newer}"
      end

      result = call(tools, "burl_annotation_add", remark)
      result["isError"].as_bool.should be_true
      answer_text(result).should contain("format v#{newer}")
      answer_text(result).should contain("up to v#{Burl::Migrate::CURRENT_VERSION}")
      mwg_remarks(db).should eq(0)
    end
  end

  # Both at once, as a real migration does it: the version arm answers
  # first, because "your burl is old" is the useful sentence.
  it "names the format when the change is a whole migration" do
    with_tools do |tools, notes, db|
      remark = mwg_remark_args(notes)
      newer = Burl::Migrate::CURRENT_VERSION + 1
      from_another_writer(db) do |other|
        other.exec "CREATE TABLE from_a_newer_burl (id INTEGER PRIMARY KEY)"
        other.exec "PRAGMA user_version = #{newer}"
      end

      expect_raises(Burl::NewerFormatRefused, /format v#{newer}/) do
        tools.call("burl_annotation_add", JSON.parse(remark))
      end
      mwg_remarks(db).should eq(0)
    end
  end

  # The no-standing cases. Another writer's ordinary write moves neither
  # PRAGMA, and a known change is remembered rather than refused.
  it "keeps writing after another process writes, or changes nothing this build cares about" do
    with_tools do |tools, notes, db|
      call(tools, "burl_note_create", %({"title":"zero"}))["isError"].as_bool.should be_false
      from_another_writer(db) do |other|
        other.exec "UPDATE notes SET title = 'renamed elsewhere' WHERE title = 'zero'"
      end
      call(tools, "burl_note_create", %({"title":"one"}))["isError"].as_bool.should be_false

      # A version this build knows moves only `user_version`; a table
      # made and dropped moves only the cookie, and the re-ask finds
      # nothing unknown. Writes go on after both.
      from_another_writer(db) do |other|
        other.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION - 1}"
      end
      call(tools, "burl_note_create", %({"title":"two"}))["isError"].as_bool.should be_false
      from_another_writer(db) do |other|
        other.exec "CREATE TABLE passing_through (id INTEGER)"
        other.exec "DROP TABLE passing_through"
      end
      call(tools, "burl_note_create", %({"title":"three"}))["isError"].as_bool.should be_false
      ["renamed elsewhere", "one", "two", "three"].each { |title| titled(notes, title).should eq(1) }
    end
  end

  # The open does not refuse a file that arrived stamped high and is
  # otherwise current (ADR-0025), so neither does a later write.
  it "keeps writing a file that was already stamped high when it was opened" do
    path = File.tempname("burl-spec", ".burl")
    Burl::Database.create(path).close
    DB.open("sqlite3://#{URI.encode_path(path)}") do |raw|
      raw.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 5}"
    end
    db = Burl::Database.open(path)
    begin
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db)
      call(tools, "burl_note_create", %({"title":"high"}))["isError"].as_bool.should be_false
      titled(notes, "high").should eq(1)
    ensure
      db.close
      File.delete(path) if File.exists?(path)
    end
  end
end
