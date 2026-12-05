require "./spec_helper"

# DROID-TREENAV (plan 1507, note 1674; Paul, 2026-11-22, REVIEW 1677 item
# 3): a note on the phone shows its whole path above the title, each part a
# link. burl-coordinator's ruling: phone only. The phone publishes with
# `answerable: true`, which is how the page knows; the desktop's export, and
# so its goldens, keep the nav they have (index / parent).

private def hp_note(id : Int64, parent : Int64?, title : String) : Burl::Note
  Burl::Note.new(id: id, parent_id: parent, sort_key: "V#{id.to_s.rjust(6, '0')}", title: title,
    body: "Body of #{title}.", icon: nil, created_at: "2026-11-22T00:00:00Z",
    updated_at: "2026-11-22T00:00:00Z", format: "markdown",
    stable_id: id.to_s.rjust(32, '0'))
end

# Work > Plans > Active > Plan > Slice, the Slice being the page read.
private def hp_notes : Array(Burl::Note)
  [hp_note(1, nil, "Work"), hp_note(2, 1, "Plans"), hp_note(3, 2, "Active"),
   hp_note(4, 3, "PLAN -- Android"), hp_note(5, 4, "SLICE -- <read> & more")]
end

private def hp_page(notes : Array(Burl::Note), id : Int64, answerable : Bool) : String
  page = ""
  with_scratch_path(".html-export") do |directory|
    Burl::HtmlExport.write(notes, directory, "spec.burl", {} of String => Burl::HtmlExport::EmbeddedLine, nil,
      {} of Int64 => Array(Burl::Attachment), answerable) { |_, _| }
    note = notes.find! { |n| n.id == id }
    page = File.read(File.join(directory, "notes", Burl::HtmlExport.filename_for(note)))
  end
  page
end

private def hp_nav(page : String) : String
  start = page.index("<nav class=\"burl-nav\"").not_nil!
  page[start, page.index("</nav>", start).not_nil! - start + 6]
end

describe "Burl::HtmlExport's path line on the phone's page (DROID-TREENAV)" do
  it "names every ancestor, root first, each a link to its page" do
    nav = hp_nav(hp_page(hp_notes, 5, true))
    titles = ["Work", "Plans", "Active", "PLAN -- Android"]
    positions = titles.map { |t| nav.index(">#{t}</a>") || -1 }
    positions.should_not contain(-1)
    positions.should eq(positions.sort)
    titles.each_with_index do |t, i|
      page = hp_notes[i]
      # A page's href is its file name percent-encoded (a space is %20).
      nav.should contain(%(<a class="burl-link burl-link--note" href="#{URI.encode_path(Burl::HtmlExport.filename_for(page))}">#{t}</a>))
    end
    nav.should contain(%(<a class="burl-nav-home" href="../index.html">index</a>))
  end

  it "does not link the note itself, and escapes a title" do
    page = hp_page(hp_notes, 5, true)
    hp_nav(page).should_not contain("&lt;read&gt;")
    page.should contain(%(<h1 class="burl-note-title">SLICE -- &lt;read&gt; &amp; more</h1>))
  end

  it "names a long title's parent in full, never cut" do
    long = "L" * 120
    notes = [hp_note(1, nil, long), hp_note(2, 1, "Child")]
    hp_nav(hp_page(notes, 2, true)).should contain(">#{long}</a>")
  end

  it "stops where the export stops: a subtree's top has no ancestors above it" do
    # Note 3's parent (2) is not in this export, as at the top of a subtree.
    notes = [hp_note(3, 2, "Active"), hp_note(4, 3, "PLAN -- Android")]
    nav = hp_nav(hp_page(notes, 4, true))
    nav.should contain(">Active</a>")
    nav.should_not contain(">Plans</a>")
  end

  it "survives a parent cycle" do
    notes = [hp_note(1, 2, "A"), hp_note(2, 1, "B")]
    hp_nav(hp_page(notes, 1, true)).should contain(">index</a>")
  end

  it "leaves the desktop's export as it was: index and the parent only" do
    nav = hp_nav(hp_page(hp_notes, 5, false))
    nav.should contain(">PLAN -- Android</a>")
    nav.should_not contain(">Work</a>")
    nav.should_not contain(">Plans</a>")
    nav.should_not contain(">Active</a>")
  end
end
