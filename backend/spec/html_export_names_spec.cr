require "./spec_helper"

# The names a published page gives a site to style by (plan 2061, design
# note 2172, draft shape 2174): heading ids, burl- names, the page's
# header and footer, burl's CSS in a layer, and a site stylesheet linked
# after it.

private def hn_note(id : Int64, title : String, body : String, parent : Int64? = nil,
                    format : String = "markdown") : Burl::Note
  Burl::Note.new(id: id, parent_id: parent, sort_key: "V#{id.to_s.rjust(6, '0')}", title: title,
    body: body, icon: nil, created_at: "2026-12-05T00:00:00Z",
    updated_at: "2026-12-05T00:00:00Z", format: format,
    stable_id: id.to_s.rjust(32, '0'))
end

# Every file the export wrote, by its path under the export's folder.
private def hn_export(notes : Array(Burl::Note), stylesheet : String? = nil, base_url : String? = nil,
                      answerable : Bool = false) : Hash(String, String)
  files = {} of String => String
  with_scratch_path(".html-export") do |directory|
    Burl::HtmlExport.write(notes, directory, "Site", {} of String => Burl::HtmlExport::EmbeddedLine, base_url,
      {} of Int64 => Array(Burl::Attachment), answerable, stylesheet: stylesheet) { |_, _| }
    Dir.glob(File.join(directory, "**", "*")).each do |path|
      files[path.lchop(directory + "/")] = File.read(path) if File.file?(path)
    end
  end
  files
end

private def hn_page(notes : Array(Burl::Note), id : Int64) : String
  note = notes.find! { |n| n.id == id }
  hn_export(notes)["notes/#{Burl::HtmlExport.filename_for(note)}"]
end

describe "Burl::HtmlExport's names for a site to style" do
  it "gives every heading an id from its words, and a repeat a number" do
    body = "## Why one file?\n\ntext\n\n### Install & run\n\n## Why one file?\n\n## `burl` itself\n"
    page = hn_page([hn_note(1, "N", body)], 1)
    page.should contain(%(<h2 id="why-one-file">Why one file?</h2>))
    page.should contain(%(<h3 id="install--run">Install &amp; run</h3>))
    page.should contain(%(<h2 id="why-one-file-1">Why one file?</h2>))
    page.should contain(%(<h2 id="burl-itself"><code>burl</code> itself</h2>))
  end

  it "leaves the title out when the body opens with its own heading" do
    page = hn_page([hn_note(1, "burl", "\n# A PDA for the dead internet\n\ntext\n")], 1)
    page.should_not contain(%(<h1 class="burl-note-title">))
    page.should contain(%(<h1 id="a-pda-for-the-dead-internet">A PDA for the dead internet</h1>))
  end

  it "keeps the title when the body opens with anything else" do
    page = hn_page([hn_note(1, "Keyboard", "Some text.\n\n# Later\n")], 1)
    page.should contain(%(<h1 class="burl-note-title">Keyboard</h1>))
    hn_page([hn_note(1, "Plain", "# not a heading", format: "plain")], 1)
      .should contain(%(<h1 class="burl-note-title">Plain</h1>))
  end

  it "names a task item, and a ticked one as done, in a tight list and a loose one (where cmark puts the box before the paragraph)" do
    page = hn_page([hn_note(1, "N", "- [ ] open\n- [x] shut\n\n* [x] loose\n\n* [ ] two\n")], 1)
    page.should contain(%(<li class="burl-task"><input type="checkbox" disabled="" /> open</li>))
    page.should contain(%(<li class="burl-task burl-task--done"><input type="checkbox" checked="" disabled="" /> shut</li>))
    page.should contain(%(<li class="burl-task burl-task--done"><input type="checkbox" checked="" disabled="" /> \n<p>loose</p>))
  end

  it "names a link to another note, and leaves a link out to the web alone" do
    notes = [hn_note(1, "Root", "[[Kid]] and [web](https://example.com/)"), hn_note(2, "Kid", "", parent: 1)]
    page = hn_page(notes, 1)
    page.should contain(%(<a class="burl-link burl-link--note" href="2-Kid.html">Kid</a>))
    page.should contain(%(<a href="https://example.com/">web</a>))
  end

  it "wraps the page in a header, a main and a footer, and names the note's facts" do
    notes = [hn_note(1, "Root", "x"), hn_note(2, "Kid", "y", parent: 1)]
    page = hn_page(notes, 2)
    page.should contain(%(<body class="burl-page" data-page="note">))
    page.should contain(%(<header class="burl-header">\n<nav class="burl-nav" aria-label="Path"><a class="burl-nav-home" href="../index.html">Site</a> / ))
    page.should contain(%(<article class="burl-note" data-note-id="#{"2".rjust(32, '0')}" data-format="markdown">))
    page.should contain(%(<div class="burl-note-body">))
    page.should contain(%(<footer class="burl-footer">))
    index = hn_export(notes)["index.html"]
    index.should contain(%(<body class="burl-page" data-page="index">))
    index.should contain(%(<h1 class="burl-index-title">Site</h1>))
  end

  it "leaves the footer off the phone's page" do
    notes = [hn_note(1, "Root", "x")]
    hn_export(notes, answerable: true)["notes/1-Root.html"].should_not contain("<footer")
  end

  it "puts burl's stylesheet in a layer, with --burl- tokens" do
    page = hn_page([hn_note(1, "N", "x")], 1)
    page.should contain("@layer burl {")
    page.should contain("--burl-ink:")
    page.should_not contain("<link rel=\"stylesheet\"")
  end

  it "copies a site stylesheet in and links it after burl's, from every page" do
    with_scratch_path(".css") do |css|
      File.write(css, ".burl-note { color: red; }")
      notes = [hn_note(1, "Root", "x")]
      files = hn_export(notes, stylesheet: css)
      name = File.basename(css)
      files[name].should eq(".burl-note { color: red; }")
      page = files["notes/1-Root.html"]
      page.should contain(%(<link rel="stylesheet" href="../#{URI.encode_path(name)}">))
      page.index!("</style>").should be < page.index!("<link rel=\"stylesheet\"")
      files["index.html"].should contain(%(<link rel="stylesheet" href="#{URI.encode_path(name)}">))
      absolute = hn_export(notes, stylesheet: css, base_url: "https://example.org/site")
      absolute["notes/1-Root.html"].should contain(%(href="https://example.org/site/#{URI.encode_path(name)}"))
    end
  end

  it "will not let a stylesheet take a name the export writes itself" do
    expect_raises(ArgumentError, /index.html/) { Burl::HtmlExport.stylesheet_name("/tmp/index.html") }
    expect_raises(ArgumentError, /NOTES/) { Burl::HtmlExport.stylesheet_name("/tmp/NOTES") }
    Burl::HtmlExport.stylesheet_name("/tmp/site.css").should eq("site.css")
  end
end
