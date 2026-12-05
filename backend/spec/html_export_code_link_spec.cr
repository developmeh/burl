require "./spec_helper"

# Plan 285 backlog (re-read by burl-android, 2026-11-20): a `[[link]]`
# inside code leaves a sentinel in the markdown, two private-use characters
# around a number, and the anchor is put back in its place after cmark
# (#583). The sentinel was fixed at U+E000/U+E001 and the number was read
# with no guard (`anchors[$1.to_i]`), so a body holding text of that shape
# either raised (a number past the anchors) or was turned into a link it
# never was (a number of a real anchor). U+E000-U+F8FF is where icon fonts
# keep their glyphs, so pasted text can hold either. It now takes the
# question cards' remedy (burl-support's Q1): sentinels picked per note
# from code points its text does not hold, and a number with no anchor
# left as written.

private def cl_note(id : Int64, title : String, body : String) : Burl::Note
  Burl::Note.new(id: id, parent_id: nil, sort_key: "V#{id.to_s.rjust(6, '0')}", title: title,
    body: body, icon: nil, created_at: "2026-11-20T00:00:00Z",
    updated_at: "2026-11-20T00:00:00Z", format: "markdown",
    stable_id: id.to_s.rjust(32, '0'))
end

private def cl_page(notes : Array(Burl::Note), id : Int64,
                    lines = {} of String => Burl::HtmlExport::EmbeddedLine) : String
  page = ""
  with_scratch_path(".html-export") do |directory|
    Burl::HtmlExport.write(notes, directory, "spec.burl", lines: lines)
    note = notes.find! { |n| n.id == id }
    page = File.read(File.join(directory, "notes", Burl::HtmlExport.filename_for(note)))
  end
  page
end

private TARGET = "2".rjust(32, '0')
# A real link in code, so the page has an anchor to put back.
private CODE   = "Span `[[Target::#{TARGET}]]` here."
private ANCHOR = %(<a class="burl-link burl-link--note" href="2-Target.html">[[Target]]</a>)

describe "Burl::HtmlExport's code-link sentinels (plan 285 backlog)" do
  it "writes text shaped like a sentinel with a number past the anchors as written, and does not raise" do
    stray = "\u{E000}7\u{E001}"
    page = cl_page([cl_note(1_i64, "Host", "#{CODE}\n\nAn icon: #{stray} end."), cl_note(2_i64, "Target", "")], 1_i64)
    page.should contain(ANCHOR) # the fixture fired: a real code link was put back
    page.should contain(stray)
  end

  # The quieter half: a stray sentinel whose number is a real anchor's must
  # not become a second copy of that link.
  it "writes text shaped like a real anchor's sentinel as written, not as a link" do
    stray = "\u{E000}0\u{E001}"
    page = cl_page([cl_note(1_i64, "Host", "#{CODE}\n\nAn icon: #{stray} end."), cl_note(2_i64, "Target", "")], 1_i64)
    page.scan(ANCHOR).size.should eq(1)
    page.should contain(stray)
  end

  # The route burl-android named: the text arrives in an embedded line from
  # another note, beside the page's own code link.
  it "writes an embedded line holding sentinel-shaped text as written" do
    line_id = "0" * 30 + "e1"
    lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("quoted \u{E000}5\u{E001} glyph", "markdown")}
    body = "#{CODE}\n\n![[Source::#{line_id}|q]]"
    page = cl_page([cl_note(1_i64, "Host", body), cl_note(2_i64, "Target", "")], 1_i64, lines)
    page.should contain(ANCHOR)
    page.should contain("quoted \u{E000}5\u{E001} glyph") # the embed fired, and its text is as written
  end

  # The question cards draw each option through the same put-back, one
  # option at a time, so the stray text shares an option with a code link
  # (with none, that option has no anchors and nothing is put back).
  it "writes a question option holding sentinel-shaped text as written" do
    body = "## Pick? {single}\n\n- [ ] use `[[Target::#{TARGET}]]` or the icon \u{E000}3\u{E001}\n- [ ] neither"
    page = cl_page([cl_note(1_i64, "Host", body), cl_note(2_i64, "Target", "")], 1_i64)
    page.should contain(ANCHOR)
    page.should contain("the icon \u{E000}3\u{E001}")
  end

  # A citation's footnote writes the cited line's note title into the same
  # markdown. A title shaped like the sentinels the export would otherwise
  # pick (U+F8FF and U+F8FE are the first it tries; U+F8FF is what a Mac
  # types for Option-Shift-K) stays a title, not a link.
  it "writes a cited note's title shaped like a sentinel as written" do
    line_id = "0" * 30 + "c1"
    title = "\u{F8FF}0\u{F8FE}"
    lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("the claim", "markdown", 3_i64)}
    body = "#{CODE}\n\nThe count moved,![[Src::#{line_id}|x]] here."
    page = cl_page([cl_note(1_i64, "Host", body), cl_note(2_i64, "Target", ""), cl_note(3_i64, title, "the claim")], 1_i64, lines)
    page.should contain("the claim") # the fixture fired: the citation's footnote was written
    page.scan(ANCHOR).size.should eq(1)
    page.should contain(title)
  end
end
