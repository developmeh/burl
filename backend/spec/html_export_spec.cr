require "./spec_helper"

# What this file has to prove is narrower and more specific than
# "HTML came out": an exported page is only useful if its links go
# somewhere real, so most of the assertions below are about `href`s and
# about the cases where there deliberately is no `href` at all.
#
# There is no HTML parser here on purpose. The export's whole promise is
# that the bytes on disk are a self-contained page a browser opens, so
# the assertions read those bytes -- a spec that parsed the output into
# a DOM and asked it questions would be proving something about the
# parser's tolerance rather than about the file.

# A note as it comes out of `Notes`, without needing a database for the
# cases that are purely about rendering.
private def note(id : Int64, title : String, body : String = "",
                 parent_id : Int64? = nil, format : String = "markdown",
                 sort_key : String = "V111111") : Burl::Note
  Burl::Note.new(id: id, parent_id: parent_id, sort_key: sort_key, title: title,
    body: body, icon: nil, created_at: "2026-08-11T00:00:00Z",
    updated_at: "2026-08-11T00:00:00Z", format: format,
    stable_id: fixture_stable_id(id))
end

# A fixture note's `stable_id`, derived from its rowid rather than random:
# these notes never reach a database, and a fixture whose identities
# changed per run would make a failure here impossible to read twice.
#
# Its own method because the bound-link specs below have to write one
# into a link's text, and a `[[Title::id]]` only parses as bound when the
# id is exactly 32 lowercase hex characters -- so what they type and what
# the fixture carries have to agree character for character, from one
# place.
private def fixture_stable_id(id : Int64) : String
  id.to_s.rjust(32, '0')
end

private def export(notes : Array(Burl::Note), &)
  with_scratch_path(".html-export") do |directory|
    Burl::HtmlExport.write(notes, directory, "spec.burl")
    yield directory
  end
end

private def read_page(directory : String, filename : String) : String
  File.read(File.join(directory, "notes", filename))
end

describe Burl::HtmlExport do
  describe "the pages it writes" do
    it "writes an index plus one page per note" do
      export([note(1_i64, "Root"), note(2_i64, "Child", parent_id: 1_i64)]) do |dir|
        File.exists?(File.join(dir, "index.html")).should be_true
        Dir.children(File.join(dir, "notes")).sort.should eq(["1-Root.html", "2-Child.html"])
      end
    end

    it "nests the index by parent, and treats an unexported parent as a root" do
      notes = [
        note(1_i64, "Root"),
        note(2_i64, "Child", parent_id: 1_i64),
        # Parent 99 is not in the export -- the shape a subtree export
        # has at its own top.
        note(3_i64, "Orphan", parent_id: 99_i64),
      ]
      export(notes) do |dir|
        index = File.read(File.join(dir, "index.html"))
        index.should contain(%(<a class="burl-link burl-link--note" href="notes/1-Root.html">Root</a>))
        index.should contain(%(<a class="burl-link burl-link--note" href="notes/3-Orphan.html">Orphan</a>))
        # The child is one list deeper than its parent, which is the
        # only structural claim the index makes.
        root_at = index.index(%(<a class="burl-link burl-link--note" href="notes/1-Root.html">Root</a>)).not_nil!
        child_at = index.index(%(<a class="burl-link burl-link--note" href="notes/2-Child.html">Child</a>)).not_nil!
        index[root_at...child_at].should contain("<ul class=\"burl-tree\">")
      end
    end

    it "inlines the stylesheet in every page and links no external asset" do
      export([note(1_i64, "Root")]) do |dir|
        [File.read(File.join(dir, "index.html")), read_page(dir, "1-Root.html")].each do |page|
          page.should contain("<style>")
          page.should contain("--burl-code-paper")
          # The two ways a page could reach off-disk. Neither may appear.
          page.should_not contain("<link")
          page.should_not contain("http://")
          page.should_not contain("https://")
        end
      end
    end
  end

  describe "wikilinks" do
    it "turns a resolved [[link]] into an anchor at the target's own page" do
      notes = [note(1_i64, "Root", "see [[Storage engine]] for more"),
               note(7_i64, "Storage engine", "the engine")]
      export(notes) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain(%(<a class="burl-link burl-link--note" href="7-Storage%20engine.html">Storage engine</a>))
        File.exists?(File.join(dir, "notes", "7-Storage engine.html")).should be_true
      end
    end

    it "uses the label, not the target, as the link text" do
      notes = [note(1_i64, "Root", "see [[Storage engine|the notes]]"),
               note(7_i64, "Storage engine")]
      export(notes) do |dir|
        read_page(dir, "1-Root.html")
          .should contain(%(<a class="burl-link burl-link--note" href="7-Storage%20engine.html">the notes</a>))
      end
    end

    it "leaves a dangling [[link]] as plain text" do
      export([note(1_i64, "Root", "a typo: [[Stroage engine]]")]) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("[[Stroage engine]]")
        # The real assertion: nothing anchored. A dangling link that
        # rendered as an `<a href>` would point at a file that does not
        # exist, which is worse than plain text.
        page.should_not contain("<a class=\"burl-link burl-link--note\" href=\"1-Stroage")
        page.should_not contain("Stroage engine.html")
      end
    end

    it "leaves a link to a note outside the export as plain text" do
      # Both notes exist in the database; only one is in this export.
      # Same output as a dangling link, because from the export's point
      # of view they are the same thing.
      export([note(1_i64, "Root", "see [[Storage engine]]")]) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("[[Storage engine]]")
        page.should_not contain("Storage%20engine.html")
      end
    end

    it "resolves case-insensitively, oldest note wins" do
      notes = [note(1_i64, "Root", "[[storage ENGINE]]"),
               note(7_i64, "Storage engine"),
               note(9_i64, "STORAGE ENGINE")]
      export(notes) do |dir|
        read_page(dir, "1-Root.html").should contain(%(href="7-Storage%20engine.html"))
      end
    end

    # Ticket #278. "Case-insensitively" above names exactly one rule:
    # `LinkIdentity.resolution_key`, the ASCII-only fold SQLite's NOCASE
    # applies and `Notes#resolve_title` judges candidates by. The export
    # used to fold with Crystal's `String#downcase` instead -- a Unicode
    # fold that agrees with NOCASE on every ASCII title and parts
    # company on the accented ones, so every assertion here is
    # non-ASCII, and every one of them passed for the wrong reason
    # before. An export whose links resolve differently from the app's
    # is a document promising anchors the app itself calls dangling.
    it "folds ASCII case only, exactly as link resolution does" do
      # Two notes the app keeps distinct -- `resolve_title` does not
      # match `école` against `École` -- so the export owes them two
      # pages, and must send each link to the note actually spelled
      # that way. `#downcase` merged the pair and pointed both links at
      # the lower id.
      notes = [note(1_i64, "Root", "[[École]] and [[école]]"),
               note(3_i64, "école"),
               note(5_i64, "École")]
      export(notes) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain(%(href="5-%C3%89cole.html"))
        page.should contain(%(href="3-%C3%A9cole.html"))
      end
    end

    it "leaves a link dangling when only the other Unicode case exists" do
      # The other half, and the one a reader of the export would be
      # misled by: nothing here is called `école`, so the app resolves
      # `[[école]]` to nothing and the export must too. Under
      # `#downcase` this anchored to `École`.
      export([note(1_i64, "Root", "see [[école]]"), note(5_i64, "École")]) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("[[école]]")
        page.should_not contain("cole.html")
      end
    end

    it "links from a plain-format body too, with the source escaped" do
      notes = [note(1_i64, "Root", "1 < 2 & see [[Target]]", format: "plain"),
               note(4_i64, "Target")]
      export(notes) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("<pre class=\"burl-source\">")
        page.should contain("1 &lt; 2 &amp; see ")
        page.should contain(%(<a class="burl-link burl-link--note" href="4-Target.html">Target</a>))
      end
    end

    it "escapes a dangling link's own text in a non-markdown body" do
      export([note(1_i64, "Root", "[[a<b>c]]", format: "todotxt")]) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("[[a&lt;b&gt;c]]")
        page.should_not contain("<b>")
      end
    end
  end

  # Ticket #57. A bound link (`[[Text::id]]`, ADR-0016 part 2) carries
  # the answer with it, and the export used to ignore it and ask the
  # text half instead -- so a link written before its target was renamed
  # resolved everywhere in the app and came out of the export as literal
  # text. Silent, and on pages already shared.
  describe "bound wikilinks" do
    it "resolves by id even when the link's text is a title nothing carries" do
      # The shape a rename leaves behind: the link still says "Old
      # name", the note it names is now called "Storage engine". This is
      # the exact case that used to export as plain text.
      notes = [note(1_i64, "Root", "see [[Old name::#{fixture_stable_id(7_i64)}]] for more"),
               note(7_i64, "Storage engine")]
      export(notes) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain(%(<a class="burl-link burl-link--note" href="7-Storage%20engine.html">Old name</a>))
        # The bug's signature: the link left as prose rather than
        # anchored.
        page.should_not contain("[[Old name")
        # The id is machinery and is never displayed, anchored or not.
        page.should_not contain(fixture_stable_id(7_i64))
      end
    end

    it "leaves a bound link to a note outside the export as plain text" do
      # The scope restriction, which the id index has to keep as much as
      # the title index does: the target exists in the database and is
      # not in this export, so there is no file to point at.
      export([note(1_i64, "Root", "see [[Storage engine::#{fixture_stable_id(7_i64)}]]")]) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("[[Storage engine]]")
        page.should_not contain("<a class=\"burl-link burl-link--note\" href=\"7-")
        page.should_not contain(fixture_stable_id(7_i64))
      end
    end

    it "does not fall back to the title when the bound id is outside the export" do
      # The regression the fix could most easily introduce, and the
      # reason `Site#resolve` mirrors `Notes#resolve_ref`'s "by id and
      # only by id". Note 3 is called exactly what the link says, and is
      # *not* what the link names -- anchoring at it would point a
      # reader at the wrong note while looking entirely correct.
      notes = [note(1_i64, "Root", "see [[Storage engine::#{fixture_stable_id(7_i64)}]]"),
               note(3_i64, "Storage engine")]
      export(notes) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("[[Storage engine]]")
        page.should_not contain("3-Storage%20engine.html\">Storage engine</a>")
      end
    end

    it "resolves an unbound link beside a bound one, by title" do
      # Older bodies carry no id at all, and nothing about the id path
      # may cost them their title lookup.
      notes = [note(1_i64, "Root", "[[Old name::#{fixture_stable_id(7_i64)}]] and [[Plain]]"),
               note(7_i64, "Storage engine"),
               note(4_i64, "Plain")]
      export(notes) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain(%(<a class="burl-link burl-link--note" href="7-Storage%20engine.html">Old name</a>))
        page.should contain(%(<a class="burl-link burl-link--note" href="4-Plain.html">Plain</a>))
      end
    end

    it "keeps a bound link's label, and works in a non-markdown body" do
      body = "[[Old name::#{fixture_stable_id(7_i64)}|the notes]]"
      notes = [note(1_i64, "Root", body, format: "plain"),
               note(7_i64, "Storage engine")]
      export(notes) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain(%(<a class="burl-link burl-link--note" href="7-Storage%20engine.html">the notes</a>))
        page.should_not contain(fixture_stable_id(7_i64))
      end
    end
  end

  # Plan note 188, slice 2: an embed exports as its line's text, at depth
  # one. `LINE` stands for a line id; the lines are handed in as plain
  # values, the way `Database#export_html` looks them up.
  describe "embeds" do
    line_id = "00000000000000000000000000000188"
    nested_id = "000000000000000000000000000188a1"

    it "substitutes the line's text for the reference, rendered as markdown" do
      body = "Cited:\n\n![[Source::#{line_id}|the claim]]"
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("A **bold** claim", "markdown")}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body)], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.should contain("A <strong>bold</strong> claim")
        page.should_not contain("the claim")
        page.should_not contain(line_id)
      end
    end

    it "leaves a missing line's reference as its literal, as before" do
      # The absence control: the same body with no line handed in.
      body = "![[Source::#{line_id}|the claim]]"
      export([note(1_i64, "Host", body)]) do |dir|
        page = read_page(dir, "1-Host.html")
        page.should contain("![[Source|the claim]]")
        page.should_not contain(line_id)
      end
    end

    it "expands one level only: an embed inside the line stays its literal" do
      body = "![[Source::#{line_id}]]"
      lines = {line_id   => Burl::HtmlExport::EmbeddedLine.new("see ![[Deeper::#{nested_id}|deeper]] and [[Kid]]", "markdown"),
               nested_id => Burl::HtmlExport::EmbeddedLine.new("NEVER DRAWN", "markdown")}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Kid")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.should contain("![[Deeper|deeper]]")
        page.should_not contain("NEVER DRAWN")
        # The line's own plain link is still a link.
        page.should contain(%(<a class="burl-link burl-link--note" href="2-Kid.html">Kid</a>))
      end
    end

    it "keeps a non-markdown line's brackets from reading as a link" do
      body = "![[Source::#{line_id}]]"
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("(A) call [the] office", "todotxt")}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body)], dir, "spec.burl", lines: lines)
        read_page(dir, "1-Host.html").should contain("(A) call [the] office")
      end
    end

    it "substitutes into a non-markdown host's source, escaped" do
      body = "x ![[Source::#{line_id}]] y"
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("a <b> line", "markdown")}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body, format: "plain")], dir, "spec.burl", lines: lines)
        read_page(dir, "1-Host.html").should contain("x a &lt;b&gt; line y")
      end
    end
  end

  # Plan note 188, slice 6: an embed INSIDE a sentence is a citation, and
  # exports as a GFM footnote -- `[^n]` where it sits and a definition at
  # the foot holding the line and a link to its note (frame C2's callout;
  # Paul, via the coordinator, 2026-09-26: export is in the slice).
  describe "citations" do
    line_id = "00000000000000000000000000000188"
    other_id = "00000000000000000000000000000189"

    it "writes an inline reference as a numbered footnote with the line and its source" do
      body = "The count moved,![[Source::#{line_id}|the claim]] and more."
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("A **bold** claim", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Source")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.should contain(%(The count moved,<sup class="footnote-ref"><a href="#fn-cite-1" id="fnref-cite-1" data-footnote-ref>1</a></sup>))
        page.should contain(%(<section class="footnotes"))
        page.should contain("A <strong>bold</strong> claim")
        page.should contain(%(<a class="burl-link burl-link--note" href="2-Source.html">Source</a>))
        page.should_not contain("the claim")
        page.should_not contain(line_id)
      end
    end

    it "gives the same line cited twice one number and one definition" do
      body = "First,![[Source::#{line_id}|one]] then,![[Source::#{line_id}|two]] and ![[Other::#{other_id}|x]] too."
      lines = {line_id  => Burl::HtmlExport::EmbeddedLine.new("the claim", "markdown", 2_i64),
               other_id => Burl::HtmlExport::EmbeddedLine.new("the other", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Source")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.scan(%(<li id="fn-cite-1")).size.should eq(1)
        page.scan(%(<li id="fn-cite-2")).size.should eq(1)
        page.scan(%(href="#fn-cite-1")).size.should eq(2)
        page.index!("the claim").should be < page.index!("the other")
      end
    end

    it "keeps a footnote the person labelled cite-1, and takes the next label" do
      body = "Mine.[^cite-1] See,![[Source::#{line_id}|x]] here.\n\n[^cite-1]: my own footnote"
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("the claim", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Source")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.should contain("my own footnote")
        page.should contain("the claim")
        page.should contain(%(<li id="fn-cite-2"))
      end
    end

    it "writes a missing line's definition as its label, saying so" do
      body = "See,![[Source::#{line_id}|the claim]] here."
      export([note(1_i64, "Host", body)]) do |dir|
        page = read_page(dir, "1-Host.html")
        page.should contain(%(<li id="fn-cite-1"))
        page.should contain("the claim (line missing)")
        page.should_not contain(line_id)
      end
    end

    # Paul, 2026-10-05 (plan note 188): citations get their own label
    # prefix, so a note's own `[^1]` and its first citation are two
    # footnotes rather than two definitions of one. Readers still see 1
    # and 2, numbered by first reference.
    it "keeps a note's own [^1] and a citation as two distinct footnotes" do
      body = "Mine.[^1] The count moved,![[Source::#{line_id}|the claim]] and more.\n\n[^1]: my own footnote"
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("A **bold** claim", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Source")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        foot = page[page.index!(%(<section class="footnotes"))..]
        foot.scan(/<li id="fn-/).size.should eq(2)
        foot.should contain("my own footnote")
        foot.should contain("A <strong>bold</strong> claim")
        foot.index!("my own footnote").should be < foot.index!("A <strong>bold</strong> claim")
        page.scan(/<sup class="footnote-ref"><a [^>]*>(\d+)<\/a><\/sup>/).map(&.[1]).should eq(["1", "2"])
        page.should_not contain("[^")
      end
    end

    # Plan note 188's backlog (folded from lane-583-link-ids): a citation
    # quoted in code is a link (#583), so it is not counted as a citation
    # either -- no definition with nothing referring to it, no skipped
    # number.
    it "writes no footnotes for a body whose only citation is quoted in code" do
      body = "Quoted `x ![[Source::#{line_id}|the claim]] y` here."
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("A **bold** claim", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Source")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.should_not contain("footnote")
        page.should_not contain("A <strong>bold</strong> claim")
      end
    end

    it "numbers a citation in prose 1 when one in code comes before it" do
      body = "Quoted `x ![[Source::#{other_id}|code]] y` first, then cited,![[Source::#{line_id}|prose]] here."
      lines = {line_id  => Burl::HtmlExport::EmbeddedLine.new("the prose line", "markdown", 2_i64),
               other_id => Burl::HtmlExport::EmbeddedLine.new("the code line", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Source")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.scan(/<li id="fn-/).size.should eq(1)
        page.scan(/<sup class="footnote-ref"><a [^>]*>(\d+)<\/a><\/sup>/).map(&.[1]).should eq(["1"])
        page.should contain("the prose line")
        page.should_not contain("the code line")
      end
    end

    it "leaves an embed alone on its line in place, with no footnotes (the control)" do
      body = "Cited:\n- ![[Source::#{line_id}|the claim]]\n\n\\![[Source::#{line_id}|escaped]] is text."
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("A **bold** claim", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body)], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.should contain("<li>A <strong>bold</strong> claim</li>")
        page.should_not contain("footnote")
      end
    end
  end

  # #583, as Paul ruled it (2026-09-26): "a [[link]] inside code IS a
  # link", written in the HTML as a link to the bound page. Before, the
  # export rewrote it into markdown before cmark, and cmark printed that
  # verbatim in the code: `[Target](<2-Target.html>)`, or a dangling
  # link's literal with its id gone.
  describe "links inside code (#583)" do
    target_id = fixture_stable_id(2_i64)

    it "writes a bound link in a fence, an indented block and a code span as an anchor" do
      body = "```\na = \"[[Target::#{target_id}]]\"\n```\n\n    b = [[Target::#{target_id}]]\n\nSpan `[[Target::#{target_id}]]` here."
      export([note(1_i64, "Host", body), note(2_i64, "Target")]) do |dir|
        page = read_page(dir, "1-Host.html")
        page.scan("<a class=\"burl-link burl-link--note\" href=\"2-Target.html\">[[Target]]</a>").size.should eq(3)
        page.should contain("<pre><code>a = &quot;<a class=\"burl-link burl-link--note\" href=\"2-Target.html\">[[Target]]</a>&quot;")
        page.should contain("<code><a class=\"burl-link burl-link--note\" href=\"2-Target.html\">[[Target]]</a></code>")
        page.should_not contain("](")
        page.should_not contain(target_id)
      end
    end

    it "leaves a dangling link in code as its literal, without the id" do
      gone = "0" * 31 + "9"
      body = "```\n[[Gone::#{gone}]]\n```"
      export([note(1_i64, "Host", body)]) do |dir|
        page = read_page(dir, "1-Host.html")
        page.should contain("<pre><code>[[Gone]]\n</code></pre>")
        page.should_not contain(gone)
        page.should_not contain("[[Gone]]</a>")
      end
    end

    it "escapes the link's text inside the anchor" do
      body = "`[[A <b> & c::#{target_id}]]`"
      export([note(1_i64, "Host", body), note(2_i64, "A <b> & c")]) do |dir|
        read_page(dir, "1-Host.html").should contain("[[A &lt;b&gt; &amp; c]]</a>")
      end
    end

    it "links an embed quoted in code to its line's note, never expanding the line" do
      line_id = "00000000000000000000000000000188"
      body = "```\n![[Target::#{line_id}]]\n```"
      lines = {line_id => Burl::HtmlExport::EmbeddedLine.new("NEVER EXPANDED", "markdown", 2_i64)}
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Host", body), note(2_i64, "Target")], dir, "spec.burl", lines: lines)
        page = read_page(dir, "1-Host.html")
        page.should contain("<a class=\"burl-link burl-link--note\" href=\"2-Target.html\">![[Target]]</a>")
        page.should_not contain("NEVER EXPANDED")
      end
    end

    it "still writes a link outside code as a markdown link (the control)" do
      body = "See [[Target::#{target_id}]] and `code`."
      export([note(1_i64, "Host", body), note(2_i64, "Target")]) do |dir|
        read_page(dir, "1-Host.html").should contain("<a class=\"burl-link burl-link--note\" href=\"2-Target.html\">Target</a>")
      end
    end
  end

  # #583's second half: relative or absolute paths between pages, chosen
  # at export time (Paul, 2026-09-26). Absolute rewrites every href the
  # export writes, not only a body's links.
  describe "absolute link paths" do
    it "writes every inter-page href under the base URL" do
      notes = [note(1_i64, "Root", "See [[Kid]] and `[[Kid]]`."), note(2_i64, "Kid", parent_id: 1_i64)]
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write(notes, dir, "spec.burl", base_url: "https://example.org/site")
        root = read_page(dir, "1-Root.html")
        kid = read_page(dir, "2-Kid.html")
        index = File.read(File.join(dir, "index.html"))
        root.should contain("<a class=\"burl-link burl-link--note\" href=\"https://example.org/site/notes/2-Kid.html\">Kid</a>")
        root.should contain("<code><a class=\"burl-link burl-link--note\" href=\"https://example.org/site/notes/2-Kid.html\">[[Kid]]</a></code>")
        root.should contain("<li><a class=\"burl-link burl-link--note\" href=\"https://example.org/site/notes/2-Kid.html\">Kid</a></li>")
        kid.should contain(%(<a class="burl-nav-home" href="https://example.org/site/index.html">spec.burl</a>))
        kid.should contain("<a class=\"burl-link burl-link--note\" href=\"https://example.org/site/notes/1-Root.html\">Root</a>")
        index.should contain("<a class=\"burl-link burl-link--note\" href=\"https://example.org/site/notes/1-Root.html\">Root</a>")
        (root + kid + index).should_not contain("href=\"../")
      end
    end

    it "keeps a trailing slash on the base URL single" do
      with_scratch_path(".html-export") do |dir|
        Burl::HtmlExport.write([note(1_i64, "Root")], dir, "spec.burl", base_url: "https://example.org/")
        File.read(File.join(dir, "index.html")).should contain("href=\"https://example.org/notes/1-Root.html\"")
      end
    end

    it "is relative by default (the control)" do
      notes = [note(1_i64, "Root", "See [[Kid]]."), note(2_i64, "Kid", parent_id: 1_i64)]
      export(notes) do |dir|
        read_page(dir, "1-Root.html").should contain("<a class=\"burl-link burl-link--note\" href=\"2-Kid.html\">Kid</a>")
        read_page(dir, "2-Kid.html").should contain(%(<a class="burl-nav-home" href="../index.html">spec.burl</a>))
        File.read(File.join(dir, "index.html")).should contain("href=\"notes/1-Root.html\"")
      end
    end
  end

  describe "markdown rendering" do
    it "renders GFM, extensions included" do
      body = "# Heading\n\n- [ ] a task\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
      export([note(1_i64, "Root", body)]) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain(%(<h1 id="heading">Heading</h1>))
        page.should contain("<table>")
        page.should contain("type=\"checkbox\"")
      end
    end

    it "does not pass raw HTML from a note body through" do
      # cmark's default safe mode. A note body is user text, and an
      # export is a file someone opens in a browser.
      export([note(1_i64, "Root", "<script>alert(1)</script>\n")]) do |dir|
        read_page(dir, "1-Root.html").should_not contain("<script>")
      end
    end

    it "renders a non-markdown body as source rather than markdown" do
      # A plain note: todo.txt has its own task list since BUG EXPORTKINDS
      # (html_export_todo_spec.cr).
      export([note(1_i64, "Root", "# not a heading", format: "plain")]) do |dir|
        page = read_page(dir, "1-Root.html")
        page.should contain("# not a heading")
        page.should_not contain("<h1># not a heading</h1>")
      end
    end
  end

  describe "filenames" do
    it "keeps a title with directory separators inside one component" do
      # `../../etc` is a legal note title and a directory escape as a
      # path -- the same guard `Database#export_markdown` needs.
      Burl::HtmlExport.filename_for(note(7_i64, "../../etc")).should eq("7-..-..-etc.html")
      Burl::HtmlExport.filename_for(note(7_i64, "a/b")).should eq("7-a-b.html")
      Burl::HtmlExport.filename_for(note(7_i64, "a\\b")).should eq("7-a-b.html")
    end

    it "replaces characters a filesystem reserves, and control characters" do
      Burl::HtmlExport.filename_for(note(1_i64, %(a:b*c?d"e<f>g|h))).should eq("1-a-b-c-d-e-f-g-h.html")
      Burl::HtmlExport.filename_for(note(1_i64, "two\nlines")).should eq("1-two-lines.html")
    end

    it "truncates a very long title and drops trailing dots and spaces" do
      Burl::HtmlExport.filename_for(note(1_i64, "x" * 500)).size.should be < 100
      Burl::HtmlExport.filename_for(note(1_i64, "trailing. ")).should eq("1-trailing.html")
    end

    it "falls back to the id alone when nothing survives sanitising" do
      Burl::HtmlExport.filename_for(note(1_i64, "///")).should eq("1----.html")
      Burl::HtmlExport.filename_for(note(1_i64, "")).should eq("1.html")
    end

    it "writes a traversing title inside the export directory, not above it" do
      export([note(1_i64, "../../etc"), note(2_i64, "ok")]) do |dir|
        Dir.children(File.join(dir, "notes")).sort.should eq(["1-..-..-etc.html", "2-ok.html"])
        # Nothing landed beside the export directory.
        Dir.children(dir).sort.should eq(["index.html", "notes"])
      end
    end

    it "percent-encodes a filename into its href" do
      notes = [note(1_i64, "Root", "[[Q & A #2]]"), note(3_i64, "Q & A #2")]
      export(notes) do |dir|
        read_page(dir, "1-Root.html").should contain(%(href="3-Q%20%26%20A%20%232.html"))
        File.exists?(File.join(dir, "notes", "3-Q & A #2.html")).should be_true
      end
    end

    it "escapes a title into the page text" do
      export([note(1_i64, "a <b> & \"c\"")]) do |dir|
        page = read_page(dir, "1-a -b- & -c-.html")
        page.should contain(%(<h1 class="burl-note-title">a &lt;b&gt; &amp; &quot;c&quot;</h1>))
      end
    end
  end

  describe "an empty export" do
    it "still writes a readable index" do
      export([] of Burl::Note) do |dir|
        index = File.read(File.join(dir, "index.html"))
        index.should contain("This export contains no notes.")
        Dir.children(File.join(dir, "notes")).should be_empty
      end
    end
  end
end

# How every page the exporter writes begins: the policy stands before the
# title, the first thing in a head that comes from a note.
private PAGE_HEAD = "<!DOCTYPE html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n" \
                    "<meta http-equiv=\"Content-Security-Policy\" content=\"script-src 'none'\">\n"

describe "Burl::HtmlExport's page policy" do
  it "gives every page it writes, the index included, a policy that runs no script" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root", body: "see [[Child]]")
      notes.create(root.id, "Child", body: "back to [[Root]]")

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir)
        pages = [File.join(dir, "index.html")] + Dir.children(File.join(dir, "notes")).map { |name| File.join(dir, "notes", name) }
        pages.size.should eq(3)
        pages.each { |path| File.read(path).should start_with(PAGE_HEAD) }
      end
    end
  end

  it "leaves a page with a script of its own without one" do
    Burl::HtmlExport.document("T", "", scripts: true).should_not contain("Content-Security-Policy")
    Burl::HtmlExport.document("T", "", scripts: false).should start_with(PAGE_HEAD)
  end
end

describe "Burl::Database#export_html" do
  it "exports the whole tree, with links resolved across it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root", body: "see [[Child]] and [[Nowhere]]")
      notes.create(root.id, "Child", body: "back to [[Root]]")

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir)
        index = File.read(File.join(dir, "index.html"))
        index.should contain("<title>")
        root_page = File.read(File.join(dir, "notes", "#{root.id}-Root.html"))
        root_page.should contain("Child.html\">Child</a>")
        root_page.should contain("[[Nowhere]]")
      end
    end
  end

  it "still links a note that was renamed after the link was written" do
    # Ticket #57 end to end, through the machinery that actually creates
    # the case: `Notes#rename` binds the referring link's id while the
    # old title still resolves, and the export has to read that id
    # rather than the text beside it. No fixture ids here on purpose --
    # this is the real bind path, not a hand-written `[[Text::id]]`.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      target = notes.create(nil, "Storage engine")
      root = notes.create(nil, "Root", body: "see [[Storage engine]] for more")
      notes.rename(target.id, "Persistence")

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir)
        page = File.read(File.join(dir, "notes", "#{root.id}-Root.html"))
        page.should contain(%(<a class="burl-link burl-link--note" href="#{target.id}-Persistence.html">Storage engine</a>))
        page.should_not contain("[[Storage engine")
      end
    end
  end

  it "substitutes an embedded line even from a note outside the subtree" do
    # The coordinator's ruling, 2026-09-26: the page is the host as it
    # reads in burl. The LINK to a note outside stays plain text.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      outside = notes.create(nil, "Outside", body: "alpha\nthe outside line")
      line = notes.blocks.of(outside.id)[1].stable_id
      keep = notes.create(nil, "Keep", body: "![[Outside::#{line}|label]]\n\nand [[Outside]]")

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir, root_id: keep.id)
        page = File.read(File.join(dir, "notes", "#{keep.id}-Keep.html"))
        page.should contain("the outside line")
        page.should contain("[[Outside]]")
        page.should_not contain(line)
      end
    end
  end

  it "exports one subtree, and drops links that leave it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      keep = notes.create(nil, "Keep", body: "to [[Kid]] and to [[Elsewhere]]")
      kid = notes.create(keep.id, "Kid", body: "hi")
      notes.create(nil, "Elsewhere", body: "not in the export")

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir, root_id: keep.id)
        Dir.children(File.join(dir, "notes")).sort
          .should eq(["#{keep.id}-Keep.html", "#{kid.id}-Kid.html"].sort)
        page = File.read(File.join(dir, "notes", "#{keep.id}-Keep.html"))
        page.should contain("Kid.html\">Kid</a>")
        # In the tree, resolvable; in this export, not a page.
        page.should contain("[[Elsewhere]]")
      end
    end
  end

  # Ticket #278, over a real database rather than fixture notes, because
  # the claim is a comparison between two subsystems: the page an export
  # links to must be the note the *app* opens for that link. So nothing
  # below spells an expected href out by hand -- each one is read back
  # out of `Notes#resolve_title`, and the file it names is opened.
  #
  # Accented titles are the whole case. SQLite's NOCASE, which is what
  # resolution means by "same title", folds the 26 ASCII letters and
  # nothing else: `ecole` and `école` are two notes, `école` and `École`
  # are two notes, and `[[ÉCOLE]]` is `École` because only the ASCII
  # half of it folds. A Unicode `#downcase` in the exporter agreed with
  # all of that on ASCII titles and disagreed on every line here.
  it "sends each link to the note the app resolves it to, accents and all" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      lower = notes.create(nil, "école")
      upper = notes.create(nil, "École")
      root = notes.create(nil, "Root",
        body: "[[École]] and [[école]] and [[ÉCOLE]] and [[ecole]]")
      by_id = {lower.id => lower, upper.id => upper}

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir)
        page = File.read(File.join(dir, "notes", "#{root.id}-Root.html"))

        ["École", "école", "ÉCOLE", "ecole"].each do |target|
          if id = notes.resolve_title(target)
            filename = Burl::HtmlExport.filename_for(by_id[id])
            page.should contain(%(href="#{URI.encode_path(filename)}">#{target}</a>))
            # Opened, not just spelled: an href naming no file is the
            # promise the export exists not to make.
            File.exists?(File.join(dir, "notes", filename)).should be_true
          else
            # Dangling for the app, so prose in the export. `ecole` is
            # the one that has no note under either fold.
            page.should contain("[[#{target}]]")
          end
        end

        # And the disagreement stated the other way round: the two
        # accented notes are two pages, and the link text distinguishes
        # them, so a reader following `[[école]]` does not land on
        # `École`.
        lower_href = URI.encode_path(Burl::HtmlExport.filename_for(lower))
        upper_href = URI.encode_path(Burl::HtmlExport.filename_for(upper))
        lower_href.should_not eq(upper_href)
        page.should contain(%(href="#{lower_href}">école</a>))
        page.should contain(%(href="#{upper_href}">École</a>))
        page.should contain(%(href="#{upper_href}">ÉCOLE</a>))
      end
    end
  end

  it "honours the subtree depth limit" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      root = notes.create(nil, "Root")
      child = notes.create(root.id, "Child")
      notes.create(child.id, "Grandchild")

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir, root_id: root.id, depth: 1)
        Dir.children(File.join(dir, "notes")).size.should eq(2)
      end
    end
  end

  it "refuses to overwrite an existing directory" do
    with_test_db do |db|
      with_scratch_path(".html-export") do |dir|
        Dir.mkdir_p(dir)
        expect_raises(Burl::Database::AlreadyExistsError) { db.export_html(dir) }
      end
    end
  end

  it "raises rather than writing an empty export for a note that is not there" do
    with_test_db do |db|
      with_scratch_path(".html-export") do |dir|
        expect_raises(ArgumentError) { db.export_html(dir, root_id: 9999_i64) }
        File.exists?(dir).should be_false
      end
    end
  end

  # #229, the directory half -- see `#export_markdown`'s identical spec
  # in `database_spec.cr` for the full argument. `Burl::HtmlExport.write`
  # writes `index.html` before any page, so the small note's page is not
  # actually the first file `#write_export_tree`'s sibling receives; that
  # does not matter to what is being asserted here, which is the end
  # state once the huge note's page overruns `RLIMIT_FSIZE`, not which
  # file was mid-flight when it did.
  it "leaves nothing behind when the export cannot be finished" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Small", body: "short")
      huge = notes.create(nil, "Huge", body: "x" * 40_000)

      with_scratch_path(".html-export") do |dir|
        expect_raises(IO::Error) do
          with_file_size_limit(8_192) { db.export_html(dir) }
        end

        File.exists?(dir).should be_false
        Dir.glob(File.join(File.dirname(dir), ".#{File.basename(dir)}.html-*")).should be_empty

        # The retry at the path the user actually chose, unlimited,
        # succeeds and is the whole export.
        db.export_html(dir)
        Dir.children(File.join(dir, "notes")).size.should eq(2)
        File.read(File.join(dir, "notes", "#{huge.id}-Huge.html")).should contain("x" * 40_000)
      end
    end
  end
end

# The phone redraws one page after an answer without writing the whole
# notebook again (`PhoneEngine#page`). Every other page keeps what it
# said, even when its note changed since, until the next whole publish.
describe "Burl::Database#republish_html_page" do
  it "writes the one note's page again and leaves every other page as it was" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      one = notes.create(nil, "One", body: "first text")
      two = notes.create(nil, "Two", body: "second text")
      db.save
      with_scratch_path(".site") do |dir|
        db.export_html(dir, answerable: true)
        notes.set_body(one.id, "first text, edited")
        notes.set_body(two.id, "second text, edited")
        db.save
        db.republish_html_page(dir, one.id)
        page = ->(id : Int64) do
          File.read(File.join(dir, Burl::HtmlExport::NOTES_DIR, Burl::HtmlExport.filename_for(notes.find(id).not_nil!)))
        end
        page.call(one.id).should contain("first text, edited")
        page.call(two.id).should contain("second text")
        page.call(two.id).should_not contain("second text, edited")
      end
    end
  end
end
