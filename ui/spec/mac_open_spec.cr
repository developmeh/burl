require "./spec_helper"
require "../src/burl_ui/mac_open"

# #111 under #520. The Cocoa half of `MacOpen` exists only on darwin and
# is UNVERIFIED there -- cross-compiled on Linux, never run. What CAN be
# held still on every platform is the queue the delegate methods feed and
# `ui.cr` drains, which is the whole contract between the two halves.
describe Burl::UI::MacOpen do
  it "hands back what was delivered, oldest first, and forgets it" do
    Burl::UI::MacOpen.take # anything an earlier example left
    Burl::UI::MacOpen.enqueue("/Users/p/notes.burl")
    Burl::UI::MacOpen.enqueue("burl://import/studio.local:7373/t")
    Burl::UI::MacOpen.take.should eq(["/Users/p/notes.burl", "burl://import/studio.local:7373/t"])
    Burl::UI::MacOpen.take.should be_empty
  end

  # An NSString that came back nil is read as "" by `string_of`; queueing
  # it would hand `receive_os_open!` a path of nothing.
  it "drops an empty delivery rather than queueing it" do
    Burl::UI::MacOpen.take
    Burl::UI::MacOpen.enqueue("")
    Burl::UI::MacOpen.take.should be_empty
  end

  {% unless flag?(:darwin) %}
    it "installs nothing off darwin, and says so by returning false" do
      Burl::UI::MacOpen.install.should be_false
    end
  {% end %}
end
