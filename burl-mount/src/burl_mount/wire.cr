module Burl
  module Mount
    # The FUSE kernel protocol: the structs and numbers of `<linux/fuse.h>`
    # that this filesystem needs. `checks.burl-mount-wire` holds every
    # size and offset here to the header of the flake's pin.
    #
    # Each struct is the body that follows `InHeader` in a request, or
    # `OutHeader` in a reply, in the machine's own byte order.
    lib Wire
      struct InHeader
        len, opcode : UInt32
        unique, nodeid : UInt64
        uid, gid, pid : UInt32
        total_extlen, padding : UInt16
      end

      struct OutHeader
        len : UInt32
        error : Int32
        unique : UInt64
      end

      struct InitIn
        major, minor, max_readahead, flags, flags2 : UInt32
        unused : UInt32[11]
      end

      struct InitOut
        major, minor, max_readahead, flags : UInt32
        max_background, congestion_threshold : UInt16
        max_write, time_gran : UInt32
        max_pages, map_alignment : UInt16
        flags2, max_stack_depth : UInt32
        request_timeout : UInt16
        unused : UInt16[11]
      end

      struct Attr
        ino, size, blocks, atime, mtime, ctime : UInt64
        atimensec, mtimensec, ctimensec, mode, nlink, uid, gid, rdev, blksize, flags : UInt32
      end

      struct EntryOut
        nodeid, generation, entry_valid, attr_valid : UInt64
        entry_valid_nsec, attr_valid_nsec : UInt32
        attr : Attr
      end

      struct AttrOut
        attr_valid : UInt64
        attr_valid_nsec, dummy : UInt32
        attr : Attr
      end

      struct GetattrIn
        getattr_flags, dummy : UInt32
        fh : UInt64
      end

      struct OpenIn
        flags, open_flags : UInt32
      end

      struct OpenOut
        fh : UInt64
        open_flags : UInt32
        backing_id : Int32
      end

      struct ReadIn
        fh, offset : UInt64
        size, read_flags : UInt32
        lock_owner : UInt64
        flags, padding : UInt32
      end

      struct ReleaseIn
        fh : UInt64
        flags, release_flags : UInt32
        lock_owner : UInt64
      end

      struct ForgetIn
        nlookup : UInt64
      end

      struct BatchForgetIn
        count, dummy : UInt32
      end

      struct ForgetOne
        nodeid, nlookup : UInt64
      end

      # The name follows, padded to eight bytes; it is not terminated.
      struct Dirent
        ino, off : UInt64
        namelen, type : UInt32
      end

      struct WriteIn
        fh, offset : UInt64
        size, write_flags : UInt32
        lock_owner : UInt64
        flags, padding : UInt32
      end

      struct WriteOut
        size, padding : UInt32
      end

      struct SetattrIn
        valid, padding : UInt32
        fh, size, lock_owner, atime, mtime, ctime : UInt64
        atimensec, mtimensec, ctimensec, mode, unused4, uid, gid, unused5 : UInt32
      end

      struct FlushIn
        fh : UInt64
        unused, padding : UInt32
        lock_owner : UInt64
      end

      struct FsyncIn
        fh : UInt64
        fsync_flags, padding : UInt32
      end

      # The name follows, terminated.
      struct CreateIn
        flags, mode, umask, open_flags : UInt32
      end

      # The old name and the new one follow, each terminated.
      struct RenameIn
        newdir : UInt64
      end

      struct Rename2In
        newdir : UInt64
        flags, padding : UInt32
      end

      struct StatfsOut
        blocks, bfree, bavail, files, ffree : UInt64
        bsize, namelen, frsize, padding : UInt32
        spare : UInt32[6]
      end
    end

    # The request numbers this filesystem answers. Every other one is
    # answered ENOSYS.
    module Op
      LOOKUP       =  1_u32
      FORGET       =  2_u32
      GETATTR      =  3_u32
      SETATTR      =  4_u32
      SYMLINK      =  6_u32
      MKNOD        =  8_u32
      MKDIR        =  9_u32
      UNLINK       = 10_u32
      RMDIR        = 11_u32
      RENAME       = 12_u32
      LINK         = 13_u32
      OPEN         = 14_u32
      READ         = 15_u32
      WRITE        = 16_u32
      STATFS       = 17_u32
      RELEASE      = 18_u32
      FSYNC        = 20_u32
      FLUSH        = 25_u32
      INIT         = 26_u32
      OPENDIR      = 27_u32
      READDIR      = 28_u32
      RELEASEDIR   = 29_u32
      CREATE       = 35_u32
      INTERRUPT    = 36_u32
      DESTROY      = 38_u32
      BATCH_FORGET = 42_u32
      RENAME2      = 45_u32
    end

    # The protocol version spoken, and the flags used.
    MAJOR =  7_u32
    MINOR = 31_u32

    # FOPEN_KEEP_CACHE: a node's content never changes, so the kernel may
    # keep what it has read.
    OPEN_KEEP_CACHE = 2_u32

    # FOPEN_DIRECT_IO: what is written to a file goes past the page cache,
    # so a reader of the same version never sees it.
    OPEN_DIRECT_IO = 1_u32

    # FUSE_ATOMIC_O_TRUNC: an open that empties a file says so itself.
    ATOMIC_O_TRUNC = 8_u32

    # Which fields of SETATTR are set, and whether GETATTR names a handle.
    FATTR_SIZE =  8_u32
    FATTR_FH   = 64_u32
    GETATTR_FH =  1_u32

    # The kind of a directory entry, `d_type`.
    DT_DIR = 4_u32
    DT_REG = 8_u32

    # `st_mode`: a folder and a file, each for its owner alone.
    MODE_DIR  = 0o040500_u32
    MODE_FILE = 0o100400_u32
    # A file of a mount that takes saves.
    MODE_WRITABLE = 0o100600_u32
    # A folder of one, so that an editor's new files and renames are asked.
    MODE_DIR_WRITABLE = 0o040700_u32

    # The nodeid of the mounted folder itself.
    ROOT_NODE = 1_u64
  end
end
