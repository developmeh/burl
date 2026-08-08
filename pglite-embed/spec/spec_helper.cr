require "spec"
require "../src/vfs"
require "../src/tar"
require "../src/burl_file"
require "../src/fs_image"

# `now` is fixed rather than read from the clock so that mtimes — which go
# into a `.burl` archive and come back out — are comparable across a
# round-trip without the spec having to know when it ran.
FIXED_NOW = 1_754_000_000_i64

def new_vfs : PGlite::VFS
  PGlite::VFS.new(FIXED_NOW)
end

# Asserts that a block fails with a specific errno, which is the only thing
# the syscall layer will ever look at.
def expect_errno(errno : Int32, &)
  error = expect_raises(PGlite::VFSError) { yield }
  error.errno.should eq(errno)
end
