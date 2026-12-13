require "./spec_helper"
require "../src/burl_ui/recovered"

# Plan 2542, ATREST L4: text kept from a window is the person's notes, so
# the recovered folder burl makes is 0700 and each kept file 0600, under
# the widest umask, so the modes can only be the code's own.
private def srm_wide_umask(&)
  old = LibC.umask(0)
  begin
    yield
  ensure
    LibC.umask(old)
  end
end

private def srm_mode(path : String) : Int32
  File.info(path).permissions.value.to_i & 0o777
end

describe "ATREST L4: kept text is the person's alone" do
  it "makes the recovered folder 0700 and a kept file 0600, and a replaced one 0600 too" do
    base = File.tempname("burl-srm")
    folder = File.join(base, "recovered")
    saved = ENV[Burl::UI::Recovered::DIR_ENV]?
    ENV[Burl::UI::Recovered::DIR_ENV] = folder
    begin
      entries = [Burl::UI::Recovered::Entry.new("L", "typed text")]
      kept = srm_wide_umask { Burl::UI::Recovered.write!(File.join(base, "n.burl"), entries) }.not_nil!
      srm_mode(folder).should eq(0o700)
      srm_mode(kept).should eq(0o600)
      again = srm_wide_umask { Burl::UI::Recovered.write!(File.join(base, "n.burl"), entries, into: kept) }.not_nil!
      srm_mode(again).should eq(0o600)
    ensure
      saved ? (ENV[Burl::UI::Recovered::DIR_ENV] = saved) : ENV.delete(Burl::UI::Recovered::DIR_ENV)
      FileUtils.rm_rf(base)
    end
  end
end
