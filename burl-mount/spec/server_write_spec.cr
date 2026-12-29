require "./spec_helper"
require "../src/burl_mount/server"

private alias Mount = Burl::Mount
private alias Wire = Burl::Mount::Wire
private alias Saver = Burl::Mount::Saver

private ROOT     =      1_u64
private WRONLY   =      1_u32
private RDWR     =      2_u32
private TRUNCATE = 0o1000_u32
private APPEND   = 0o2000_u32

private VIM   = 100_u32
private SHELL = 200_u32
private CAT   = 300_u32

# A server that takes saves, with the saver a spec's own.
private class Mounted
  getter saves = [] of Saver::Save
  getter reads = [] of {UInt32, String, String, String}
  getter refused = [] of {String, String, Saver::Reason?}
  getter said = [] of String
  getter server : Mount::Server
  property rows : Array(Mount::NoteRow)
  property refuse : Saver::Reason? = nil
  property during : Proc(Nil)? = nil
  property shut = false
  property kept = [] of Burl::Mount::NotSaved::Text
  getter opened = [] of {String, String}
  property answer = Saver::Result.new(Saver::Outcome::Saved)
  @unique = 0_u64

  def initialize(@rows = [row("one\n")])
    hooks = Mount::Draft::Hooks.new(
      who: ->(tid : UInt32) do
        Mount::ReadLog::Caller.new(tid, tid.to_u64 * 10, tid == 0 ? "" : "p#{tid}")
      end,
      save: ->(save : Saver::Save) do
        @refuse.try { |reason| raise Saver::Refusal.new(reason) }
        @during.try(&.call)
        @saves << save
        @answer
      end,
      read: ->(c : Mount::ReadLog::Caller, id : String, version : String, content : Bytes) do
        @reads << {c.pid, id, version, String.new(content)}
        nil
      end,
      refused: ->(id : String, bytes : Bytes, reason : Saver::Reason?) do
        @refused << {id, String.new(bytes), reason}
        nil
      end,
      said: ->(s : String) { @said << s; nil },
      shut: ->(_id : String) { @shut },
      kept: -> { @kept })
    @server = Mount::Server.new(-> { Mount::Tree.new(@rows) }, 1000_u32, 100_u32,
      ->(o : Mount::Server::Opened) { @opened << {o.stable_id, o.version}; nil }, writing: hooks)
  end

  def call(opcode : UInt32, node : UInt64, body : Bytes, pid = VIM) : {Int32, Bytes}
    head = Wire::InHeader.new
    head.len = (sizeof(Wire::InHeader) + body.size).to_u32
    head.opcode = opcode
    head.unique = (@unique += 1)
    head.nodeid = node
    head.pid = pid
    msg = Bytes.new(head.len)
    msg.copy_from(pointerof(head).as(UInt8*), sizeof(Wire::InHeader))
    body.copy_to(msg[sizeof(Wire::InHeader)..])
    reply = server.handle(msg).not_nil!
    error = IO::ByteFormat::SystemEndian.decode(Int32, reply[4, 4])
    {-error, reply[sizeof(Wire::OutHeader)..]}
  end

  def node : UInt64
    body = call(Mount::Op::LOOKUP, ROOT, "A.note.md\0".to_slice)[1]
    body.to_unsafe.as(Wire::EntryOut*).value.nodeid
  end

  def open(flags : UInt32, pid = VIM, at : UInt64 = node) : {Int32, UInt64, UInt32}
    ask = Wire::OpenIn.new
    ask.flags = flags
    error, body = call(Mount::Op::OPEN, at, bytes(ask), pid)
    return {error, 0_u64, 0_u32} unless error == 0
    out = body.to_unsafe.as(Wire::OpenOut*).value
    {0, out.fh, out.open_flags}
  end

  def write(handle : UInt64, text : String, offset = 0, pid = VIM) : {Int32, UInt32}
    ask = Wire::WriteIn.new
    ask.fh = handle
    ask.offset = offset.to_u64
    ask.size = text.bytesize.to_u32
    body = Bytes.new(sizeof(Wire::WriteIn) + text.bytesize)
    bytes(ask).copy_to(body)
    text.to_slice.copy_to(body[sizeof(Wire::WriteIn)..])
    error, reply = call(Mount::Op::WRITE, 0_u64, body, pid)
    {error, error == 0 ? reply.to_unsafe.as(Wire::WriteOut*).value.size : 0_u32}
  end

  def truncate(handle : UInt64, size = 0, at : UInt64 = 0_u64) : Int32
    ask = Wire::SetattrIn.new
    ask.valid = Mount::FATTR_SIZE | (handle == 0 ? 0_u32 : Mount::FATTR_FH)
    ask.fh = handle
    ask.size = size.to_u64
    call(Mount::Op::SETATTR, at, bytes(ask))[0]
  end

  def size(node : UInt64, handle : UInt64 = 0_u64) : UInt64
    ask = Wire::GetattrIn.new
    ask.getattr_flags = handle == 0 ? 0_u32 : Mount::GETATTR_FH
    ask.fh = handle
    body = call(Mount::Op::GETATTR, node, bytes(ask))[1]
    body.to_unsafe.as(Wire::AttrOut*).value.attr.size
  end

  def read(handle : UInt64) : String
    ask = Wire::ReadIn.new
    ask.fh = handle
    ask.size = 4096_u32
    String.new(call(Mount::Op::READ, 0_u64, bytes(ask))[1])
  end

  def flush(handle : UInt64, pid = VIM) : Int32
    ask = Wire::FlushIn.new
    ask.fh = handle
    call(Mount::Op::FLUSH, 0_u64, bytes(ask), pid)[0]
  end

  def fsync(handle : UInt64) : Int32
    ask = Wire::FsyncIn.new
    ask.fh = handle
    call(Mount::Op::FSYNC, 0_u64, bytes(ask))[0]
  end

  def release(handle : UInt64) : Int32
    ask = Wire::ReleaseIn.new
    ask.fh = handle
    call(Mount::Op::RELEASE, 0_u64, bytes(ask), 0_u32)[0]
  end

  def saved : Array(String)
    saves.map { |s| String.new(s.bytes) }
  end

  def create(name : String, pid = VIM, parent = ROOT) : {Int32, UInt64, UInt64}
    ask = Wire::CreateIn.new
    ask.flags = WRONLY
    ask.mode = 0o100600_u32
    error, body = call(Mount::Op::CREATE, parent, named(bytes(ask), name), pid)
    return {error, 0_u64, 0_u64} unless error == 0
    entry = body.to_unsafe.as(Wire::EntryOut*).value
    out = (body.to_unsafe + sizeof(Wire::EntryOut)).as(Wire::OpenOut*).value
    {0, entry.nodeid, out.fh}
  end

  # A temp file of `text`, written and closed by `pid`.
  def temp(name : String, text : String, pid = VIM) : UInt64
    error, node, handle = create(name, pid)
    raise "not created: #{Errno.new(error)}" unless error == 0
    write(handle, text, pid: pid)
    release(handle)
    node
  end

  def child(parent : UInt64, name : String) : {Int32, UInt64}
    error, body = call(Mount::Op::LOOKUP, parent, named(Bytes.empty, name))
    return {error, 0_u64} unless error == 0
    {0, body.to_unsafe.as(Wire::EntryOut*).value.nodeid}
  end

  def names(node : UInt64) : Array(String)
    handle = call(Mount::Op::OPENDIR, node, Bytes.new(8))[1].to_unsafe.as(Wire::OpenOut*).value.fh
    ask = Wire::ReadIn.new
    ask.fh = handle
    ask.size = 4096_u32
    body = call(Mount::Op::READDIR, node, bytes(ask))[1]
    names = [] of String
    at = 0
    while at < body.size
      length = (body.to_unsafe + at).as(Wire::Dirent*).value.namelen.to_i
      names << String.new(body[at + sizeof(Wire::Dirent), length])
      at += sizeof(Wire::Dirent) + (length + 7) // 8 * 8
    end
    names - [".", ".."]
  end

  def find(name : String) : Int32
    call(Mount::Op::LOOKUP, ROOT, named(Bytes.empty, name))[0]
  end

  def rename(from : String, to : String, pid = VIM) : Int32
    ask = Wire::RenameIn.new
    ask.newdir = ROOT
    body = named(named(bytes(ask), from), to)
    call(Mount::Op::RENAME, ROOT, body, pid)[0]
  end

  def remove(name : String, op = Mount::Op::UNLINK) : Int32
    call(op, ROOT, named(Bytes.empty, name))[0]
  end

  def mode(node : UInt64) : UInt32
    ask = Wire::GetattrIn.new
    body = call(Mount::Op::GETATTR, node, bytes(ask))[1]
    body.to_unsafe.as(Wire::AttrOut*).value.attr.mode
  end

  private def named(head : Bytes, name : String) : Bytes
    body = Bytes.new(head.size + name.bytesize + 1)
    head.copy_to(body)
    name.to_slice.copy_to(body[head.size..])
    body
  end

  private def bytes(value : T) : Bytes forall T
    msg = Bytes.new(sizeof(T))
    msg.copy_from(pointerof(value).as(UInt8*), sizeof(T))
    msg
  end
end

private def row(body : String, version = "v1")
  Mount::NoteRow.new(1_i64, nil, "s1", "A", "markdown", nil, Time.utc(2026, 1, 2), version, body)
end

private def owner(pid : UInt32)
  Burl::Mount::Given::Owner.new(pid, pid.to_u64 * 10)
end

describe "Burl::Mount::Server taking saves" do
  it "saves what an emptied file was given, at the flush of the program that opened it" do
    m = Mounted.new
    error, handle, flags = m.open(WRONLY | TRUNCATE)
    error.should eq 0
    flags.should eq Mount::OPEN_DIRECT_IO
    m.write(handle, "tea\n").should eq({0, 4})
    m.flush(handle).should eq 0
    m.saved.should eq ["tea\n"]
    save = m.saves.first
    {save.note, save.at_open, save.program}.should eq({"s1", nil, "p100"})
    save.opener.should eq owner(VIM)
    save.writers.should eq [owner(VIM)]
    m.release(handle)
    m.saves.size.should eq 1
  end

  it "starts from the text and version at open, and appends at the end" do
    m = Mounted.new
    handle = m.open(WRONLY | APPEND)[1]
    m.write(handle, "two\n", offset: 0)
    m.release(handle)
    m.saved.should eq ["one\ntwo\n"]
    m.saves.first.at_open.should eq "v1"
  end

  it "does not save at a flush with nothing written, or at another program's" do
    m = Mounted.new
    handle = m.open(WRONLY | TRUNCATE, SHELL)[1]
    m.flush(handle, SHELL)
    m.write(handle, "from cat\n", pid: CAT)
    m.flush(handle, CAT)
    m.saves.should be_empty
    m.release(handle)
    m.saved.should eq ["from cat\n"]
    save = m.saves.first
    save.opener.should eq owner(SHELL)
    save.writers.should eq [owner(CAT)]
    save.program.should eq "p300"
  end

  it "saves at fsync, once, and again only after more is written" do
    m = Mounted.new
    handle = m.open(RDWR)[1]
    m.write(handle, "two\n")
    m.fsync(handle).should eq 0
    m.flush(handle)
    m.saved.should eq ["two\n"]
    m.write(handle, "six\n")
    m.release(handle)
    m.saved.should eq ["two\n", "six\n"]
    m.saves.last.at_open.should be_nil
  end

  it "takes a truncate to nothing as an emptied file, and answers the size being written" do
    m = Mounted.new
    node = m.node
    handle = m.open(RDWR, at: node)[1]
    m.truncate(handle).should eq 0
    m.size(node, handle).should eq 0
    m.write(handle, "abc\n")
    m.size(node, handle).should eq 4
    m.read(handle).should eq "abc\n"
    m.release(handle)
    m.saved.should eq ["abc\n"]
    m.saves.first.at_open.should be_nil
  end

  it "does not change a size asked for without a file open for writing" do
    m = Mounted.new
    m.truncate(0_u64, at: m.node).should eq Errno::EPERM.value
    m.saves.should be_empty
  end

  it "answers a refused save at fsync, keeps its bytes and does not try again unasked" do
    m = Mounted.new
    handle = m.open(WRONLY | TRUNCATE)[1]
    m.write(handle, "tea\n")
    m.refuse = Saver::Reason::Busy
    m.fsync(handle).should eq Errno::EBUSY.value
    m.refused.should eq [{"s1", "tea\n", Saver::Reason::Busy}]
    m.refuse = nil
    m.flush(handle).should eq 0
    m.release(handle)
    m.saves.should be_empty
    m.refused.size.should eq 1
  end

  it "never saves a part of a file that went over the limit" do
    m = Mounted.new
    handle = m.open(WRONLY | TRUNCATE)[1]
    m.write(handle, "start\n")
    m.write(handle, "x", offset: Saver::LIMIT)[0].should eq Errno::EFBIG.value
    m.flush(handle).should eq Errno::EFBIG.value
    m.release(handle)
    m.saves.should be_empty
    m.refused.should eq [{"s1", "start\n", Saver::Reason::TooLarge}]
  end

  it "does not know the writer of a write that names no process" do
    m = Mounted.new
    handle = m.open(WRONLY | TRUNCATE)[1]
    m.write(handle, "tea\n", pid: 0_u32)
    m.release(handle)
    m.saves.first.writers.should eq [nil]
  end

  it "records what was read at an open that can read, and only there" do
    m = Mounted.new
    m.open(0_u32)
    m.open(RDWR)
    m.open(WRONLY)
    m.open(RDWR | TRUNCATE)
    m.reads.should eq [{VIM, "s1", "v1", "one\n"}, {VIM, "s1", "v1", "one\n"}]
  end

  it "refuses a writing open of a note over the limit, unless it empties it" do
    m = Mounted.new([row("a" * (Saver::LIMIT + 1))])
    m.open(RDWR)[0].should eq Errno::EFBIG.value
    m.reads.should be_empty
    m.open(WRONLY | TRUNCATE)[0].should eq 0
    Mounted.new([row("a" * Saver::LIMIT)]).open(RDWR)[0].should eq 0
  end

  it "says that an empty file changes nothing, written blank or only emptied" do
    said = "note s1: an empty file changes nothing; the note keeps its text"
    m = Mounted.new
    m.release(m.open(WRONLY | TRUNCATE)[1])
    m.saves.should be_empty
    m.said.should eq [said]

    blank = Mounted.new
    blank.answer = Saver::Result.new(Saver::Outcome::Unchanged, emptied: true)
    handle = blank.open(WRONLY | TRUNCATE)[1]
    blank.write(handle, "\n")
    blank.release(handle)
    blank.said.should eq [said]
  end

  it "refuses a writing open of a read-only note, and still reads it" do
    m = Mounted.new
    m.shut = true
    m.open(WRONLY)[0].should eq Errno::EROFS.value
    m.open(WRONLY | TRUNCATE)[0].should eq Errno::EROFS.value
    m.open(0_u32)[0].should eq 0
  end

  it "keeps the text of a save that was under way when the mount ended" do
    m = Mounted.new
    m.during = -> { m.server.abandon }
    handle = m.open(WRONLY | TRUNCATE)[1]
    m.write(handle, "tea\n")
    m.fsync(handle)
    m.refused.should eq [{"s1", "tea\n", nil}]
  end

  it "gives a node opened for writing to no later lookup" do
    m = Mounted.new
    first = m.node
    m.node.should eq first
    m.open(WRONLY, at: first)
    second = m.node
    second.should_not eq first
    ask = Wire::ForgetIn.new
    ask.nlookup = 2_u64
    body = Bytes.new(sizeof(Wire::ForgetIn))
    body.copy_from(pointerof(ask).as(UInt8*), sizeof(Wire::ForgetIn))
    head = Wire::InHeader.new
    head.len = (sizeof(Wire::InHeader) + body.size).to_u32
    head.opcode = Mount::Op::FORGET
    head.nodeid = first
    msg = Bytes.new(head.len)
    msg.copy_from(pointerof(head).as(UInt8*), sizeof(Wire::InHeader))
    body.copy_to(msg[sizeof(Wire::InHeader)..])
    m.server.handle(msg)
    m.node.should eq second
  end

  it "says once that a save waits for a newer burl, and when its ticks were not kept" do
    m = Mounted.new
    m.answer = Saver::Result.new(Saver::Outcome::Kept, ticks_dropped: 1)
    handle = m.open(WRONLY | TRUNCATE)[1]
    m.write(handle, "tea\n")
    m.fsync(handle).should eq 0
    m.release(handle)
    m.said.should eq [
      "note s1: the save is kept until a newer burl opens the notebook",
      "note s1: ticks in the file were not kept",
    ]
  end

  it "says when an option was added to an answered question" do
    m = Mounted.new
    m.answer = Saver::Result.new(Saver::Outcome::Saved, options_added: 1)
    handle = m.open(WRONLY | TRUNCATE)[1]
    m.write(handle, "tea\n")
    m.release(handle)
    m.said.should eq ["note s1: an option was added to an answered question"]
  end

  it "keeps the bytes of a file still unsaved when the mount ends" do
    m = Mounted.new
    handle = m.open(WRONLY | TRUNCATE)[1]
    m.write(handle, "half")
    m.server.abandon
    m.refused.should eq [{"s1", "half", nil}]
    m.saves.should be_empty
  end
end

describe "Burl::Mount::Server and the files an editor makes" do
  it "takes the names editors make beside a note, and no other" do
    m = Mounted.new
    {".A.note.md.swp", ".A.note.md.swx", "A.note.md~", "sedAb12Cd", ".goutputstream-AB12CD"}.each do |name|
      {name, m.create(name)[0]}.should eq({name, 0})
    end
    {"4913", "B.note.md", ".B.note.md.swp", "B.note.md~", "CLAUDE.md", ".envrc", "sed",
     "sedAb12Cd.sh", ".goutputstream-ab"}.each do |name|
      {name, m.create(name)[0]}.should eq({name, Errno::EPERM.value})
    end
    m.create("A.note.md")[0].should eq Errno::EEXIST.value
  end

  it "holds what is written to one, and records nothing as read" do
    m = Mounted.new
    _, node, handle = m.create("A.note.md~")
    m.write(handle, "tea\n")
    m.size(node).should eq 4
    again = m.open(RDWR, at: node)[1]
    m.read(again).should eq "tea\n"
    m.reads.should be_empty
    m.saves.should be_empty
    m.remove("A.note.md~").should eq 0
    m.find("A.note.md~").should eq Errno::ENOENT.value
    m.read(again).should eq "tea\n"
  end

  it "saves the note when a temp file is renamed over it" do
    m = Mounted.new
    m.temp("sedAb12Cd", "two\n")
    m.saves.should be_empty
    m.rename("sedAb12Cd", "A.note.md").should eq 0
    m.saved.should eq ["two\n"]
    save = m.saves.first
    save.note.should eq "s1"
    save.at_open.should be_nil
    save.opener.should eq owner(VIM)
    save.writers.should eq [owner(VIM)]
    m.find("sedAb12Cd").should eq Errno::ENOENT.value
  end

  it "leaves the temp file when the save is refused, and tells the program" do
    m = Mounted.new
    m.temp("sedAb12Cd", "two\n")
    m.refuse = Saver::Reason::Busy
    m.rename("sedAb12Cd", "A.note.md").should eq Errno::EBUSY.value
    m.refused.should eq [{"s1", "two\n", Saver::Reason::Busy}]
    m.find("sedAb12Cd").should eq 0
  end

  it "refuses every other rename and removal, and new folders and links" do
    m = Mounted.new
    m.temp("sedAb12Cd", "two\n")
    m.rename("A.note.md", "A.note.md~").should eq Errno::EPERM.value
    m.rename("sedAb12Cd", "B.note.md").should eq Errno::EPERM.value
    m.rename("sedAb12Cd", "A.note.md~").should eq Errno::EPERM.value
    m.remove("A.note.md").should eq Errno::EPERM.value
    {Mount::Op::MKDIR, Mount::Op::MKNOD, Mount::Op::RMDIR, Mount::Op::SYMLINK, Mount::Op::LINK}.each do |op|
      m.remove("x", op).should eq Errno::EPERM.value
    end
    m.saves.should be_empty
  end

  it "says no space past a file's limit, the files' limit together and their number" do
    m = Mounted.new
    _, _, handle = m.create("sedAb12Cd")
    m.write(handle, "x", offset: Saver::LIMIT)[0].should eq Errno::ENOSPC.value
    m.rename("sedAb12Cd", "A.note.md").should eq Errno::EFBIG.value
    m.remove("sedAb12Cd")
    m.release(handle)

    full = Mounted.new
    handles = (0...5).map { |i| full.create("sedAb12C#{i}")[2] }
    handles.first(4).each { |h| full.write(h, "x", offset: Saver::LIMIT - 1)[0].should eq 0 }
    full.write(handles[4], "x")[0].should eq Errno::ENOSPC.value
    full.rename("sedAb12C4", "A.note.md").should eq Errno::EFBIG.value
    full.saves.should be_empty

    many = Mounted.new
    32.times { |i| many.create("sedAb1%03d" % i)[0].should eq 0 }
    many.create("sedAb1999")[0].should eq Errno::ENOSPC.value
  end

  it "shows folders that can be written in, so the calls reach it" do
    m = Mounted.new
    m.mode(ROOT).should eq 0o040700
  end
end

describe "Burl::Mount::Server and the texts nothing took" do
  stamp = Time.utc(2026, 1, 2, 3, 4, 5)
  file = "A 2026-01-02T030405Z.txt"
  text = ->(note : String, body : String) do
    Burl::Mount::NotSaved::Text.new(note, stamp, body.bytesize, nil, body.to_slice)
  end

  it "shows their folder only while there is one, under the note's title" do
    m = Mounted.new
    m.names(ROOT).should eq ["A.note.md"]
    m.child(ROOT, "_not-saved")[0].should eq Errno::ENOENT.value
    m.kept = [text.call("s1", "lost\n"), text.call("s1", "more\n"), text.call("gone", "old\n")]
    m.names(ROOT).should eq ["_not-saved", "A.note.md"]
    _, folder = m.child(ROOT, "_not-saved")
    m.mode(folder).should eq 0o040500
    m.names(folder).should eq [file, "A 2026-01-02T030405Z 2.txt", "gone 2026-01-02T030405Z.txt"]
  end

  it "lists a text under the number its lookup answers" do
    m = Mounted.new
    m.kept = [text.call("s1", "lost\n")]
    _, folder = m.child(ROOT, "_not-saved")
    body = m.call(Mount::Op::LOOKUP, folder, "#{file}\0".to_slice)[1]
    looked = body.to_unsafe.as(Wire::EntryOut*).value.attr.ino
    handle = m.call(Mount::Op::OPENDIR, folder, Bytes.new(8))[1].to_unsafe.as(Wire::OpenOut*).value.fh
    ask = Wire::ReadIn.new
    ask.fh = handle
    ask.size = 4096_u32
    ask.offset = 2_u64
    listed = m.call(Mount::Op::READDIR, folder,
      Bytes.new(pointerof(ask).as(UInt8*), sizeof(Wire::ReadIn)))[1]
    listed.to_unsafe.as(Wire::Dirent*).value.ino.should eq looked
  end

  it "lets one be read and logs it as no version, and changes nothing there" do
    m = Mounted.new
    m.kept = [text.call("s1", "lost\n")]
    _, folder = m.child(ROOT, "_not-saved")
    _, node = m.child(folder, file)
    m.mode(node).should eq 0o100400
    m.open(WRONLY, at: node)[0].should eq Errno::EROFS.value
    handle = m.open(0_u32, at: node)[1]
    m.read(handle).should eq "lost\n"
    m.opened.should eq [{"s1", "not-saved"}]
    m.reads.should be_empty
    m.create("sedAb12Cd", parent: folder)[0].should eq Errno::EPERM.value
    m.call(Mount::Op::UNLINK, folder, "#{file}\0".to_slice)[0].should eq Errno::EPERM.value
  end
end

describe "Burl::Mount::Server and who reads an editor's file" do
  it "logs an open by another program, under the note beside it, and not the editor's own" do
    m = Mounted.new
    _, node, handle = m.create("A.note.md~")
    m.write(handle, "one\n")
    m.release(handle)
    m.release(m.open(0_u32, at: node)[1])
    m.opened.should be_empty
    m.open(0_u32, pid: CAT, at: node)[0].should eq 0
    m.opened.should eq [{"s1", "temp"}]

    copy = m.temp("sedAb12Cd", "two\n")
    m.open(0_u32, pid: CAT, at: copy)
    m.opened.last.should eq({"", "temp"})
  end

  it "says that a new copy not yet renamed is gone when the mount ends" do
    m = Mounted.new
    m.temp("A.note.md~", "one\n")
    m.server.abandon
    m.said.should be_empty
    m.temp("sedAb12Cd", "two\n")
    m.server.abandon
    m.said.should eq ["an editor's new copy was not renamed over its note, and is gone"]
    m.refused.should be_empty
  end
end
