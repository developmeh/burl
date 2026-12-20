require "./spec_helper"
require "../src/burl_ui/router_state"

# Plan 2622, HK5b: the service's `list` answer says, per serving notebook,
# whether this computer's key is signed for it (`key_signed`). The router
# window draws it as frame F7a (2746) was approved: a "key not signed" pill
# on a serving row whose key is not signed, and on no other row (plan 2745,
# HK6e).
describe Burl::UI::RouterWindow::Entry do
  it "reads a row that says the key is not signed, and needs signing" do
    entry = Burl::UI::RouterWindow::Entry.from_json(
      %({"name":"a","path":"/nowhere/a.burl","address":"/n/a/","state":"serving","key_signed":false}))
    {entry.name, entry.state, entry.detail}.should eq({"a", "serving", nil})
    entry.key_signed.should be_false
    entry.needs_signing?.should be_true
  end

  it "does not need signing when the key is signed" do
    entry = Burl::UI::RouterWindow::Entry.from_json(
      %({"name":"a","path":"/nowhere/a.burl","address":"/n/a/","state":"serving","key_signed":true}))
    entry.key_signed.should be_true
    entry.needs_signing?.should be_false
  end

  # A service from before HK5b says nothing, and a notebook whose file
  # reads no owner key has nothing to sign: `router list` prints no line for
  # either (router/cli.cr), and the window draws no pill.
  it "does not need signing when the row says nothing about the key" do
    entry = Burl::UI::RouterWindow::Entry.from_json(
      %({"name":"a","path":"/nowhere/a.burl","address":"/n/a/","state":"serving"}))
    entry.key_signed.should be_nil
    entry.needs_signing?.should be_false
    Burl::UI::RouterWindow::Entry.new("a", "/nowhere/a.burl", "/n/a/", "serving").needs_signing?.should be_false
  end

  it "does not need signing when the notebook is not being served, whatever the row says" do
    %w[paused missing failed].each do |state|
      entry = Burl::UI::RouterWindow::Entry.new("a", "/nowhere/a.burl", "/n/a/", state, key_signed: false)
      entry.needs_signing?.should be_false
    end
  end

  it "names the pill in Paul's words (question 4, 2746)" do
    Burl::UI::RouterWindow::Entry::KEY_NOT_SIGNED.should eq("key not signed")
  end
end
