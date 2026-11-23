require "./spec_helper"
require "../src/burl_ui/router_panels"

# Detaching a notebook from the router window (plan 1629, ROUTER-4b-2; frames router-5a and router-5b):
# what the confirmation does with the service's answer, and what one Escape closes. The mouse, the
# selection and the drawing are the router-5 scenarios.
describe Burl::UI::RouterWindow::DetachDialog do
  entry = Burl::UI::RouterWindow::Entry.new("Recipes", "~/notes/recipes.burl", "/n/recipes/", "serving")

  it "is about the notebook it was made for" do
    dialog = Burl::UI::RouterWindow::DetachDialog.for(entry)
    {dialog.name, dialog.address, dialog.path}.should eq({"Recipes", "/n/recipes/", "~/notes/recipes.burl"})
  end

  it "sends the notebook's name" do
    sent = [] of String
    Burl::UI::RouterWindow::DetachDialog.for(entry).submit! { |name| sent << name }.should be_true
    sent.should eq(["Recipes"])
  end

  it "keeps the service's sentence when it refuses" do
    dialog = Burl::UI::RouterWindow::DetachDialog.for(entry)
    dialog.submit! { |_| raise Burl::Router::Refused.new("no notebook named Recipes is attached") }.should be_false
    dialog.error.should eq("no notebook named Recipes is attached")
  end

  it "says so, in the dialog, when no service answers or it is too slow" do
    down = Burl::UI::RouterWindow::DetachDialog.for(entry)
    down.submit! { |_| raise Burl::Router::Control::Down.new("no router service is answering at /x") }.should be_false
    down.error.should eq("no router service is answering at /x")
    slow = Burl::UI::RouterWindow::DetachDialog.for(entry)
    slow.submit! { |_| raise Burl::Router::Control::Slow.new("did not answer in 5 s") }.should be_false
    slow.error.should eq("did not answer in 5 s")
  end

  it "does not catch what is not the service's answer" do
    dialog = Burl::UI::RouterWindow::DetachDialog.for(entry)
    expect_raises(Exception, "a bug") { dialog.submit! { |_| raise "a bug" } }
  end
end

describe Burl::UI::RouterWindow::Panels do
  entry = Burl::UI::RouterWindow::Entry.new("Recipes", "~/notes/recipes.burl", "/n/recipes/", "serving")

  it "quits on Escape only when nothing is open" do
    Burl::UI::RouterWindow::Panels.new.escape_quits?.should be_true
    Burl::UI::RouterWindow::Panels.new(selected: "Recipes").escape_quits?.should be_false
    Burl::UI::RouterWindow::Panels.new(form: Burl::UI::RouterWindow::AttachForm.new).escape_quits?.should be_false
    Burl::UI::RouterWindow::Panels.new(dialog: Burl::UI::RouterWindow::DetachDialog.for(entry)).escape_quits?.should be_false
  end

  it "closes one thing for each Escape: the confirmation, then the form, then the selection" do
    panels = Burl::UI::RouterWindow::Panels.new(form: Burl::UI::RouterWindow::AttachForm.new,
      dialog: Burl::UI::RouterWindow::DetachDialog.for(entry), selected: "Recipes")
    panels.escape!
    {panels.dialog.nil?, panels.form.nil?, panels.selected}.should eq({true, false, "Recipes"})
    panels.escape!
    {panels.form.nil?, panels.selected}.should eq({true, "Recipes"})
    panels.escape!
    {panels.selected, panels.escape_quits?}.should eq({nil, true})
  end
end
