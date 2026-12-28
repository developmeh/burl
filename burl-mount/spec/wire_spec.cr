require "./spec_helper"
require "../src/burl_mount/wire"

private alias Wire = Burl::Mount::Wire

# The sizes `<linux/fuse.h>` gives, which the kernel reads and writes.
describe "Burl::Mount::Wire" do
  it "has the header's struct sizes" do
    {
      sizeof(Wire::InHeader), sizeof(Wire::OutHeader), sizeof(Wire::InitIn),
      sizeof(Wire::InitOut), sizeof(Wire::Attr), sizeof(Wire::EntryOut),
      sizeof(Wire::AttrOut), sizeof(Wire::GetattrIn), sizeof(Wire::OpenIn),
      sizeof(Wire::OpenOut), sizeof(Wire::ReadIn), sizeof(Wire::ReleaseIn),
      sizeof(Wire::ForgetIn), sizeof(Wire::BatchForgetIn),
      sizeof(Wire::ForgetOne), sizeof(Wire::Dirent), sizeof(Wire::StatfsOut),
    }.should eq({40, 16, 64, 64, 88, 128, 104, 16, 8, 16, 40, 24, 8, 8, 16, 24, 80})
  end

  it "has the header's offsets where a mistake would not change a size" do
    offsetof(Wire::InHeader, @nodeid).should eq(16)
    offsetof(Wire::InHeader, @pid).should eq(32)
    offsetof(Wire::Attr, @mode).should eq(60)
    offsetof(Wire::Attr, @blksize).should eq(80)
    offsetof(Wire::EntryOut, @attr).should eq(40)
    offsetof(Wire::AttrOut, @attr).should eq(16)
    offsetof(Wire::ReadIn, @size).should eq(16)
    offsetof(Wire::InitOut, @max_write).should eq(20)
  end
end
