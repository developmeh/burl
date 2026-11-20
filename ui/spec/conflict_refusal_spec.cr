require "./spec_helper"
# Everything, for `App`'s panel constants, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# Plan 284's backlog, AC restated 2026-11-20: the conflict panel's
# refusal runs past its panel when it names something too wide for a
# line. No refusal names a stable id any more; "the copy did not carry
# the bytes of FILENAME" names an attachment, and a long filename has no
# space to break at. With no window every word measures 0 px, so this
# drives the wrap with `footer_spec`'s measure (six pixels a character)
# at the panel's real text width in the narrowest supported window.

private MEASURE = ->(s : String) { s.chars.sum { |c| c == 'i' ? 2 : 6 } }

# The refusal's text width at Settings' minimum window, as
# `App#conflict_panel_bounds` and `#conflict_refusal_lines` compute it.
private def narrowest_text_width : Int32
  {Burl::UI::App::CONFLICT_MAX_W, Burl::UI::Settings::MIN_WINDOW_WIDTH - 2 * Burl::UI::App::CONFLICT_MARGIN}.min -
    2 * Burl::UI::App::CONFLICT_PAD
end

private def refusal(filename : String) : String
  # `Burl::Conflicts`' sentence, word for word (conflicts.cr's attachment arm).
  "the copy did not carry the bytes of #{filename}. Fetch them with a rehydrate " \
  "from a machine that has them, then take theirs; keeping yours works now."
end

describe Burl::UI::ConflictRefusal do
  width = narrowest_text_width
  long_name = "scan-of-the-signed-agreement-#{"0123456789" * 9}.pdf"

  it "is given a filename wider than the panel, so the check below has something to break" do
    MEASURE.call(long_name).should be > width
  end

  it "draws every line of a long-filename refusal inside the panel at the narrowest window" do
    lines = Burl::UI::ConflictRefusal.lines(refusal(long_name), width,
      Burl::UI::App::CONFLICT_REFUSAL_MAX_LINES) { |s| MEASURE.call(s) }
    lines.each { |line| MEASURE.call(line).should be <= width }
  end

  it "loses no character doing it, compared as rules.cr's invariant compares" do
    lines = Burl::UI::ConflictRefusal.lines(refusal("a-#{"x" * 80}.png"), width,
      Burl::UI::App::CONFLICT_REFUSAL_MAX_LINES) { |s| MEASURE.call(s) }
    lines.join.gsub(/\s+/, "").should eq(refusal("a-#{"x" * 80}.png").gsub(/\s+/, ""))
  end
end
