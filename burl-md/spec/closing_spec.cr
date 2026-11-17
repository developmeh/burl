require "./spec_helper"

# Plan 1303, slice 2: the one line edit that closes a question as stale
# or reopens it. Each heading shape here is one burl-support named as a
# way a careless edit lands in the wrong place (break pass, 2026-11-16,
# F6 and F7).

private def close(body : String, stale : Bool = true) : String
  BurlMd.apply(body, BurlMd.mark_stale(body, only_question(body), stale))
end

describe "BurlMd.mark_stale (plan 1303)" do
  it "adds stale to the marker, one line, and nothing else" do
    body = body("## Ship it? {single}", "", "- [ ] Yes", "- [ ] No")
    edits = BurlMd.mark_stale(body, only_question(body), true)
    edits.size.should eq 1
    {edits.first.line, edits.first.before, edits.first.after}
      .should eq({0, "## Ship it? {single}", "## Ship it? {single stale}"})
    only_question(close(body)).state.should eq BurlMd::State::Stale
  end

  it "removes it again, back to the line it was" do
    body = body("## Which? {multi}", "", "- [ ] A", "- [ ] B")
    closed = close(body)
    closed.lines.first.should eq "## Which? {multi stale}"
    close(closed, false).should eq body
    only_question(close(closed, false)).state.should eq BurlMd::State::Unanswered
  end

  it "makes no edit when the marker already says so" do
    stale = body("## Ship it? {single stale}", "", "- [ ] Yes", "- [ ] No")
    BurlMd.mark_stale(stale, only_question(stale), true).should be_empty
    open = body("## Ship it? {single}", "", "- [ ] Yes", "- [ ] No")
    BurlMd.mark_stale(open, only_question(open), false).should be_empty
  end

  it "edits the marker, not the same words earlier in the title" do
    body = body("## Why {single} beats {multi} {single}", "", "- [ ] Yes", "- [ ] No")
    close(body).lines.first.should eq "## Why {single} beats {multi} {single stale}"
    only_question(close(body)).title.should eq "Why {single} beats {multi}"
  end

  it "keeps a closing ##, trailing spaces and a carriage return" do
    close(body("## Ship it? {single} ##", "", "- [ ] Yes", "- [ ] No")).lines.first
      .should eq "## Ship it? {single stale} ##"
    close(body("## Ship it? {single}   ", "", "- [ ] Yes", "- [ ] No")).lines.first
      .should eq "## Ship it? {single stale}   "
    crlf = close("## Ship it? {single}\r\n\r\n- [ ] Yes\r\n- [ ] No\r")
    crlf.split('\n').first.should eq "## Ship it? {single stale}\r"
    only_question(crlf).state.should eq BurlMd::State::Stale
  end

  it "edits the marker's line of a heading wrapped over two lines, not its first" do
    body = body("Ship it", "now? {single}", "---", "", "- [ ] Yes", "- [ ] No")
    question = only_question(body)
    {question.line, question.marker_line}.should eq({0, 1})
    edits = BurlMd.mark_stale(body, question, true)
    edits.map(&.line).should eq [1]
    close(body).split('\n')[0, 2].should eq ["Ship it", "now? {single stale}"]
  end

  it "closes an answered question's inert word as well as an open one's" do
    answered = body("## Ship it? {single stale}", "", "- [x] Yes", "- [ ] No")
    question = only_question(answered)
    question.state.should eq BurlMd::State::Answered
    close(answered, false).lines.first.should eq "## Ship it? {single}"
  end

  it "refuses when the marker line has changed since the question was read" do
    body = body("## Ship it? {single}", "", "- [ ] Yes", "- [ ] No")
    question = only_question(body)
    moved = body.sub("{single}", "{multi}")
    expect_raises(BurlMd::Stale, /no longer ends in \{single\}/) do
      BurlMd.mark_stale(moved, question, true)
    end
  end
end
