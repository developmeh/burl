require "./spec_helper"
require "../src/burl_ui/router_state"

# Plan 2622, HK5b: the service's `list` answer says, per serving notebook,
# whether this computer's key is signed for it (`key_signed`). The terminal
# prints it; the router window draws what it draws today until its frames
# are drawn (HK6). This holds the window to that, so the change is made on
# purpose.
describe Burl::UI::RouterWindow::Entry do
  it "reads a row that says the key is not signed as it reads any serving row" do
    entry = Burl::UI::RouterWindow::Entry.from_json(
      %({"name":"a","path":"/nowhere/a.burl","address":"/n/a/","state":"serving","key_signed":false}))
    {entry.name, entry.state, entry.detail}.should eq({"a", "serving", nil})
  end

  it "has no key_signed of its own until HK6 draws it" do
    entry = Burl::UI::RouterWindow::Entry.new("a", "/nowhere/a.burl", "/n/a/", "serving")
    entry.responds_to?(:key_signed).should be_false
  end
end
