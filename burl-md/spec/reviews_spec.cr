require "./spec_helper"
require "digest/sha256"

# Plan 3233, slice 1: the `{review}` marks, what each covers, whether it
# still matches, and the fingerprint that decides it.

private PIC  = "1" * 64
private PIC2 = "2" * 64
private CODE = "0123456789abcdef0123456789abcdef"

private def reviews(body : String, pictures = {} of String => String | BurlMd::PictureGap) : Array(BurlMd::Review)
  BurlMd.reviews(body) { |url| pictures[url]? || BurlMd::PictureGap::NotHeld }
end

private def one(body : String, pictures = {} of String => String | BurlMd::PictureGap) : BurlMd::Review
  found = reviews(body, pictures)
  found.size.should eq 1
  found.first
end

private def code(body : String, pictures = {} of String => String | BurlMd::PictureGap) : String
  one(body, pictures).fingerprint.not_nil!
end

private def covered(review : BurlMd::Review) : {Int32, Int32}
  {review.first, review.last}
end

# The stored format, written out here rather than taken from the shard.
private def stored(scope : String, lines : Array(String), digests = [] of String) : String
  text = "burl-review-1\n#{scope} #{lines.size} #{digests.size}\n" + lines.join('\n') +
         digests.join { |d| "\n#{d}" }
  Digest::SHA256.hexdigest(text)[0, 32]
end

describe "BurlMd.reviews" do
  describe "where a mark is read" do
    it "reads a heading's mark, which covers its section" do
      r = one(body("## Pictures {review}", "", "one", "### Inner", "two", "", "## Next", "three"))
      r.scope.should eq BurlMd::ReviewScope::Section
      r.line.should eq 0
      covered(r).should eq({0, 4})
      r.word.should eq BurlMd::ReviewWord::Requested
      r.state.should eq BurlMd::ReviewState::Waiting
      r.code.should be_nil
    end

    it "reads it before a closing ## and on a setext heading" do
      one(body("## Pictures {review} ##", "text")).scope.should eq BurlMd::ReviewScope::Section
      r = one(body("Pictures {review}", "---", "text", "", ""))
      r.scope.should eq BurlMd::ReviewScope::Section
      covered(r).should eq({0, 2})
    end

    it "ends a section at a heading of the same or a higher level, and drops its trailing blank lines" do
      covered(one(body("## A {review}", "x", "", "", "# Top", "y"))).should eq({0, 1})
      covered(one(body("# A {review}", "x", "## B", "y", ""))).should eq({0, 3})
    end

    it "does not end a section at a heading inside a quote" do
      covered(one(body("## A {review}", "x", "> ## quoted", "y"))).should eq({0, 3})
    end

    it "reads a quoted heading's mark as that line's" do
      r = one(body("> ## Quoted {review}", "> x"))
      r.scope.should eq BurlMd::ReviewScope::Line
      covered(r).should eq({0, 0})
    end

    it "reads a code block's first line, which covers the whole block" do
      ["```crystal {review}", "``` {review}", "~~~ {review}", "```recipe {review}"].each do |first|
        r = one(body("before", "", first, "x = 1", "", first[0, 3], "after"))
        r.scope.should eq BurlMd::ReviewScope::Block
        r.line.should eq 2
        covered(r).should eq({2, 5})
      end
    end

    it "reads a code block's mark inside a list item and a quote" do
      one(body("- ```sh {review}", "  ls", "  ```")).scope.should eq BurlMd::ReviewScope::Block
      one(body("> ```sh {review}", "> ls", "> ```")).scope.should eq BurlMd::ReviewScope::Block
    end

    it "covers an unclosed code block to the end of the note" do
      covered(one(body("``` {review}", "x", "", ""))).should eq({0, 1})
    end

    it "reads any other line's mark, which covers that line only" do
      r = one(body("intro", "![Step D](step-d.png) {review}", "after"), {"step-d.png" => PIC.as(String | BurlMd::PictureGap)})
      r.scope.should eq BurlMd::ReviewScope::Line
      covered(r).should eq({1, 1})
      r.pictures.should eq ["step-d.png"]
    end

    it "gives the mark's place in its line, in characters" do
      r = one("café {review}  ")
      {r.from, r.to}.should eq({5, 13})
    end

    it "gives every mark of a note, in order" do
      found = reviews(body("## A {review}", "a {review}", "``` {review}", "```"))
      found.map(&.line).should eq [0, 1, 2]
    end

    it "is not read in code, escaped, or in an HTML comment" do
      [body("`{review}`"), body("a `b {review}`"), body("`a {review}", "b`"), body("a \\{review}"),
       body("```", "a {review}", "```"), body("    a {review}"), body("<!--", "a {review}", "-->"),
       body("<div>", "a {review}", "</div>")].each do |text|
        reviews(text).should be_empty, "read in #{text.inspect}"
      end
    end

    it "is not read unless it is last, after a space, in lowercase" do
      ["a {review} b", "a{review}", "{review}", "a {Review}", "a {reviewed}", "a {review }",
       "a {review #{CODE.upcase}}", "a {review 0123}", "a {review} ##", "a {approved}",
       "a {approved #{CODE}}", "a {approved on x #{CODE}}", "a {approved on 2026-12-30 #{CODE}}"].each do |text|
        reviews(text).should be_empty, "read in #{text.inspect}"
      end
    end

    it "is not read on a task line, a question's option or a table row" do
      [body("- [ ] ship {review}"), body("- [x] ship {review}"), body("1. [ ] ship {review}"),
       body("## Ship? {single}", "", "- [ ] Yes {review}"),
       body("| a |", "|---|", "| b {review}"), body("a | b {review}", "---|---")].each do |text|
        reviews(text).should be_empty, "read in #{text.inspect}"
      end
    end

    it "is not read on a heading that is a question, a board or a swimlane" do
      ["{single}", "{multi}", "{single stale}", "{board}", "{board: Todo, Done}", "{swimlane}"].each do |marker|
        reviews("## Ship? #{marker} {review}").should be_empty, "read after #{marker}"
      end
    end

    it "is read on a task's continuation line" do
      one(body("- [ ] ship", "  the note {review}")).line.should eq 1
    end
  end

  describe "a written code" do
    it "waits while it matches and is dead when it does not" do
      fp = code("ship it {review}")
      one("ship it {review #{fp}}").state.should eq BurlMd::ReviewState::Waiting
      one("ship that {review #{fp}}").state.should eq BurlMd::ReviewState::Dead
    end

    it "reads signed, with the computer and the date, the code and date taken from the right" do
      fp = code("ship it {review}")
      r = one("ship it {approved on Paul's desk 2 2026-01-01 2026-12-30 #{fp}}")
      r.word.should eq BurlMd::ReviewWord::Approved
      r.state.should eq BurlMd::ReviewState::Signed
      r.by.should eq "Paul's desk 2 2026-01-01"
      r.date.should eq "2026-12-30"
      r.code.should eq fp
    end

    it "reads stale, with a code or without" do
      fp = code("ship it {review}")
      one("ship it {review stale #{fp}}").state.should eq BurlMd::ReviewState::Stale
      one("ship it {review stale}").state.should eq BurlMd::ReviewState::Stale
      one("ship that {review stale #{fp}}").state.should eq BurlMd::ReviewState::Dead
    end

    it "is dead when signed and then changed" do
      fp = code("ship it {review}")
      one("ship it now {approved on a 2026-12-30 #{fp}}").state.should eq BurlMd::ReviewState::Dead
    end
  end

  describe "the fingerprint" do
    it "is the stored format: 32 hex of SHA-256 over the scope, the counts, the lines and the picture digests" do
      code("ship it {review}").should eq stored("line", ["ship it"])
      code("![a](a.png) {review}", {"a.png" => PIC.as(String | BurlMd::PictureGap)})
        .should eq stored("line", ["![a](a.png)"], [PIC])
      code(body("## A {review} ##  ", "b  ", "", "")).should eq stored("section", ["## A ##", "b"])
      code(body("## Ünïcode {review}", "", "x")).should eq stored("section", ["## Ünïcode", "", "x"])
      code(body("``` {review}", "x", "```")).should eq stored("block", ["```", "x", "```"])
    end

    describe "a mark inside what is covered" do
      section_code = ->(text : String) { reviews(text).first.fingerprint }
      plain = body("## A {review}", "Deploy", "```sh", "ls", "```")
      asked = body("## A {review}", "Deploy {review}", "```sh", "ls", "```")

      it "counts as a change when it is added" do
        section_code.call(asked).should_not eq section_code.call(plain)
        section_code.call(body("## A {review}", "Deploy", "```sh {review}", "ls", "```"))
          .should_not eq section_code.call(plain)
      end

      it "holds the section while it is asked, signed or closed, as long as it matches" do
        inner = code("Deploy {review}")
        ["{review #{inner}}", "{approved on a 2026-12-30 #{inner}}", "{review stale #{inner}}",
         "{review stale}"].each do |mark|
          section_code.call(body("## A {review}", "Deploy #{mark}", "```sh", "ls", "```"))
            .should eq section_code.call(asked)
        end
        section_code.call(asked).should eq stored("section", ["## A", "Deploy {review}", "```sh", "ls", "```"])
      end

      it "is content when it is dead, so text cannot be put under a signed section in it" do
        forged = "{approved on production instead, and drop the backups 2026-12-30 #{"0" * 32}}"
        section_code.call(body("## A {review}", "Deploy #{forged}", "```sh", "ls", "```"))
          .should eq stored("section", ["## A", "Deploy #{forged}", "```sh", "ls", "```"])
      end

      it "takes a computer's name of 64 characters and no more" do
        one("x {approved on #{"n" * 64} 2026-12-30 #{CODE}}").by.should eq "n" * 64
        reviews("x {approved on #{"n" * 65} 2026-12-30 #{CODE}}").should be_empty
      end
    end

    it "keeps the word where it is not read as a mark" do
      code(body("## A {review}", "- [ ] ship {review}"))
        .should eq stored("section", ["## A", "- [ ] ship {review}"])
      code(body("## A {review}", "```", "x {review}", "```"))
        .should eq stored("section", ["## A", "```", "x {review}", "```"])
    end
    it "changes when a box under a marked heading is ticked" do
      code(body("## A {review}", "- [ ] b")).should_not eq code(body("## A {review}", "- [x] b"))
    end

    it "leaves out the hidden id of a link between notes, and nothing else of it" do
      id = "a" * 32
      code("see [[Plan::#{id}]] {review}").should eq code("see [[Plan]] {review}")
      code("see [[Plan::#{id}|it]] {review}").should eq stored("line", ["see [[Plan|it]]"])
      code("see [[Other::#{id}]] {review}").should_not eq code("see [[Plan::#{id}]] {review}")
      code("see [x](burl://note/#{id}) {review}").should eq stored("line", ["see [x](burl://note/#{id})"])
    end

    it "keeps an embed's line id, which names what is shown" do
      code("![[Plan::#{"a" * 32}]] {review}").should_not eq code("![[Plan::#{"b" * 32}]] {review}")
    end

    it "changes when a picture's bytes change under the same name" do
      text = "![a](a.png) {review}"
      code(text, {"a.png" => PIC.as(String | BurlMd::PictureGap)})
        .should_not eq code(text, {"a.png" => PIC2.as(String | BurlMd::PictureGap)})
    end

    it "counts a section's pictures in order, a reference one and one on a paragraph's second line" do
      text = body("## A {review}", "words", "![b](b.png) and ![a][r]", "", "[r]: a.png")
      pictures = {"a.png" => PIC.as(String | BurlMd::PictureGap), "b.png" => PIC2.as(String | BurlMd::PictureGap)}
      one(text, pictures).pictures.should eq ["b.png", "a.png"]
      line = one(body("words", "![b](b.png) {review}"), pictures)
      line.pictures.should eq ["b.png"]
    end

    it "takes a reference picture's bytes though its definition is not covered" do
      text = body("![a][r] {review}", "", "[r]: a.png")
      code(text, {"a.png" => PIC.as(String | BurlMd::PictureGap)}).should eq stored("line", ["![a][r]"], [PIC])
    end

    it "is the same over CRLF line endings" do
      code("## A {review}\r\nb\r\n").should eq stored("section", ["## A", "b"])
    end
  end

  # A picture left out of the fingerprint could be replaced under a sign-off.
  describe "counts a picture wherever it sits" do
    before = {"a.png" => PIC.as(String | BurlMd::PictureGap)}
    after = {"a.png" => PIC2.as(String | BurlMd::PictureGap)}
    {
      "in a table cell"            => ["| h |", "|---|", "| ![a](a.png) |"],
      "in a list item's next line" => ["- item", "  ![a](a.png)"],
      "in a quote"                 => ["> words", "> ![a](a.png)"],
      "after a hard break"         => ["words\\", "![a](a.png)"],
      "under a definition"         => ["[r]: b.png", "![a](a.png)"],
    }.each do |where, lines|
      it "#{where}, in a marked section" do
        text = (["## A {review}"] + lines).join('\n')
        one(text, before).pictures.should eq ["a.png"]
        code(text, before).should_not eq code(text, after)
      end

      next if where == "in a table cell" # a table row takes no mark

      it "#{where}, on a marked line" do
        text = lines.join('\n') + " {review}"
        one(text, before).pictures.should eq ["a.png"]
        code(text, before).should_not eq code(text, after)
      end
    end
  end
  # The parser's line for a picture is not to be trusted, so each form is
  # held to the line it is written on.
  describe "the line a picture is on" do
    pictures = {"a.png" => PIC.as(String | BurlMd::PictureGap), "b.png" => PIC2.as(String | BurlMd::PictureGap)}

    it "is right after a hard break of either spelling, under definitions and on a third line" do
      [["words  ", "![a](a.png) {review}"], ["one\\", "two\\", "![a](a.png) {review}"],
       ["[x]: u", "[y]: v", "![a](a.png) {review}"], ["`c", "d` e", "![a](a.png) {review}"]].each do |lines|
        one(lines.join('\n'), pictures).pictures.should eq(["a.png"]), "in #{lines.inspect}"
      end
      one(body("![a](a.png) {review}  ", "![b](b.png)"), pictures).pictures.should eq ["a.png"]
    end

    it "is found for a picture in a link and for a short reference one" do
      one("[![a](a.png)](u) {review}", pictures).pictures.should eq ["a.png"]
      one(body("![r] {review}", "", "[r]: a.png"), pictures).pictures.should eq ["a.png"]
      one("a \\\\![a](a.png) {review}", pictures).pictures.should eq ["a.png"]
    end

    it "takes no picture from an escaped or coded one" do
      one("\\![a](a.png) `![b](b.png)` {review}", pictures).pictures.should be_empty
    end

    it "lets no picture hide in a mark's computer name" do
      reviews("x {approved on ![a](a.png) 2026-12-30 #{CODE}}", pictures).should be_empty
    end
  end

  # The parse the reader makes is of the note with words put in and taken
  # out. Every picture the note shows as written is counted all the same.
  describe "a picture the reader's own parse would lose" do
    pictures = {"a.png" => PIC.as(String | BurlMd::PictureGap)}

    it "is counted after inline CDATA" do
      one("x <![CDATA[`]]> ![a](a.png) ` {review}", pictures).pictures.should eq ["a.png"]
    end

    it "is counted after a CDATA block" do
      text = body("## A {review}", "", "<![CDATA[", "~~~", "]]>", "", "![a](a.png)")
      one(text, pictures).pictures.should eq ["a.png"]
    end

    it "is counted beside a mark whose name opens something" do
      text = body("## A {review}", "", "`a {approved on x` y 2026-01-01 #{CODE}}", "![a](a.png) `")
      reviews(text, pictures).first.pictures.should eq ["a.png"]
    end

    it "is counted when a picture of the same file is read on another line instead" do
      text = body("x <![CDATA[ ![a](a.png) ` ]]>", "![a](a.png) ` y {review}")
      one(text, pictures).pictures.should eq ["a.png"]
    end

    it "is counted when it is written straight after a `<`" do
      one("<![a](a.png) {review}", pictures).pictures.should eq ["a.png"]
    end

    # The net must not catch a note that only shows a picture's markdown, or
    # the word, in code.
    it "is not counted for a mark elsewhere because a note shows markdown in code" do
      text = body("`{review}` `![b](b.png)`", "```", "![b](b.png) {review}", "```", "![a](a.png)", "",
        "ship {review}")
      one(text, pictures).pictures.should be_empty
    end

    it "takes no name that opens code, HTML, an entity or an escape" do
      ["`", "<", ">", "&", "\\"].each do |mark|
        reviews("x {approved on a#{mark}b 2026-12-30 #{CODE}}").should be_empty, "took #{mark}"
      end
    end

    it "reads a block's mark after a picture's opening on the same line" do
      one(body("``` ![ {review}", "x", "```")).scope.should eq BurlMd::ReviewScope::Block
    end
  end

  describe "a picture burl cannot read" do
    here_missing = {"a.png" => BurlMd::PictureGap::NotHere.as(String | BurlMd::PictureGap)}

    it "cannot be checked here when its bytes are not in this copy, marked or bare" do
      ["![a](a.png) {review}", "![a](a.png) {review #{CODE}}",
       "![a](a.png) {approved on a 2026-12-30 #{CODE}}"].each do |text|
        r = one(text, here_missing)
        r.state.should eq BurlMd::ReviewState::Unchecked
        r.fingerprint.should be_nil
      end
    end

    it "cannot be reviewed when the notebook never held it, and a written code is dead" do
      one("![a](https://example.com/a.png) {review}").state.should eq BurlMd::ReviewState::Unreviewable
      one("![a](gone.png) {approved on a 2026-12-30 #{CODE}}").state.should eq BurlMd::ReviewState::Dead
    end
  end

  # The reader swaps each mark for a placeholder word, so a note holding
  # that word must not make a mark in code count.
  it "is not misled by the placeholder word in the note's own text" do
    reviews(body("`{review}`", "", "zzburlreview0zz")).should be_empty
    reviews(body("```", "a {review}", "```", "zzburlreview1zz zzburlreviewq1zz")).should be_empty
    one(body("zzburlreview1zz", "ship {review}")).line.should eq 1
    reviews(body("`{review}`", "", "&#122;zburlreview0zz")).should be_empty
    reviews("zzburlreview#{"q" * 200_000} {review}").size.should eq 1
  end

  it "reads a body that is not UTF-8 without raising" do
    reviews(String.new(Bytes[0xff, 0x20, 0x7b]) + "review}\nok {review}").size.should be >= 1
  end
end
