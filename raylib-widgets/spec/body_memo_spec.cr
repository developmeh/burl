require "./spec_helper"
require "../src/raylib-widgets/body_memo"

# `BodyMemo` is the invalidation half of tickets #33/#34, so what these
# specs assert is not "the value is right" -- a memo that recomputed
# every single time would pass that -- but *which* calls recomputed and
# which did not. `hits`/`misses` exist for exactly that.
describe RaylibWidgets::BodyMemo do
  it "computes once and then hits while the buffer is untouched" do
    editor = RaylibWidgets::TextEditor.new("alpha\nbeta")
    memo = RaylibWidgets::BodyMemo(Int32, Nil).new
    calls = 0

    3.times { memo.get(editor, nil) { calls += 1; 7 }.should eq 7 }

    calls.should eq 1
    memo.hits.should eq 2
    memo.misses.should eq 1
  end

  it "misses once an edit replaces a line, and hits again after" do
    editor = RaylibWidgets::TextEditor.new("alpha\nbeta")
    memo = RaylibWidgets::BodyMemo(String, Nil).new

    memo.get(editor, nil) { |lines| lines.join('/') }.should eq "alpha/beta"
    editor.insert_char('!')
    memo.get(editor, nil) { |lines| lines.join('/') }.should eq "!alpha/beta"
    memo.get(editor, nil) { |lines| lines.join('/') }.should eq "!alpha/beta"

    memo.misses.should eq 2
    memo.hits.should eq 1
  end

  it "misses when a line is added or removed without any line's text changing" do
    # The line-count half of the check, on its own: splitting `""` in
    # two leaves both halves equal to a line that was already there, so
    # a memo comparing only the surviving objects would say nothing
    # moved.
    editor = RaylibWidgets::TextEditor.new("\n")
    memo = RaylibWidgets::BodyMemo(Int32, Nil).new

    memo.get(editor, nil) { |lines| lines.size }.should eq 2
    editor.insert_newline
    memo.get(editor, nil) { |lines| lines.size }.should eq 3
    memo.misses.should eq 2
  end

  it "misses when the key moves even though the buffer did not" do
    # The structural view's real case: a splitter drag or a font-size
    # change relays every line without touching a character.
    editor = RaylibWidgets::TextEditor.new("alpha")
    memo = RaylibWidgets::BodyMemo(Int32, Int32).new

    memo.get(editor, 100) { |_| 1 }.should eq 1
    memo.get(editor, 100) { |_| 2 }.should eq 1
    memo.get(editor, 200) { |_| 2 }.should eq 2
    memo.get(editor, 200) { |_| 3 }.should eq 2

    memo.misses.should eq 2
    memo.hits.should eq 2
  end

  it "caches a nil value rather than treating it as an empty cache" do
    # `#structured_body_lines` returns nil for "this note has no
    # structural rendering", and an empty body is precisely the case
    # that would otherwise ask cmark to parse `\"\"` sixty times a
    # second forever.
    editor = RaylibWidgets::TextEditor.new("")
    memo = RaylibWidgets::BodyMemo(String?, Nil).new
    calls = 0

    3.times { memo.get(editor, nil) { calls += 1; nil }.should be_nil }

    calls.should eq 1
    memo.primed?.should be_true
  end

  it "hands the block the very lines the key was taken from" do
    editor = RaylibWidgets::TextEditor.new("one\ntwo\nthree")
    memo = RaylibWidgets::BodyMemo(Array(String), Nil).new

    seen = memo.get(editor, nil) { |lines| lines }
    seen.should eq ["one", "two", "three"]
    # Not copies: the snapshot references the editor's own immutable
    # strings, which is what makes the identity comparison sound and
    # what keeps the snapshot from costing the buffer's bytes.
    seen[0].same?(editor.line(0)).should be_true
  end

  it "forgets on demand" do
    editor = RaylibWidgets::TextEditor.new("alpha")
    memo = RaylibWidgets::BodyMemo(Int32, Nil).new
    calls = 0

    memo.get(editor, nil) { calls += 1; 1 }
    memo.forget!
    memo.primed?.should be_false
    memo.get(editor, nil) { calls += 1; 1 }
    calls.should eq 2
  end

  it "survives undo back to a buffer it has already seen" do
    # Undo restores line strings the editor snapshotted, so the memo may
    # or may not recognise them by identity -- either answer is correct
    # as long as the *value* is. This is the spec that would fail if the
    # identity comparison were ever loosened into something that could
    # say "unchanged" about changed text.
    editor = RaylibWidgets::TextEditor.new("alpha")
    memo = RaylibWidgets::BodyMemo(String, Nil).new

    memo.get(editor, nil) { |lines| lines.join }.should eq "alpha"
    editor.insert_char('x')
    memo.get(editor, nil) { |lines| lines.join }.should eq "xalpha"
    editor.undo
    memo.get(editor, nil) { |lines| lines.join }.should eq "alpha"
  end
end
