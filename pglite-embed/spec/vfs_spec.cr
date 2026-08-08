require "./spec_helper"

include PGlite

describe PGlite::VFS do
  describe "paths" do
    it "resolves . and .. lexically" do
      fs = new_vfs
      fs.mkdir_p("/a/b/c")
      fs.write_file("/a/b/c/f", "hi")
      String.new(fs.read_file("/a/b/./c/../c/f")).should eq("hi")
    end

    it "resolves relative paths against the cwd" do
      fs = new_vfs
      fs.mkdir_p("/pglite/data")
      fs.cwd = "/pglite"
      fs.write_file("data/PG_VERSION", "18")
      fs.exists?("/pglite/data/PG_VERSION").should be_true
    end

    it "clamps .. at the root rather than escaping it" do
      fs = new_vfs
      fs.write_file("/f", "x")
      fs.exists?("/../../f").should be_true
    end

    it "reports ENOTDIR when a path component is a file" do
      fs = new_vfs
      fs.write_file("/f", "x")
      expect_errno(PGlite::Errno::ENOTDIR) { fs.lookup("/f/g") }
    end
  end

  describe "open" do
    it "requires O_CREAT to create" do
      fs = new_vfs
      expect_errno(PGlite::Errno::ENOENT) { fs.open("/missing", VFS::O_RDONLY) }
    end

    it "refuses to create over an existing file with O_EXCL" do
      fs = new_vfs
      fs.write_file("/f", "x")
      expect_errno(PGlite::Errno::EEXIST) { fs.open("/f", VFS::O_WRONLY | VFS::O_CREAT | VFS::O_EXCL) }
    end

    it "truncates with O_TRUNC" do
      fs = new_vfs
      fs.write_file("/f", "hello")
      fd = fs.open("/f", VFS::O_WRONLY | VFS::O_TRUNC)
      fs.close(fd)
      fs.read_file("/f").size.should eq(0)
    end

    it "refuses to open a directory for writing" do
      fs = new_vfs
      fs.mkdir("/d")
      expect_errno(PGlite::Errno::EISDIR) { fs.open("/d", VFS::O_WRONLY) }
    end

    it "hands out distinct descriptors and frees them on close" do
      fs = new_vfs
      fs.write_file("/f", "x")
      a = fs.open("/f", VFS::O_RDONLY)
      b = fs.open("/f", VFS::O_RDONLY)
      a.should_not eq(b)
      fs.close(a)
      expect_errno(PGlite::Errno::EBADF) { fs.read(a, Bytes.new(1)) }
      fs.read(b, Bytes.new(1)).should eq(1)
    end
  end

  describe "read and write" do
    it "advances the position and stops at end of file" do
      fs = new_vfs
      fs.write_file("/f", "abcdef")
      fd = fs.open("/f", VFS::O_RDONLY)
      buf = Bytes.new(4)
      fs.read(fd, buf).should eq(4)
      String.new(buf).should eq("abcd")
      fs.read(fd, buf).should eq(2)
      String.new(buf[0, 2]).should eq("ef")
      fs.read(fd, buf).should eq(0)
    end

    it "zero-fills a hole written past the end" do
      fs = new_vfs
      fd = fs.open("/f", VFS::O_RDWR | VFS::O_CREAT)
      fs.pwrite(fd, "z".to_slice, 4_i64)
      fs.read_file("/f").should eq(Bytes[0, 0, 0, 0, 'z'.ord])
    end

    it "leaves the position alone for pread and pwrite" do
      fs = new_vfs
      fs.write_file("/f", "abcdef")
      fd = fs.open("/f", VFS::O_RDWR)
      fs.seek(fd, 2_i64, VFS::SEEK_SET)
      buf = Bytes.new(2)
      fs.pread(fd, buf, 0_i64).should eq(2)
      String.new(buf).should eq("ab")
      fs.pwrite(fd, "ZZ".to_slice, 0_i64)
      fs.read(fd, buf)
      String.new(buf).should eq("cd")
    end

    it "appends at the end regardless of position with O_APPEND" do
      fs = new_vfs
      fs.write_file("/f", "abc")
      fd = fs.open("/f", VFS::O_WRONLY | VFS::O_APPEND)
      fs.seek(fd, 0_i64, VFS::SEEK_SET)
      fs.write(fd, "de".to_slice)
      String.new(fs.read_file("/f")).should eq("abcde")
    end

    it "grows and shrinks with truncate, zero-filling growth" do
      fs = new_vfs
      fs.write_file("/f", "abcdef")
      fs.truncate("/f", 2_i64)
      String.new(fs.read_file("/f")).should eq("ab")
      fs.truncate("/f", 4_i64)
      fs.read_file("/f").should eq(Bytes['a'.ord, 'b'.ord, 0, 0])
    end

    it "seeks from the end" do
      fs = new_vfs
      fs.write_file("/f", "abcdef")
      fd = fs.open("/f", VFS::O_RDONLY)
      fs.seek(fd, -2_i64, VFS::SEEK_END).should eq(4)
      buf = Bytes.new(2)
      fs.read(fd, buf)
      String.new(buf).should eq("ef")
    end

    it "rejects a seek before the start of the file" do
      fs = new_vfs
      fs.write_file("/f", "abc")
      fd = fs.open("/f", VFS::O_RDONLY)
      expect_errno(PGlite::Errno::EINVAL) { fs.seek(fd, -1_i64, VFS::SEEK_SET) }
    end

    it "survives many small appends" do
      fs = new_vfs
      fd = fs.open("/f", VFS::O_WRONLY | VFS::O_CREAT)
      1000.times { |i| fs.write(fd, "#{i % 10}".to_slice) }
      fs.close(fd)
      content = fs.read_file("/f")
      content.size.should eq(1000)
      content[999].should eq('9'.ord.to_u8)
    end
  end

  describe "directories" do
    it "creates parents with mkdir_p but not with mkdir" do
      fs = new_vfs
      expect_errno(PGlite::Errno::ENOENT) { fs.mkdir("/a/b") }
      fs.mkdir_p("/a/b")
      fs.lookup("/a/b").dir?.should be_true
    end

    it "refuses to remove a non-empty directory" do
      fs = new_vfs
      fs.write_file("/d/f", "x")
      expect_errno(PGlite::Errno::ENOTEMPTY) { fs.rmdir("/d") }
      fs.unlink("/d/f")
      fs.rmdir("/d")
      fs.exists?("/d").should be_false
    end

    it "refuses to unlink a directory" do
      fs = new_vfs
      fs.mkdir("/d")
      expect_errno(PGlite::Errno::EISDIR) { fs.unlink("/d") }
    end

    it "lists entries" do
      fs = new_vfs
      fs.write_file("/d/a", "")
      fs.write_file("/d/b", "")
      fs.mkdir("/d/c")
      fs.readdir("/d").sort.should eq(["a", "b", "c"])
    end
  end

  describe "rename" do
    it "moves a file across directories" do
      fs = new_vfs
      fs.write_file("/a/f", "hi")
      fs.mkdir_p("/b")
      fs.rename("/a/f", "/b/g")
      fs.exists?("/a/f").should be_false
      String.new(fs.read_file("/b/g")).should eq("hi")
    end

    it "replaces an existing file" do
      fs = new_vfs
      fs.write_file("/a", "new")
      fs.write_file("/b", "old")
      fs.rename("/a", "/b")
      String.new(fs.read_file("/b")).should eq("new")
    end

    it "refuses to replace a directory with a file" do
      fs = new_vfs
      fs.write_file("/a", "x")
      fs.mkdir("/b")
      expect_errno(PGlite::Errno::EISDIR) { fs.rename("/a", "/b") }
    end
  end

  describe "symlinks" do
    it "follows an absolute link" do
      fs = new_vfs
      fs.write_file("/target", "hi")
      fs.symlink("/target", "/link")
      String.new(fs.read_file("/link")).should eq("hi")
    end

    it "follows a link relative to its own directory" do
      fs = new_vfs
      fs.write_file("/d/target", "hi")
      fs.symlink("target", "/d/link")
      String.new(fs.read_file("/d/link")).should eq("hi")
    end

    it "walks through a linked directory" do
      fs = new_vfs
      fs.write_file("/real/sub/f", "hi")
      fs.symlink("/real", "/alias")
      String.new(fs.read_file("/alias/sub/f")).should eq("hi")
    end

    it "reports ELOOP rather than hanging" do
      fs = new_vfs
      fs.symlink("/b", "/a")
      fs.symlink("/a", "/b")
      expect_errno(PGlite::Errno::ELOOP) { fs.read_file("/a") }
    end

    it "does not follow the last component for readlink" do
      fs = new_vfs
      fs.symlink("/wherever", "/link")
      fs.readlink("/link").should eq("/wherever")
      expect_errno(PGlite::Errno::EINVAL) { fs.readlink("/") }
    end
  end

  describe "walk_tree" do
    it "yields directories before their contents, in a stable order" do
      fs = new_vfs
      fs.write_file("/d/b", "")
      fs.write_file("/d/a", "")
      fs.mkdir_p("/d/c")
      seen = [] of String
      fs.walk_tree("/d") { |path, _| seen << path }
      seen.should eq(["/d", "/d/a", "/d/b", "/d/c"])
    end

    it "skips devices, which are host plumbing and must never be saved" do
      fs = new_vfs
      fs.mkdir("/d")
      FsImage.mount_devices(fs)
      seen = [] of String
      fs.walk_tree("/") { |path, _| seen << path }
      seen.any?(&.starts_with?("/dev/")).should be_false
    end
  end

  describe "devices" do
    it "discards writes to /dev/null and reads EOF" do
      fs = new_vfs
      FsImage.mount_devices(fs)
      fd = fs.open("/dev/null", VFS::O_RDWR)
      fs.write(fd, "noise".to_slice).should eq(5)
      fs.read(fd, Bytes.new(8)).should eq(0)
    end

    it "sends /dev/stdout writes to the io it was mounted with" do
      fs = new_vfs
      sink = IO::Memory.new
      FsImage.mount_devices(fs, out_io: sink)
      fd = fs.open("/dev/stdout", VFS::O_WRONLY)
      fs.write(fd, "hello".to_slice)
      sink.to_s.should eq("hello")
    end
  end
end
