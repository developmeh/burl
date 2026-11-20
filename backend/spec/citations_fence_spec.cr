require "./spec_helper"

# Plan 188 backlog (read off source, 2026-10-05; re-read 2026-11-20): the
# Markdown export appends a citation's footnote definitions after the body,
# so a body ending inside a fence that never closes swallowed them. They
# were drawn as code, and no reader resolved `[^cite-1]`. The export now
# closes such a fence, with its own run, before the definitions.

private ID = "0" * 31 + "1"

private def export(body : String) : String
  Burl::Citations.to_markdown_footnotes(body) { |_id| Burl::Citations::Line.new("the claim", "Source") }
end

# The definition's position in `written`, and whether cmark reads it as code.
private def definition_in_code?(written : String) : Bool
  at = written.index("[^cite-1]: ").not_nil!
  Burl::MarkdownCode.inside?(Burl::MarkdownCode.ranges(written), at)
end

describe "the Markdown export's footnotes after an unclosed fence (plan 188 backlog)" do
  it "closes a backtick fence the body left open, so the definition is not code" do
    body = "Moved,![[Source::#{ID}|x]] here.\n\n```crystal\nputs 1"
    written = export(body)
    written.should eq("Moved,[^cite-1] here.\n\n```crystal\nputs 1\n```\n\n[^cite-1]: the claim -- Source")
    definition_in_code?(written).should be_false
  end

  it "closes a tilde fence with its own length" do
    body = "Moved,![[Source::#{ID}|x]] here.\n\n~~~~\ncode\n"
    written = export(body)
    written.should contain("code\n~~~~\n")
    definition_in_code?(written).should be_false
  end

  # Controls: a closed fence at the very end, and no fence, are left alone.
  it "adds nothing after a fence that is closed, even as the last line" do
    body = "Moved,![[Source::#{ID}|x]] here.\n\n```\ncode\n```"
    export(body).should eq("Moved,[^cite-1] here.\n\n```\ncode\n```\n\n[^cite-1]: the claim -- Source")
  end

  it "adds nothing to a body with no fence" do
    export("Moved,![[Source::#{ID}|x]] here.").should eq("Moved,[^cite-1] here.\n\n[^cite-1]: the claim -- Source")
  end
end
