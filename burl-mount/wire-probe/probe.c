/* The sizes, offsets and numbers burl-mount's wire structs must have, read
   from the kernel's header. probe.cr prints the same from the structs. */
#include <dirent.h>
#include <linux/fuse.h>
#include <stddef.h>
#include <stdio.h>

#define SIZE(name, c) printf("%s %zu\n", name, sizeof(struct c))
#define AT(name, c, field) printf("%s.%s %zu\n", name, #field, offsetof(struct c, field))
#define NUMBER(name, value) printf("%s %u\n", name, (unsigned)(value))

int main(void) {
  SIZE("InHeader", fuse_in_header);
  AT("InHeader", fuse_in_header, len); AT("InHeader", fuse_in_header, opcode);
  AT("InHeader", fuse_in_header, unique); AT("InHeader", fuse_in_header, nodeid);
  AT("InHeader", fuse_in_header, uid); AT("InHeader", fuse_in_header, gid);
  AT("InHeader", fuse_in_header, pid); AT("InHeader", fuse_in_header, total_extlen);
  AT("InHeader", fuse_in_header, padding);
  SIZE("OutHeader", fuse_out_header);
  AT("OutHeader", fuse_out_header, len); AT("OutHeader", fuse_out_header, error);
  AT("OutHeader", fuse_out_header, unique);
  SIZE("InitIn", fuse_init_in);
  AT("InitIn", fuse_init_in, major); AT("InitIn", fuse_init_in, minor);
  AT("InitIn", fuse_init_in, max_readahead); AT("InitIn", fuse_init_in, flags);
  AT("InitIn", fuse_init_in, flags2); AT("InitIn", fuse_init_in, unused);
  SIZE("InitOut", fuse_init_out);
  AT("InitOut", fuse_init_out, major); AT("InitOut", fuse_init_out, minor);
  AT("InitOut", fuse_init_out, max_readahead); AT("InitOut", fuse_init_out, flags);
  AT("InitOut", fuse_init_out, max_background);
  AT("InitOut", fuse_init_out, congestion_threshold);
  AT("InitOut", fuse_init_out, max_write); AT("InitOut", fuse_init_out, time_gran);
  AT("InitOut", fuse_init_out, max_pages); AT("InitOut", fuse_init_out, map_alignment);
  AT("InitOut", fuse_init_out, flags2); AT("InitOut", fuse_init_out, max_stack_depth);
  AT("InitOut", fuse_init_out, request_timeout); AT("InitOut", fuse_init_out, unused);
  SIZE("Attr", fuse_attr);
  AT("Attr", fuse_attr, ino); AT("Attr", fuse_attr, size); AT("Attr", fuse_attr, blocks);
  AT("Attr", fuse_attr, atime); AT("Attr", fuse_attr, mtime); AT("Attr", fuse_attr, ctime);
  AT("Attr", fuse_attr, atimensec); AT("Attr", fuse_attr, mtimensec);
  AT("Attr", fuse_attr, ctimensec); AT("Attr", fuse_attr, mode);
  AT("Attr", fuse_attr, nlink); AT("Attr", fuse_attr, uid); AT("Attr", fuse_attr, gid);
  AT("Attr", fuse_attr, rdev); AT("Attr", fuse_attr, blksize); AT("Attr", fuse_attr, flags);
  SIZE("EntryOut", fuse_entry_out);
  AT("EntryOut", fuse_entry_out, nodeid); AT("EntryOut", fuse_entry_out, generation);
  AT("EntryOut", fuse_entry_out, entry_valid); AT("EntryOut", fuse_entry_out, attr_valid);
  AT("EntryOut", fuse_entry_out, entry_valid_nsec);
  AT("EntryOut", fuse_entry_out, attr_valid_nsec); AT("EntryOut", fuse_entry_out, attr);
  SIZE("AttrOut", fuse_attr_out);
  AT("AttrOut", fuse_attr_out, attr_valid); AT("AttrOut", fuse_attr_out, attr_valid_nsec);
  AT("AttrOut", fuse_attr_out, dummy); AT("AttrOut", fuse_attr_out, attr);
  SIZE("GetattrIn", fuse_getattr_in);
  AT("GetattrIn", fuse_getattr_in, getattr_flags); AT("GetattrIn", fuse_getattr_in, dummy);
  AT("GetattrIn", fuse_getattr_in, fh);
  SIZE("OpenIn", fuse_open_in);
  AT("OpenIn", fuse_open_in, flags); AT("OpenIn", fuse_open_in, open_flags);
  SIZE("OpenOut", fuse_open_out);
  AT("OpenOut", fuse_open_out, fh); AT("OpenOut", fuse_open_out, open_flags);
  AT("OpenOut", fuse_open_out, backing_id);
  SIZE("ReadIn", fuse_read_in);
  AT("ReadIn", fuse_read_in, fh); AT("ReadIn", fuse_read_in, offset);
  AT("ReadIn", fuse_read_in, size); AT("ReadIn", fuse_read_in, read_flags);
  AT("ReadIn", fuse_read_in, lock_owner); AT("ReadIn", fuse_read_in, flags);
  AT("ReadIn", fuse_read_in, padding);
  SIZE("ReleaseIn", fuse_release_in);
  AT("ReleaseIn", fuse_release_in, fh); AT("ReleaseIn", fuse_release_in, flags);
  AT("ReleaseIn", fuse_release_in, release_flags);
  AT("ReleaseIn", fuse_release_in, lock_owner);
  SIZE("ForgetIn", fuse_forget_in);
  AT("ForgetIn", fuse_forget_in, nlookup);
  SIZE("BatchForgetIn", fuse_batch_forget_in);
  AT("BatchForgetIn", fuse_batch_forget_in, count);
  AT("BatchForgetIn", fuse_batch_forget_in, dummy);
  SIZE("ForgetOne", fuse_forget_one);
  AT("ForgetOne", fuse_forget_one, nodeid); AT("ForgetOne", fuse_forget_one, nlookup);
  SIZE("Dirent", fuse_dirent);
  AT("Dirent", fuse_dirent, ino); AT("Dirent", fuse_dirent, off);
  AT("Dirent", fuse_dirent, namelen); AT("Dirent", fuse_dirent, type);
  SIZE("StatfsOut", fuse_statfs_out);
  AT("StatfsOut", fuse_kstatfs, blocks); AT("StatfsOut", fuse_kstatfs, bfree);
  AT("StatfsOut", fuse_kstatfs, bavail); AT("StatfsOut", fuse_kstatfs, files);
  AT("StatfsOut", fuse_kstatfs, ffree); AT("StatfsOut", fuse_kstatfs, bsize);
  AT("StatfsOut", fuse_kstatfs, namelen); AT("StatfsOut", fuse_kstatfs, frsize);
  AT("StatfsOut", fuse_kstatfs, padding); AT("StatfsOut", fuse_kstatfs, spare);

  SIZE("WriteIn", fuse_write_in);
  AT("WriteIn", fuse_write_in, fh); AT("WriteIn", fuse_write_in, offset);
  AT("WriteIn", fuse_write_in, size); AT("WriteIn", fuse_write_in, write_flags);
  AT("WriteIn", fuse_write_in, lock_owner); AT("WriteIn", fuse_write_in, flags);
  AT("WriteIn", fuse_write_in, padding);
  SIZE("WriteOut", fuse_write_out);
  AT("WriteOut", fuse_write_out, size); AT("WriteOut", fuse_write_out, padding);
  SIZE("SetattrIn", fuse_setattr_in);
  AT("SetattrIn", fuse_setattr_in, valid); AT("SetattrIn", fuse_setattr_in, padding);
  AT("SetattrIn", fuse_setattr_in, fh); AT("SetattrIn", fuse_setattr_in, size);
  AT("SetattrIn", fuse_setattr_in, lock_owner); AT("SetattrIn", fuse_setattr_in, atime);
  AT("SetattrIn", fuse_setattr_in, mtime); AT("SetattrIn", fuse_setattr_in, ctime);
  AT("SetattrIn", fuse_setattr_in, atimensec); AT("SetattrIn", fuse_setattr_in, mtimensec);
  AT("SetattrIn", fuse_setattr_in, ctimensec); AT("SetattrIn", fuse_setattr_in, mode);
  AT("SetattrIn", fuse_setattr_in, unused4); AT("SetattrIn", fuse_setattr_in, uid);
  AT("SetattrIn", fuse_setattr_in, gid); AT("SetattrIn", fuse_setattr_in, unused5);
  SIZE("FlushIn", fuse_flush_in);
  AT("FlushIn", fuse_flush_in, fh); AT("FlushIn", fuse_flush_in, unused);
  AT("FlushIn", fuse_flush_in, padding); AT("FlushIn", fuse_flush_in, lock_owner);
  SIZE("FsyncIn", fuse_fsync_in);
  AT("FsyncIn", fuse_fsync_in, fh); AT("FsyncIn", fuse_fsync_in, fsync_flags);
  AT("FsyncIn", fuse_fsync_in, padding);

  SIZE("CreateIn", fuse_create_in);
  AT("CreateIn", fuse_create_in, flags); AT("CreateIn", fuse_create_in, mode);
  AT("CreateIn", fuse_create_in, umask); AT("CreateIn", fuse_create_in, open_flags);
  SIZE("RenameIn", fuse_rename_in);
  AT("RenameIn", fuse_rename_in, newdir);
  SIZE("Rename2In", fuse_rename2_in);
  AT("Rename2In", fuse_rename2_in, newdir); AT("Rename2In", fuse_rename2_in, flags);
  AT("Rename2In", fuse_rename2_in, padding);

  NUMBER("SYMLINK", FUSE_SYMLINK); NUMBER("MKNOD", FUSE_MKNOD);
  NUMBER("MKDIR", FUSE_MKDIR); NUMBER("UNLINK", FUSE_UNLINK);
  NUMBER("RMDIR", FUSE_RMDIR); NUMBER("RENAME", FUSE_RENAME);
  NUMBER("LINK", FUSE_LINK); NUMBER("CREATE", FUSE_CREATE);
  NUMBER("RENAME2", FUSE_RENAME2);
  NUMBER("SETATTR", FUSE_SETATTR); NUMBER("WRITE", FUSE_WRITE);
  NUMBER("FSYNC", FUSE_FSYNC);
  NUMBER("OPEN_DIRECT_IO", FOPEN_DIRECT_IO);
  NUMBER("ATOMIC_O_TRUNC", FUSE_ATOMIC_O_TRUNC);
  NUMBER("FATTR_SIZE", FATTR_SIZE); NUMBER("FATTR_FH", FATTR_FH);
  NUMBER("GETATTR_FH", FUSE_GETATTR_FH);
  NUMBER("LOOKUP", FUSE_LOOKUP); NUMBER("FORGET", FUSE_FORGET);
  NUMBER("GETATTR", FUSE_GETATTR); NUMBER("OPEN", FUSE_OPEN);
  NUMBER("READ", FUSE_READ); NUMBER("STATFS", FUSE_STATFS);
  NUMBER("RELEASE", FUSE_RELEASE); NUMBER("FLUSH", FUSE_FLUSH);
  NUMBER("INIT", FUSE_INIT); NUMBER("OPENDIR", FUSE_OPENDIR);
  NUMBER("READDIR", FUSE_READDIR); NUMBER("RELEASEDIR", FUSE_RELEASEDIR);
  NUMBER("INTERRUPT", FUSE_INTERRUPT); NUMBER("DESTROY", FUSE_DESTROY);
  NUMBER("BATCH_FORGET", FUSE_BATCH_FORGET);
  NUMBER("MAJOR", FUSE_KERNEL_VERSION); NUMBER("ROOT_NODE", FUSE_ROOT_ID);
  NUMBER("OPEN_KEEP_CACHE", FOPEN_KEEP_CACHE);
  NUMBER("DT_DIR", DT_DIR); NUMBER("DT_REG", DT_REG);
  return 0;
}
