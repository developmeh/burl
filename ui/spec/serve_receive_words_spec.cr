require "./spec_helper"

# FIX B4 (plan 1507, REVIEW 1628, Paul: B). At the desk test (note 1625)
# the box read "Let a device with the code send changes back", but a phone
# paired with this host sends changes back with no code, so Paul had to be
# told to tick it. He chose the short words over a longer sentence naming
# both kinds of device. The send panel's 403 hint quotes the same label.
describe "the Serve panel's receive box (FIX B4)" do
  it "says other devices, not a device with the code" do
    Burl::UI::App::SERVE_RECEIVE_LABEL.should eq("Let other devices send changes back")
    Burl::UI::App::SERVE_RECEIVE_RUNNING.should eq("other devices can send changes back into this database")
  end
end
