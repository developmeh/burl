require "./spec_helper"

# A site's own header and footer (Paul, REVIEW 2189 item 2): two notes,
# Header and Footer, under the site's top note. publish-html writes their
# text in place of its plain header and footer, and no pages for them.

private def hf_note(id : Int64, title : String, body : String = "", parent : Int64? = nil) : Burl::Note
  Burl::Note.new(id: id, parent_id: parent, sort_key: "V#{id.to_s.rjust(6, '0')}", title: title,
    body: body, icon: nil, created_at: "2026-12-05T00:00:00Z",
    updated_at: "2026-12-05T00:00:00Z", format: "markdown",
    stable_id: id.to_s.rjust(32, '0'))
end

# Every file the export wrote, by its path under the export's folder.
private def hf_export(notes : Array(Burl::Note), answerable : Bool = false) : Hash(String, String)
  files = {} of String => String
  with_scratch_path(".html-export") do |directory|
    Burl::HtmlExport.write(notes, directory, "Site", {} of String => Burl::HtmlExport::EmbeddedLine, nil,
      {} of Int64 => Array(Burl::Attachment), answerable) { |_, _| }
    Dir.glob(File.join(directory, "**", "*")).each do |path|
      files[path.lchop(directory + "/")] = File.read(path) if File.file?(path)
    end
  end
  files
end

# The site: a top note, a page under it, and the two notes that make the
# header and footer. The header links a page, so its link has to work from
# index.html too.
private def hf_site : Array(Burl::Note)
  [
    hf_note(1, "burl", "# Front"),
    hf_note(2, "Guide", "The guide.", parent: 1),
    hf_note(3, "Header", "**burl** -- [[Guide]]", parent: 1),
    hf_note(4, "Footer", "Made by Paul.", parent: 1),
  ]
end

# The element `tag` holds on `page`, opening tag to closing tag.
private def hf_element(page : String, tag : String) : String
  start = page.index!("<#{tag} class=\"burl-#{tag}\"")
  page[start, page.index!("</#{tag}>", start) - start + tag.size + 3]
end

describe "Burl::HtmlExport's header and footer from the site's notes" do
  it "writes the Header note's text in place of the plain header, on every page" do
    files = hf_export(hf_site)
    header = hf_element(files["notes/2-Guide.html"], "header")
    header.should contain("<strong>burl</strong>")
    header.should contain(%(<a class="burl-link burl-link--note" href="2-Guide.html">Guide</a>))
    header.should_not contain("burl-nav-home")
    hf_element(files["notes/1-burl.html"], "header").should contain("<strong>burl</strong>")
  end

  it "points the header's links at notes/ on the index page" do
    header = hf_element(hf_export(hf_site)["index.html"], "header")
    header.should contain(%(href="notes/2-Guide.html"))
  end

  it "writes the Footer note's text in place of the plain footer" do
    files = hf_export(hf_site)
    footer = hf_element(files["notes/2-Guide.html"], "footer")
    footer.should contain("Made by Paul.")
    footer.should_not contain("Published with burl")
    hf_element(files["index.html"], "footer").should contain("Made by Paul.")
  end

  it "writes no page for Header or Footer, and lists neither" do
    files = hf_export(hf_site)
    files.keys.select(&.starts_with?("notes/")).sort.should eq(["notes/1-burl.html", "notes/2-Guide.html"])
    files["notes/1-burl.html"].should_not contain(">Header</a>")
    files["notes/1-burl.html"].should_not contain(">Footer</a>")
    files["index.html"].should_not contain(">Header</a>")
  end

  it "writes the plain header and footer when the site has no such notes" do
    files = hf_export([hf_note(1, "burl", "# Front"), hf_note(2, "Guide", "x", parent: 1)])
    hf_element(files["notes/2-Guide.html"], "header").should contain(%(<a class="burl-nav-home" href="../index.html">Site</a>))
    hf_element(files["notes/2-Guide.html"], "footer").should contain("Published with burl")
  end

  it "takes Header and Footer only from directly under the top note" do
    notes = [hf_note(1, "burl"), hf_note(2, "Guide", parent: 1), hf_note(3, "Header", "deep", parent: 2)]
    files = hf_export(notes)
    files.has_key?("notes/3-Header.html").should be_true
    hf_element(files["notes/2-Guide.html"], "header").should contain("burl-nav-home")
  end

  it "writes a picture attached to the Header note, and points the header at it from every page" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      top = notes.create(nil, "burl", body: "# Front")
      guide = notes.create(top.id, "Guide", body: "x")
      header = notes.create(top.id, "Header", body: "![logo](logo.png)")
      notes.attachments.add(header.id, "logo.png", "PNG-BYTES".to_slice.dup, "image/png")

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir)
        File.read(File.join(dir, "notes", "#{header.id}-files", "logo.png")).should eq("PNG-BYTES")
        page = File.read(File.join(dir, "notes", Burl::HtmlExport.filename_for(guide)))
        hf_element(page, "header").should contain(%(src="#{header.id}-files/logo.png"))
        index = File.read(File.join(dir, "index.html"))
        hf_element(index, "header").should contain(%(src="notes/#{header.id}-files/logo.png"))
        File.exists?(File.join(dir, "notes", Burl::HtmlExport.filename_for(header))).should be_false
      end
    end
  end

  it "leaves the phone's page as it was: its own path line, and a page for every note" do
    files = hf_export(hf_site, answerable: true)
    files.has_key?("notes/3-Header.html").should be_true
    hf_element(files["notes/2-Guide.html"], "header").should contain(">index</a>")
  end
end
