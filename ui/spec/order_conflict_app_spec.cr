require "./spec_helper"
require "../src/burl_ui/*"
require "./support/key_input_stub"

# Plan 280, MR-HOLD (note 1065): an `order` row, whose order a note's
# lines take. No drain queues one until MR-PANE draws its card, but the
# resolver already names it and offers no Edit...: an order is chosen,
# not typed. Helpers are prefixed `ocr_`, since every ui spec shares one
# binary.

class Burl::UI::App
  def ocr_open!(kind : String?) : Burl::Conflicts::Pending
    row = Burl::Conflicts::Pending.new(3_i64, "import", "note", "Keys", "order:note", false, false,
      "one\ntwo", "two\none", "one\ntwo", [] of String, [] of String, "2026-12-07", kind: kind)
    @conflicts = [row]
    @conflict_index = 0
    @mode = Mode::Conflicts
    row
  end

  def ocr_press(key : Keys::Key) : Array(String)
    @key_input = KmStubInput.new([key], Keys::Mods::None)
    trace = @key_trace = [] of String
    update_conflicts
    trace
  end
end

private def ocr_app(&)
  with_test_db do |db|
    yield Burl::UI::App.new(Burl::Notes.new(db.db), db)
  end
end

describe "An order conflict in the resolver (MR-HOLD, note 1065)" do
  it "names the note's line order, not one block" do
    ocr_app do |app|
      app.conflict_subject(app.ocr_open!(Burl::Conflicts::ORDER_KIND)).should eq "Keys - the order of its lines"
      app.conflict_subject(app.ocr_open!(nil)).should eq "Keys - one block"
    end
  end

  it "offers no Edit...: the E key does nothing on an order row" do
    ocr_app do |app|
      app.ocr_open!(Burl::Conflicts::ORDER_KIND)
      app.ocr_press(Burl::UI::Keys::Key.parse("E")).should be_empty
      app.ocr_open!(nil)
      app.ocr_press(Burl::UI::Keys::Key.parse("E")).should eq ["conflict-edit"]
    end
  end
end
