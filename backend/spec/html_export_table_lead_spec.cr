require "./spec_helper"

# TABLE-POSITIONS: the exported and the phone's page of a note with text
# directly above a table. cmark gives that text no position, or the wrong
# one, and the phone files a remark by the line its block names.

private def tl_page(db : Burl::Database, note : Burl::Note, dir : String, answerable : Bool) : String
  db.export_html(dir, answerable: answerable)
  File.read(File.join(dir, "notes", Burl::HtmlExport.filename_for(note)))
end

# The {first, last} body lines the page names for the first `tag` block
# whose text holds `words`.
private def tl_lines(page : String, tag : String, words : String) : {Int32, Int32}?
  page.scan(/<#{tag} data-sourcepos="(\d+):\d+-(\d+):\d+"[^>]*>(.*?)<\/#{tag}>/m).each do |m|
    return {m[1].to_i, m[2].to_i} if m[3].includes?(words)
  end
  nil
end

private def tl_note_page(body : String, answerable : Bool = true, attach : String? = nil, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Seedlings", body: "Sown.")
    note = notes.create(nil, "Above a table", body: body)
    notes.attachments.add(note.id, attach, "PNG".to_slice.dup, "image/png") if attach
    with_scratch_path(".html-export") do |dir|
      yield tl_page(db, note, dir, answerable), note
    end
  end
end

private TL_TABLE = "| Bed | Days |\n| --- | --- |\n| north | two |"

private TL_QUESTION = "## Who waters? {single}\n\n- [ ] The neighbor\n- [ ] A drip timer\n\n"

describe "Burl::Database#export_html, text directly above a table" do
  body = "# Plan\n\nfirst lead line\nsecond lead line\n#{TL_TABLE}\n\nafter"

  it "names the text's own lines" do
    tl_note_page(body) do |page, _|
      tl_lines(page, "p", "first lead line").should eq({3, 4})
    end
  end

  it "names the header row's own line" do
    tl_note_page(body) do |page, _|
      tl_lines(page, "tr", "Bed").should eq({5, 5})
    end
  end

  it "names the text's lines, not the note's last, on a page with a question" do
    tl_note_page("#{TL_QUESTION}lead line\n#{TL_TABLE}\n\nlast line") do |page, _|
      tl_lines(page, "p", "lead line").should eq({6, 6})
    end
  end

  it "points a picture in that text at the exported file" do
    tl_note_page("See ![beds](beds.png):\n#{TL_TABLE}", answerable: false, attach: "beds.png") do |page, note|
      page.should contain(%(src="#{note.id}-files/beds.png"))
    end
  end

  it "shows a link in backticks there as it shows one under a blank line" do
    tl_note_page("Write `[[Seedlings]]` to link.\n#{TL_TABLE}", answerable: false) do |page, _|
      page.scan(/<code>(.*?)<\/code>/m).map(&.[1]).join.should_not contain("](")
    end
  end
end
