require "./spec_helper"
require "../src/burl_ui/local_address"

# #520, Paul's ruling 3: an import link that names this machine is
# refused. `BurlUrl` refuses the literal loopback spellings; this is the
# half that asks the machine about every other name.
#
# The sandbox has only `lo`, so the only presence this suite can build is
# loopback -- which is why the non-loopback "yes" is not asserted here
# and was measured by hand instead (the lane's own close says so). What
# IS asserted is that the bind probe answers both ways: yes for addresses
# this machine holds, no for a documentation address no machine holds.
describe Burl::UI::LocalAddress do
  it "answers yes for loopback, by name and by number, in both families" do
    {"localhost", "127.0.0.1", "::1", "[::1]"}.each do |host|
      Burl::UI::LocalAddress.this_machine?(host).should be_true
    end
  end

  # 127.0.0.2 is loopback too but is not in `BurlUrl::SELF_HOSTS` -- the
  # case the literal list cannot see and this can.
  it "answers yes for a loopback address the literal list does not name" do
    Burl::UI::LocalAddress.this_machine?("127.0.0.2").should be_true
  end

  # RFC 5737 TEST-NET-1: routable in form, held by nobody. The bind is
  # what refuses it, not a string rule -- which is the whole mechanism.
  it "answers no for an address this machine does not hold" do
    Burl::UI::LocalAddress.this_machine?("192.0.2.1").should be_false
    Burl::UI::LocalAddress.held?(Socket::IPAddress.new("192.0.2.1", 0)).should be_false
  end

  it "answers no for a name that does not resolve, rather than raising" do
    Burl::UI::LocalAddress.this_machine?("burl-520-does-not-exist.invalid").should be_false
  end
end
