require "./spec_helper"

# Plan 188's backlog, row "Typed footnote label collision": a `[^cite-1]` a
# person typed shadowed the first citation's footnote, and the cited line was
# lost from the export. A citation now takes the next `cite-n` the note does
# not use. Readers number footnotes by first reference, so they still see
# 1, 2, 3 (Paul, 2026-10-05: the `cite-` prefix).

private ID    = "0" * 31 + "1"
private OTHER = "0" * 31 + "2"

private def export(body : String) : String
  Burl::Citations.to_markdown_footnotes(body) do |id|
    Burl::Citations::Line.new(id == ID ? "the claim" : "the other", "Source")
  end
end

describe "a citation beside a footnote label a person typed" do
  it "leaves the typed footnote its label and takes the next one" do
    body = "Mine.[^cite-1] See,![[Source::#{ID}|x]] here.\n\n[^cite-1]: my own footnote"
    export(body).should eq(
      "Mine.[^cite-1] See,[^cite-2] here.\n\n[^cite-1]: my own footnote\n\n[^cite-2]: the claim -- Source")
  end

  it "skips every number in use, in any case, and keeps the order of citations" do
    body = "[^CITE-2] a,![[Source::#{ID}|x]] b,![[Source::#{OTHER}|y]] c.\n\n[^CITE-2]: mine"
    export(body).should eq(
      "[^CITE-2] a,[^cite-1] b,[^cite-3] c.\n\n[^CITE-2]: mine\n\n[^cite-1]: the claim -- Source\n[^cite-3]: the other -- Source")
  end

  it "does not skip a label that is only quoted in code" do
    body = "Write `[^cite-1]` so,![[Source::#{ID}|x]] here."
    export(body).should eq("Write `[^cite-1]` so,[^cite-1] here.\n\n[^cite-1]: the claim -- Source")
  end
end
