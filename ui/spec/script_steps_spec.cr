require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 1591 slice 4: a render scenario's steps split on commas, and a
# comma a step needs (a C4 fence's macros, pasted by `clipboard:`) is
# written `\,`.
describe "Burl::UI::App.script_steps" do
  it "splits on every comma" do
    Burl::UI::App.script_steps("expand-all,down,edit-body").should eq(["expand-all", "down", "edit-body"])
  end

  it "keeps an escaped comma inside its step, unescaped" do
    steps = Burl::UI::App.script_steps(%(edit-body,clipboard:Person(u\\, "User"),paste))
    steps.should eq(["edit-body", %(clipboard:Person(u, "User")), "paste"])
  end
end
