require "./spec_helper"

# Slice REMARKS (plan 1507; Paul, REVIEW 1908 items 5 and 6): the phone's
# page (`answerable`) names each block's source line with cmark's
# `data-sourcepos`, and the phone maps that line to the note's line to
# remark on it and to mark it. That only works if the export's rewrites
# before cmark (attachments, question cards, wiki and code links) keep the
# body's line numbers. The desktop's publish names no lines.

private def page_of(db : Burl::Database, note : Burl::Note, dir : String, answerable : Bool) : String
  db.export_html(dir, answerable: answerable)
  File.read(File.join(dir, "notes", Burl::HtmlExport.filename_for(note)))
end

# The source line (1-based) cmark names for the block whose text holds `words`.
private def line_of(page : String, words : String) : Int32?
  page.scan(/<(?:p|h[1-6]|li|blockquote|pre)[^>]*data-sourcepos="(\d+):\d+-\d+:\d+"[^>]*>((?:(?!<\/?(?:p|h[1-6]|li)\b).)*)/m).each do |m|
    return m[1].to_i if m[2].includes?(words)
  end
  nil
end

describe "Burl::Database#export_html, source lines on the phone's page (slice REMARKS)" do
  it "names each block's body line through every rewrite before cmark" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      other = notes.create(nil, "Other note", body: "elsewhere")
      body = [
        "# Watering plan",                   # 1
        "",                                  # 2
        "How often each bed is watered.",    # 3
        "",                                  # 4
        "![the beds](beds.png)",             # 5
        "",                                  # 6
        "See [[Other note]] for the tools.", # 7
        "",                                  # 8
        "## Who waters? {single}",           # 9
        "",                                  # 10
        "- [ ] The neighbor",                # 11
        "- [ ] A drip timer",                # 12
        "",                                  # 13
        "After the question, a plain line.", # 14
        "",                                  # 15
        "- a list item",                     # 16
        "- another item",                    # 17
      ].join("\n")
      note = notes.create(nil, "Watering plan", body: body)
      notes.attachments.add(note.id, "beds.png", "PNG".to_slice.dup, "image/png")
      other.id.should be > 0

      with_scratch_path(".html-export") do |dir|
        page = page_of(db, note, dir, answerable: true)
        line_of(page, "How often each bed").should eq(3)
        line_of(page, "for the tools").should eq(7)
        line_of(page, "After the question, a plain line.").should eq(14)
        line_of(page, "a list item").should eq(16)
        line_of(page, "another item").should eq(17)
      end
    end
  end

  it "names no lines on the desktop's publish" do
    with_test_db do |db|
      note = Burl::Notes.new(db.db).create(nil, "Plain", body: "one line\n\nanother")
      with_scratch_path(".html-export") do |dir|
        page_of(db, note, dir, answerable: false).should_not contain("data-sourcepos")
      end
    end
  end
end
