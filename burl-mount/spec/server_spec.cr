require "./spec_helper"
require "../src/burl_mount/server"

private alias Mount = Burl::Mount
private alias Wire = Burl::Mount::Wire

# A server over rows a spec changes, driven as the kernel drives it.
private class Kernel
  getter opened = [] of Mount::Server::Opened
  getter errors = [] of String
  getter server : Mount::Server
  property rows : Array(Mount::NoteRow)
  @unique = 0_u64

  property? full = false

  def initialize(@rows, writing : Mount::Draft::Hooks? = nil)
    @server = Mount::Server.new(-> { Mount::Tree.new(@rows) }, 1000_u32, 100_u32,
      ->(o : Mount::Server::Opened) do
        raise IO::Error.new("no room") if full?
        @opened << o
        nil
      end,
      ->(s : String) { @errors << s; nil }, writing)
  end

  def request(opcode : UInt32, node : UInt64, body : Bytes, pid = 4242_u32) : Bytes
    head = Wire::InHeader.new
    head.len = (sizeof(Wire::InHeader) + body.size).to_u32
    head.opcode = opcode
    head.unique = (@unique += 1)
    head.nodeid = node
    head.pid = pid
    msg = Bytes.new(head.len)
    msg.copy_from(pointerof(head).as(UInt8*), sizeof(Wire::InHeader))
    body.copy_to(msg[sizeof(Wire::InHeader)..])
    msg
  end

  # The errno of the reply, 0 for none, and its body.
  def call(opcode : UInt32, node : UInt64, body : Bytes = Bytes.empty) : {Int32, Bytes}
    answer = server.handle(request(opcode, node, body)).not_nil!
    error = IO::ByteFormat::SystemEndian.decode(Int32, answer[4, 4])
    {-error, answer[sizeof(Wire::OutHeader)..]}
  end

  def lookup(parent : UInt64, name : String) : {Int32, UInt64, Wire::Attr}
    error, body = call(Mount::Op::LOOKUP, parent, "#{name}\0".to_slice)
    return {error, 0_u64, Wire::Attr.new} unless error == 0
    entry = body.to_unsafe.as(Wire::EntryOut*).value
    {0, entry.nodeid, entry.attr}
  end

  def open(node : UInt64, flags = 0_u32) : {Int32, UInt64}
    ask = Wire::OpenIn.new
    ask.flags = flags
    error, body = call(Mount::Op::OPEN, node, bytes(ask))
    {error, error == 0 ? body.to_unsafe.as(Wire::OpenOut*).value.fh : 0_u64}
  end

  def read(handle : UInt64, offset = 0_u64, size = 4096_u32) : String
    ask = Wire::ReadIn.new
    ask.fh = handle
    ask.offset = offset
    ask.size = size
    String.new(call(Mount::Op::READ, 0_u64, bytes(ask))[1])
  end

  def attr(node : UInt64) : Wire::Attr
    call(Mount::Op::GETATTR, node)[1].to_unsafe.as(Wire::AttrOut*).value.attr
  end

  # The names of a folder, read in replies of at most `size` bytes.
  def list(node : UInt64, size = 4096_u32) : Array(String)
    handle = call(Mount::Op::OPENDIR, node)[1].to_unsafe.as(Wire::OpenOut*).value.fh
    names = [] of String
    offset = 0_u64
    loop do
      ask = Wire::ReadIn.new
      ask.fh = handle
      ask.offset = offset
      ask.size = size
      body = call(Mount::Op::READDIR, node, bytes(ask))[1]
      break if body.empty?
      at = 0
      while at < body.size
        entry = (body.to_unsafe + at).as(Wire::Dirent*).value
        names << String.new(body[at + 24, entry.namelen])
        offset = entry.off
        at += 24 + (entry.namelen.to_i + 7) // 8 * 8
      end
    end
    names
  end

  def forget(node : UInt64, count = 1_u64) : Nil
    ask = Wire::ForgetIn.new
    ask.nlookup = count
    server.handle(request(Mount::Op::FORGET, node, bytes(ask))).should be_nil
  end

  def bytes(value : T) : Bytes forall T
    msg = Bytes.new(sizeof(T))
    msg.copy_from(pointerof(value).as(UInt8*), sizeof(T))
    msg
  end
end

private def row(id, title, body = "", parent = nil, version = "v1", format = "markdown")
  Mount::NoteRow.new(id.to_i64, parent.try(&.to_i64), "s#{id}", title, format,
    nil, Time.utc(2026, 1, 2), version, body)
end

private ROOT = 1_u64

describe Burl::Mount::Server do
  it "lists a folder, with a note's children in a folder of its name" do
    kernel = Kernel.new([row(1, "Top"), row(2, "Under", parent: 1), row(3, "Alone")])
    kernel.list(ROOT).should eq([".", "..", "Alone.note.md", "Top", "Top.note.md"])
    _, top, attr = kernel.lookup(ROOT, "Top")
    attr.mode.should eq(Mount::MODE_DIR)
    kernel.list(top).should eq([".", "..", "Under.note.md"])
  end

  it "hands out a long listing in parts, each name once" do
    rows = (1..50).map { |i| row(i, "note %02d" % i) }
    names = Kernel.new(rows).list(ROOT, 200_u32)
    names.size.should eq(52)
    names.uniq.size.should eq(52)
  end

  it "shows a file readable by its owner alone, with the note's size and date" do
    kernel = Kernel.new([row(7, "A", "hello\n")])
    _, _, attr = kernel.lookup(ROOT, "A.note.md")
    {attr.mode, attr.size, attr.ino, attr.uid, attr.nlink}.should eq({Mount::MODE_FILE, 6, 14, 1000, 1})
    attr.mtime.should eq(Time.utc(2026, 1, 2).to_unix)
  end

  it "keeps an open file at the version it was opened on, with its own size" do
    kernel = Kernel.new([row(1, "A", "version one\n")])
    _, one, _ = kernel.lookup(ROOT, "A.note.md")
    _, first = kernel.open(one)
    kernel.rows = [row(1, "A", "version two, longer\n", version: "v2")]
    _, two, attr = kernel.lookup(ROOT, "A.note.md")

    two.should_not eq(one)
    attr.ino.should eq(kernel.attr(one).ino)
    kernel.attr(one).size.should eq(12)
    kernel.attr(two).size.should eq(20)
    _, second = kernel.open(two)
    kernel.read(first).should eq("version one\n")
    kernel.read(second).should eq("version two, longer\n")
    kernel.opened.map { |o| {o.stable_id, o.version, o.handle, o.pid} }
      .should eq([{"s1", "v1", first, 4242}, {"s1", "v2", second, 4242}])
  end

  it "serves new text though the stored hash stayed as it was" do
    kernel = Kernel.new([row(1, "A", "one", version: "")])
    _, before, _ = kernel.lookup(Mount::ROOT_NODE, "A.note.md")
    kernel.rows = [row(1, "A", "three", version: "")]
    _, after, attr = kernel.lookup(Mount::ROOT_NODE, "A.note.md")
    after.should_not eq(before)
    attr.size.should eq(5)
    kernel.read(kernel.open(after)[1]).should eq("three")
  end

  it "reads from an offset and no further than the end" do
    kernel = Kernel.new([row(1, "A", "0123456789")])
    _, node, _ = kernel.lookup(ROOT, "A.note.md")
    _, handle = kernel.open(node)
    kernel.read(handle, 4, 3).should eq("456")
    kernel.read(handle, 8).should eq("89")
    kernel.read(handle, UInt64::MAX).should eq("")
  end

  it "keeps no handle for an open it could not log" do
    kernel = Kernel.new([row(1, "A", "text")])
    _, node, _ = kernel.lookup(ROOT, "A.note.md")
    kernel.full = true
    kernel.open(node)[0].should eq(Errno::EIO.value)
    kernel.read(1_u64).should eq("")
    kernel.server.open_files.should eq(0)
  end

  it "refuses an open for writing with the read-only error" do
    kernel = Kernel.new([row(1, "A")])
    _, node, _ = kernel.lookup(ROOT, "A.note.md")
    kernel.open(node, 1_u32)[0].should eq(Errno::EROFS.value)
    kernel.open(node, 2_u32)[0].should eq(Errno::EROFS.value)
    kernel.opened.should be_empty
  end

  it "answers ENOENT for a note that has left, and ENOSYS for what it does not do" do
    kernel = Kernel.new([row(1, "Top"), row(2, "Under", parent: 1)])
    _, top, _ = kernel.lookup(ROOT, "Top")
    kernel.rows = [row(1, "Top")]
    kernel.lookup(ROOT, "Top")[0].should eq(Errno::ENOENT.value)
    kernel.lookup(top, "Under.note.md")[0].should eq(Errno::ENOENT.value)
    # MKDIR, WRITE, and a number no kernel sends.
    [9_u32, 16_u32, 9999_u32].each do |opcode|
      kernel.call(opcode, ROOT)[0].should eq(Errno::ENOSYS.value)
    end
  end

  it "drops a node once the kernel has forgotten every lookup of it" do
    kernel = Kernel.new([row(1, "A")])
    _, node, _ = kernel.lookup(ROOT, "A.note.md")
    kernel.lookup(ROOT, "A.note.md")[1].should eq(node)
    kernel.forget(node)
    kernel.server.node_count.should eq(1)
    kernel.forget(node, 5)
    kernel.server.node_count.should eq(0)
  end

  it "takes a short or malformed request without failing" do
    kernel = Kernel.new([row(1, "A")])
    kernel.server.handle(Bytes.new(12)).should be_nil
    [Mount::Op::OPEN, Mount::Op::READ, Mount::Op::RELEASE, Mount::Op::READDIR].each do |op|
      kernel.call(op, ROOT, Bytes.new(2))[0].should eq(Errno::EINVAL.value)
    end
    kernel.call(Mount::Op::INIT, ROOT, Bytes.new(2))[0].should eq(Errno::EPROTO.value)
    kernel.call(Mount::Op::LOOKUP, ROOT, "no terminator".to_slice)[0].should eq(Errno::EINVAL.value)
    kernel.call(Mount::Op::READ, ROOT, Bytes.new(40, 0xff_u8))[0].should eq(Errno::EBADF.value)
    kernel.server.handle(kernel.request(Mount::Op::FORGET, ROOT, Bytes.new(1))).should_not be_nil
    # A batch that claims more than it carries.
    batch = Bytes.new(8)
    batch[0, 4].fill(0xff_u8)
    kernel.server.handle(kernel.request(Mount::Op::BATCH_FORGET, ROOT, batch)).should be_nil
    random = Random.new(1)
    2000.times do
      bytes = random.random_bytes(random.rand(0..96))
      kernel.server.handle(bytes)
    end
    kernel.list(ROOT).should contain("A.note.md")
  end

  it "answers EIO and names only the failure's class when the notes cannot be read" do
    errors = [] of String
    server = Mount::Server.new(-> { raise IO::Error.new("a title in a message") }, 0_u32, 0_u32,
      on_error: ->(s : String) { errors << s; nil })
    head = Wire::InHeader.new
    head.opcode = Mount::Op::LOOKUP
    request = Bytes.new(sizeof(Wire::InHeader) + 2)
    request.copy_from(pointerof(head).as(UInt8*), sizeof(Wire::InHeader))
    request[sizeof(Wire::InHeader)] = 'a'.ord.to_u8
    answer = server.handle(request).not_nil!
    IO::ByteFormat::SystemEndian.decode(Int32, answer[4, 4]).should eq(-Errno::EIO.value)
    errors.should eq(["request 1 failed: IO::Error"])
  end
end
