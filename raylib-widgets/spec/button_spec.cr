require "./spec_helper"
require "../src/raylib-widgets/button"

private alias Button = RaylibWidgets::Button
private alias Bounds = RaylibWidgets::Button::Bounds
private alias ButtonRow = RaylibWidgets::ButtonRow

describe RaylibWidgets::Button do
  it "starts unplaced, enabled, and cold" do
    b = Button.new("Apply", "reflow-fill")
    b.label.should eq("Apply")
    b.action.should eq("reflow-fill")
    b.bounds.should eq(Button::UNPLACED)
    b.enabled?.should be_true
    b.hovered?.should be_false
    b.pressed?.should be_false
  end

  it "is unreachable until it is placed" do
    b = Button.new("Apply", "reflow-fill")
    b.hit?(0, 0).should be_false
    b.click(0, 0).should be_nil
  end

  it "keeps its size across a move" do
    b = Button.new("B", "rich-bold", width: 22, height: 18)
    b.place(100, 40)
    b.bounds.should eq(Bounds.new(100, 40, 22, 18))
    b.place(160, 40)
    b.bounds.should eq(Bounds.new(160, 40, 22, 18))
  end

  it "hit tests half-open, so adjacent buttons never both claim a pixel" do
    b = Button.new("B", "rich-bold", width: 22, height: 18)
    b.place(100, 40)
    b.hit?(100, 40).should be_true  # top-left corner is inside
    b.hit?(121, 57).should be_true  # bottom-right pixel is inside
    b.hit?(122, 40).should be_false # one past the right edge is not
    b.hit?(100, 58).should be_false # one past the bottom edge is not
    b.hit?(99, 40).should be_false
  end

  it "resolves a click to its action name" do
    b = Button.new("Apply", "reflow-fill", width: 50, height: 18)
    b.place(10, 10)
    b.click(20, 15).should eq("reflow-fill")
    b.click(500, 500).should be_nil
  end

  # `enabled` is the hit-testing state, and this is the property that
  # makes it worth having rather than the owner just not drawing the
  # button: the rectangle is still there, still occupies its slot, and
  # still refuses every point.
  it "a disabled button keeps its bounds and resolves nothing" do
    b = Button.new("-", "reflow-columns-decrease", width: 20, height: 18)
    b.place(10, 10)
    b.enabled = false
    b.bounds.should eq(Bounds.new(10, 10, 20, 18))
    b.hit?(15, 15).should be_false
    b.click(15, 15).should be_nil
    b.enabled = true
    b.click(15, 15).should eq("reflow-columns-decrease")
  end

  it "disabling clears a hover the pointer had already established" do
    b = Button.new("-", "reflow-columns-decrease", width: 20, height: 18)
    b.place(10, 10)
    b.hover(15, 15).should be_true
    b.hovered?.should be_true
    b.enabled = false
    b.hovered?.should be_false
  end

  it "tracks hover from a handed-in pointer position" do
    b = Button.new("I", "rich-italic", width: 22, height: 18)
    b.place(0, 0)
    b.hover(5, 5).should be_true
    b.hovered?.should be_true
    b.hover(500, 5).should be_false
    b.hovered?.should be_false
  end

  # The escape hatch every real button has: press, realise it was the
  # wrong one, drag off it, release, nothing happens.
  it "acts on release only when the press landed on it too" do
    b = Button.new("Apply", "reflow-fill", width: 50, height: 18)
    b.place(10, 10)

    b.press(20, 15).should be_true
    b.pressed?.should be_true
    b.release(20, 15).should eq("reflow-fill")
    b.pressed?.should be_false

    b.press(20, 15)
    b.release(500, 500).should be_nil
    b.pressed?.should be_false
  end

  it "ignores a release that had no press" do
    b = Button.new("Apply", "reflow-fill", width: 50, height: 18)
    b.place(10, 10)
    b.release(20, 15).should be_nil
  end

  it "a press on a disabled button is not taken" do
    b = Button.new("Apply", "reflow-fill", width: 50, height: 18)
    b.place(10, 10)
    b.enabled = false
    b.press(20, 15).should be_false
    b.release(20, 15).should be_nil
  end

  it "clear_state drops a half-finished gesture" do
    b = Button.new("Apply", "reflow-fill", width: 50, height: 18)
    b.place(10, 10)
    b.press(20, 15)
    b.hover(20, 15)
    b.clear_state
    b.pressed?.should be_false
    b.hovered?.should be_false
    b.release(20, 15).should be_nil
  end

  # A one-phase click must not leave the button latched: burl routes a
  # real press and a scripted `click:x:y` through the same `#click`, and
  # a scripted run never sends a release at all.
  it "click leaves nothing pressed" do
    b = Button.new("Apply", "reflow-fill", width: 50, height: 18)
    b.place(10, 10)
    b.press(20, 15)
    b.click(20, 15).should eq("reflow-fill")
    b.pressed?.should be_false
  end
end

describe RaylibWidgets::ButtonRow do
  it "is empty and zero-wide by default" do
    row = ButtonRow.new
    row.buttons.should be_empty
    row.width.should eq(0)
    row.bounds.should eq(Bounds.new(0, 0, 0, 0))
    row.click(0, 0).should be_nil
  end

  # burl's rich-text toolbar exactly: four 22px squares, 4px apart,
  # starting at the body pane's left edge.
  it "lays uniform buttons out left to right with the gap between them" do
    buttons = %w[B I R U].map_with_index do |label, i|
      Button.new(label, "a#{i}", width: 22, height: 18)
    end
    row = ButtonRow.new(buttons, gap: 4, height: 18)
    row.place(300, 8)
    buttons[0].bounds.should eq(Bounds.new(300, 8, 22, 18))
    buttons[1].bounds.should eq(Bounds.new(326, 8, 22, 18))
    buttons[2].bounds.should eq(Bounds.new(352, 8, 22, 18))
    buttons[3].bounds.should eq(Bounds.new(378, 8, 22, 18))
  end

  it "lays ragged widths out from each button's own width" do
    unwrap = Button.new("Unwrap", "reflow-unwrap", width: 60)
    apply = Button.new("Apply", "reflow-fill", width: 44)
    row = ButtonRow.new([unwrap, apply], gap: 6, height: 16)
    row.place(1000, 100)
    unwrap.bounds.should eq(Bounds.new(1000, 100, 60, 16))
    apply.bounds.should eq(Bounds.new(1066, 100, 44, 16))
  end

  it "measures its own width with no trailing gap" do
    row = ButtonRow.new([
      Button.new("a", "a", width: 20),
      Button.new("b", "b", width: 30),
      Button.new("c", "c", width: 10),
    ], gap: 5, height: 18)
    row.place(0, 0)
    row.width.should eq(20 + 5 + 30 + 5 + 10)
    row.bounds.should eq(Bounds.new(0, 0, 70, 18))
  end

  it "gives every member the row's height" do
    tall = Button.new("x", "x", width: 20, height: 99)
    row = ButtonRow.new([tall], gap: 4, height: 18)
    row.place(0, 0)
    tall.bounds.h.should eq(18)
  end

  it "leaves heights alone when the row has none of its own" do
    tall = Button.new("x", "x", width: 20, height: 99)
    row = ButtonRow.new([tall], gap: 4)
    row.place(0, 0)
    tall.bounds.h.should eq(99)
  end

  it "resolves a click to the member under the point" do
    a = Button.new("A", "a", width: 20, height: 20)
    b = Button.new("B", "b", width: 20, height: 20)
    row = ButtonRow.new([a, b], gap: 4, height: 20)
    row.place(0, 0)
    row.click(5, 5).should eq("a")
    row.click(30, 5).should eq("b")
    # In the gap between them, which belongs to neither.
    row.click(21, 5).should be_nil
    # Below the row entirely.
    row.click(5, 50).should be_nil
  end

  it "skips disabled members when resolving a click" do
    a = Button.new("-", "dec", width: 20, height: 20)
    b = Button.new("+", "inc", width: 20, height: 20)
    row = ButtonRow.new([a, b], gap: 4, height: 20)
    row.place(0, 0)
    a.enabled = false
    row.button_at(5, 5).should be_nil
    row.click(5, 5).should be_nil
    row.click(30, 5).should eq("inc")
  end

  it "hovers exactly one member at a time" do
    a = Button.new("A", "a", width: 20, height: 20)
    b = Button.new("B", "b", width: 20, height: 20)
    row = ButtonRow.new([a, b], gap: 4, height: 20)
    row.place(0, 0)
    row.hover(30, 5).should be(b)
    a.hovered?.should be_false
    b.hovered?.should be_true
    row.hover(500, 500).should be_nil
    b.hovered?.should be_false
  end

  it "carries the two-phase gesture through to one member" do
    a = Button.new("A", "a", width: 20, height: 20)
    b = Button.new("B", "b", width: 20, height: 20)
    row = ButtonRow.new([a, b], gap: 4, height: 20)
    row.place(0, 0)
    row.press(30, 5).should be_true
    row.release(30, 5).should eq("b")
    row.press(30, 5)
    row.release(5, 5).should be_nil
    row.clear_state
    a.pressed?.should be_false
    b.pressed?.should be_false
  end
  # --- #100's toggled state (ADR-0020) --------------------------------
  #
  # Three values because two would have to lie: ADR-0020 says a selection
  # whose runs disagree about bold is "neither on nor off", and that
  # calling it off "would make one press wipe styling the user cannot
  # see". These assert the *shape* of that -- the widget stores what the
  # owner worked out and never works it out itself, which it could not:
  # deciding whether runs agree needs text, and this shard has none.

  it "starts Off, and Off is the only default" do
    b = Button.new("B", "rich-bold")
    b.toggled.should eq(Button::Toggle::Off)
    b.toggled.off?.should be_true
    b.toggled.indeterminate?.should be_false
  end

  it "carries all three values the owner can report" do
    b = Button.new("B", "rich-bold")
    b.toggled = Button::Toggle::On
    b.toggled.on?.should be_true
    b.toggled = Button::Toggle::Indeterminate
    b.toggled.indeterminate?.should be_true
    b.toggled.on?.should be_false
    b.toggled.off?.should be_false
  end

  it "does not let a lit button stop being clickable" do
    # ADR-0020: "pressing a lit button clears". A toggle that gated the
    # hit test would make the on state a trap -- lit, and no way to
    # unlight it.
    b = Button.new("B", "rich-bold", width: 20, height: 20)
    b.place(10, 10)
    b.toggled = Button::Toggle::On
    b.hit?(15, 15).should be_true
    b.click(15, 15).should eq("rich-bold")
    b.toggled = Button::Toggle::Indeterminate
    b.click(15, 15).should eq("rich-bold")
  end

  it "keeps toggled when it is disabled, unlike hover and press" do
    # The difference is what each state is a fact about. Hover and press
    # describe a pointer that has gone away; toggled describes the
    # document, and a greyed-out B over a bold selection is still
    # correctly lit. Clearing it here would make a disabled button lie
    # about the thing it reports.
    b = Button.new("B", "rich-bold", width: 20, height: 20)
    b.place(10, 10)
    b.hover(15, 15)
    b.press(15, 15)
    b.toggled = Button::Toggle::On
    b.enabled = false
    b.hovered?.should be_false
    b.pressed?.should be_false
    b.toggled.on?.should be_true
  end

  it "keeps toggled across clear_state, which drops gestures only" do
    b = Button.new("B", "rich-bold", width: 20, height: 20)
    b.place(10, 10)
    b.hover(15, 15)
    b.press(15, 15)
    b.toggled = Button::Toggle::Indeterminate
    b.clear_state
    b.hovered?.should be_false
    b.pressed?.should be_false
    b.toggled.indeterminate?.should be_true
  end

  it "leaves toggled alone through a whole press-release gesture" do
    # The owner sets it from the document; nothing the pointer does may
    # move it. A button that lit itself on click would be reporting its
    # own gesture back as a fact about the text.
    b = Button.new("B", "rich-bold", width: 20, height: 20)
    b.place(10, 10)
    b.toggled = Button::Toggle::On
    b.press(15, 15).should be_true
    b.toggled.on?.should be_true
    b.release(15, 15).should eq("rich-bold")
    b.toggled.on?.should be_true
  end
end
