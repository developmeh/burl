require "./spec_helper"

# BUG EXPORTKINDS (plan 285), the todo.txt half: a published page draws a
# todo.txt note as burl-ui's reading view does (`App#todo_spans`), not as
# raw text. The first lines are burl-ui's own `todotxt-view` fixture.

private def ht_note(id : Int64, title : String, body : String, format : String = "todotxt") : Burl::Note
  Burl::Note.new(id: id, parent_id: nil, sort_key: "V#{id.to_s.rjust(6, '0')}", title: title,
    body: body, icon: nil, created_at: "2026-11-18T00:00:00Z",
    updated_at: "2026-11-18T00:00:00Z", format: format,
    stable_id: id.to_s.rjust(32, '0'))
end

private def ht_page(notes : Array(Burl::Note), id : Int64, phone : Bool = false) : String
  page = ""
  with_scratch_path(".html-export") do |directory|
    Burl::HtmlExport.write(notes, directory, "spec.burl", {} of String => Burl::HtmlExport::EmbeddedLine, nil,
      {} of Int64 => Array(Burl::Attachment), answerable: phone) { }
    note = notes.find! { |n| n.id == id }
    page = File.read(File.join(directory, "notes", Burl::HtmlExport.filename_for(note)))
  end
  page
end

describe "Burl::HtmlExport todo.txt list (BUG EXPORTKINDS)" do
  it "draws open and done tasks with their marks, priorities and tags, as burl-ui does" do
    body = "(A) Call Mom @phone +family\nx Buy milk @errands\n(B) Review the render goldens +burl"
    page = ht_page([ht_note(1, "Todo", body)], 1)
    page.should contain(%(<ul class="burl-todo">))
    page.should contain(%(<li><span class="burl-todo-mark">[ ]</span> <span class="burl-todo-priority">(A)</span> ) \
                        %(Call Mom <span class="burl-todo-context">@phone</span> <span class="burl-todo-project">+family</span></li>))
    page.should contain(%(<li class="burl-todo-done"><span class="burl-todo-mark">[x]</span> Buy milk @errands</li>))
    page.should contain(%(<span class="burl-todo-priority">(B)</span> Review the render goldens <span class="burl-todo-project">+burl</span>))
    page.should_not contain(%(<pre class="burl-source">))
  end

  it "draws no dates, as burl-ui draws none, and keeps a done task's priority muted with it" do
    page = ht_page([ht_note(1, "Todo", "x 2026-10-16 2026-10-15 (A) Shipped +burl")], 1)
    page.should contain(%(<li class="burl-todo-done"><span class="burl-todo-mark">[x]</span> ))
    page.should_not contain("2026-10-16")
    page.should_not contain("2026-10-15")
    page.should contain("Shipped +burl</li>")
  end

  it "colours a pair the line reads and links a whole URL, but not a URL ending in punctuation" do
    body = "Ship due:2026-12-01 see https://example.com/a and https://example.com/b, then C++ me@example.com"
    page = ht_page([ht_note(1, "Todo", body)], 1)
    page.should contain(%(<span class="burl-todo-pair">due:2026-12-01</span>))
    page.should contain(%(<a href="https://example.com/a">https://example.com/a</a>))
    page.should contain("https://example.com/b,")
    page.should_not contain(%(href="https://example.com/b,"))
    page.should contain("C++ me@example.com")
    page.should_not contain(%(<span class="burl-todo-context">@example.com</span>))
  end

  it "draws no (A) for a done task that writes its priority as pri:A, as burl-ui does" do
    # The shard reads pri:A as the priority only on a done line (todo.sh's
    # spelling), placed as a pair; burl-ui then draws no "(A)".
    page = ht_page([ht_note(1, "Todo", "x 2026-10-16 Done thing pri:A")], 1)
    page.should contain(%(<li class="burl-todo-done"><span class="burl-todo-mark">[x]</span> Done thing pri:A</li>))
    page.should_not contain(%(<span class="burl-todo-priority">))
  end

  it "indents a nested task" do
    page = ht_page([ht_note(1, "Todo", "Parent task\n    Child task")], 1)
    page.should contain(%(<li style="margin-left: 4ch"><span class="burl-todo-mark">[ ]</span> Child task</li>))
  end

  it "colours a +tag only when the line lists it: not one written straight after a [[link]]" do
    page = ht_page([ht_note(1, "Todo", "see [[G]]+burl and +real"), ht_note(2, "G", "x", "markdown")], 1)
    page.should contain(%(<a class="burl-link burl-link--note" href="2-G.html">G</a>+burl and <span class="burl-todo-project">+real</span>))
  end

  it "resolves a [[link]] to its page with its label alone, and keeps a blank line as a gap" do
    page = ht_page([ht_note(1, "Todo", "Write it, see [[Getting started]]\n\nNext"),
                    ht_note(2, "Getting started", "x", "markdown")], 1)
    page.should contain(%(see <a class="burl-link burl-link--note" href="2-Getting%20started.html">Getting started</a></li>))
    page.should contain(%(<li class="burl-todo-gap">&nbsp;</li>))
  end

  # Note 2910 (slice BADDATE; Paul, 2026-12-22: "Phone should have date
  # parity"). The desktop's publish is for visitors, who are not shown it.
  it "marks a date that is not a date on the phone's page, and nothing on a published one" do
    body = "2026-13-01 Pay rent due:2026-02-30 rec:1m\nBook flights due:tomorrow t:30m\nx Renew due:2026-02-31\nCall Mom due:2026-08-30"
    notes = [ht_note(1, "Tasks", body)]
    phone = ht_page(notes, 1, phone: true)
    marked = phone.scan(/<span class="burl-todo-pair">(\w+):<span class="burl-todo-baddate" style="[^"]*wavy[^"]*">([^<]*)<\/span><\/span>/)
    marked.map { |m| {m[1], m[2]} }.should eq([{"due", "2026-02-30"}, {"due", "tomorrow"}])
    phone.scan("burl-todo-baddate").size.should eq(2)
    published = ht_page(notes, 1)
    published.should contain(%(<span class="burl-todo-pair">due:2026-02-30</span>))
    published.should_not contain("burl-todo-baddate")
    published.should_not contain("wavy")
  end

  it "leaves a plain note as source (the control)" do
    page = ht_page([ht_note(1, "Plain", "(A) Call Mom +family", "plain")], 1)
    page.should contain(%(<pre class="burl-source">(A) Call Mom +family</pre>))
    page.should_not contain(%(<ul class="burl-todo">))
  end
end
