require "./spec_helper"

# BUG EXPORTKINDS (plan 285), the question half: a published page draws a
# question as burl draws it (Paul, REVIEW 1519: publishing *"should make it
# look like it does in burl"*), as a card, read-only.

private def hq_note(id : Int64, title : String, body : String) : Burl::Note
  Burl::Note.new(id: id, parent_id: nil, sort_key: "V#{id.to_s.rjust(6, '0')}", title: title,
    body: body, icon: nil, created_at: "2026-11-18T00:00:00Z",
    updated_at: "2026-11-18T00:00:00Z", format: "markdown",
    stable_id: id.to_s.rjust(32, '0'))
end

private def hq_page(notes : Array(Burl::Note), id : Int64) : String
  page = ""
  with_scratch_path(".html-export") do |directory|
    Burl::HtmlExport.write(notes, directory, "spec.burl")
    note = notes.find! { |n| n.id == id }
    page = File.read(File.join(directory, "notes", Burl::HtmlExport.filename_for(note)))
  end
  page
end

describe "Burl::HtmlExport question cards (BUG EXPORTKINDS)" do
  it "draws an answered {single} as a card: no marker, a tag, (o) on the chosen option" do
    body = "Intro.\n\n## Ship it? {single}\n\n- [ ] Yes\n- [x] Not yet\n\nAfter."
    page = hq_page([hq_note(1, "Q", body)], 1)
    page.should contain(%(<section class="burl-question">))
    page.should contain(%(<h2 id="ship-it">Ship it?<span class="burl-question-kind">pick one · answered</span></h2>))
    page.should contain(%(<li><span class="burl-question-mark">( )</span>Yes</li>))
    page.should contain(%(<li class="burl-question-chosen"><span class="burl-question-mark">(o)</span>Not yet</li>))
    page.should_not contain("{single}")
    page.should_not contain("<input")
    page.should contain("<p>Intro.</p>")
    page.should contain("<p>After.</p>")
  end

  it "draws a {multi} with [x] marks, a filled Other field and an open one" do
    body = "## Which platforms? {multi}\n\n- [x] Linux\n- [ ] macOS\n- [x] Other: FreeBSD\n\n" \
           "## And then? {multi}\n\n- [ ] More\n- [ ] Other: ___"
    page = hq_page([hq_note(1, "Q", body)], 1)
    page.should contain(%(<h2 id="which-platforms">Which platforms?<span class="burl-question-kind">pick any · answered</span></h2>))
    page.should contain(%(<li class="burl-question-chosen"><span class="burl-question-mark">[x]</span>Linux</li>))
    page.should contain(%(<li><span class="burl-question-mark">[ ]</span>macOS</li>))
    page.should contain(%(<span class="burl-question-mark">[x]</span>Other: <span class="burl-question-field">FreeBSD&nbsp;</span>))
    page.should contain(%(<h2 id="and-then">And then?<span class="burl-question-kind">pick any · open</span></h2>))
    page.should contain(%(<span class="burl-question-mark">[ ]</span>Other: <span class="burl-question-field">&nbsp;</span>))
    page.should_not contain("___")
  end

  it "tags a short answer, an open question and a closed one" do
    body = "## Release name? {single}\n\n- [x] Juniper\n\n" \
           "## Ready? {single}\n\n- [ ] Yes\n- [ ] No\n\n" \
           "## Old one {single stale}\n\n- [ ] A\n- [ ] B"
    page = hq_page([hq_note(1, "Q", body)], 1)
    page.should contain(%(Release name?<span class="burl-question-kind">short answer · answered</span>))
    page.should contain(%(Ready?<span class="burl-question-kind">pick one · open</span>))
    page.should contain(%(Old one<span class="burl-question-kind">pick one · closed</span>))
  end

  it "draws prose between the heading and the options inside the card, in place" do
    body = "## Keep it? {single}\n\nCost: one line. Buys: two.\n\n- [x] Yes\n- [ ] No\n\nRuled: yes."
    page = hq_page([hq_note(1, "Q", body)], 1)
    head = page.index!(%(<h2 id="keep-it">Keep it?<span class="burl-question-kind">pick one · answered</span></h2>))
    prose = page.index!("<p>Cost: one line. Buys: two.</p>")
    list = page.index!(%(<ul class="burl-question-options">))
    close = page.index!("</section>")
    ruled = page.index!("<p>Ruled: yes.</p>")
    (head < prose && prose < list && list < close && close < ruled).should be_true
    page.should_not contain("{single}")
  end

  it "keeps an option that opens like a list as text, and links a [[link]] in an option" do
    body = "## Which? {single}\n\n- [x] 1. Leave it as today\n- [ ] See [[Other note]]"
    page = hq_page([hq_note(1, "Q", body), hq_note(2, "Other note", "x")], 1)
    page.should contain(%(<span class="burl-question-mark">(o)</span>1. Leave it as today</li>))
    page.should_not contain("<ol")
    page.should contain(%(See <a class="burl-link burl-link--note" href="2-Other%20note.html">Other note</a>))
  end

  it "leaves a question quoted in a code fence as code (the control)" do
    body = "```\n## Ship it? {single}\n\n- [ ] Yes\n```"
    page = hq_page([hq_note(1, "Q", body)], 1)
    page.should_not contain(%(<section class="burl-question">))
    page.should contain("## Ship it? {single}")
  end

  it "leaves a plain task list, with no question heading, as cmark draws it (the control)" do
    page = hq_page([hq_note(1, "Q", "## Tasks\n\n- [ ] one\n- [x] two")], 1)
    page.should_not contain(%(<section class="burl-question">))
    page.should contain(%(<input type="checkbox" disabled="" />))
  end

  it "keeps a note's own private-use text as written, never taking it for a card (burl-support's Q1)" do
    # U+E002/E003/E004 were the sentinels' fixed code points; icon-font
    # glyphs live in this range, so a note can hold them.
    body = "\u{E002}9\u{E003}\n\n\u{E004}0\u{E003}\n\n## Ship it? {single}\n\n- [x] Yes\n- [ ] No"
    page = hq_page([hq_note(1, "Q", body)], 1)
    page.should contain("<p>\u{E002}9\u{E003}</p>")
    page.should contain("<p>\u{E004}0\u{E003}</p>")
    page.scan(%(<ul class="burl-question-options">)).size.should eq(1)
    page.scan("<section class=\"burl-question\">").size.should eq(page.scan("</section>").size)
  end

  # burl-support's LOW on EXPORTKINDS 0b264013 (plan 285): the sentinels
  # were chosen against the note's own text, and an embedded line from
  # another note is written in after. A line holding exactly card 0's
  # head sentinel under that choice -- U+E002, 0, U+E004, which this host
  # leaves free -- was drawn as a second card head. Chosen against the
  # pulled-in lines too, it is text.
  it "keeps an embedded line's private-use text as written, never taking it for a card" do
    line_id = "0000000000000000000000000000e5e1"
    body = "![[Other::#{line_id}|icon]]\n\n## Ship it? {single}\n\n- [x] Yes\n- [ ] No"
    lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("\u{E002}0\u{E004}", "markdown")}
    page = ""
    with_scratch_path(".html-export") do |directory|
      note = hq_note(1, "Q", body)
      Burl::HtmlExport.write([note], directory, "spec.burl", lines: lines)
      page = File.read(File.join(directory, "notes", Burl::HtmlExport.filename_for(note)))
    end
    page.should contain("<p>\u{E002}0\u{E004}</p>")
    page.scan("<section class=\"burl-question\">").size.should eq(1)
    page.scan(%(<ul class="burl-question-options">)).size.should eq(1)
  end

  it "leaves a question indented inside a list item to cmark, keeping the list whole (burl-support's Q2)" do
    body = "- item one\n\n  ## Inside? {single}\n\n  - [ ] A\n  - [ ] B\n\n- item two"
    page = hq_page([hq_note(1, "Q", body)], 1)
    page.should_not contain(%(<section class="burl-question">))
    # One outer list: the question's options nest inside item one, and
    # item two follows in the same list rather than a new one.
    page.should contain(%(</ul>\n</li>\n<li>\n<p>item two</p>\n</li>\n</ul>))
  end

  it "leaves a question whose option wraps onto a second line to cmark, losing no line" do
    body = "## Ship it? {single}\n\n- [ ] Yes, and\n  this continues\n- [ ] No"
    page = hq_page([hq_note(1, "Q", body)], 1)
    page.should_not contain(%(<section class="burl-question">))
    page.should contain("this continues")
  end
end
