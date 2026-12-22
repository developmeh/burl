require "./spec_helper"
require "uri"

# BUG EXPORTIMG (plan 285): an exported page shows the images and files
# its note shows in burl. Each note's attachments are written to
# `notes/<id>-files/`, and every `src` or `href` in its body that names
# one points there. Before this, the export wrote no attachment at all,
# and every `<img>` in a 1,448-note notebook was broken (83 pages,
# measured 2026-11-18 on burl.burl at 396a7161).

private def export_page(db : Burl::Database, note : Burl::Note, dir : String, **options) : String
  db.export_html(dir, **options)
  File.read(File.join(dir, "notes", Burl::HtmlExport.filename_for(note)))
end

# Every relative `src` and `href` in `page` that is not another page,
# decoded to the path it names under `notes/`.
private def file_targets(page : String, notes_dir : String) : Array(String)
  page.scan(/\b(?:src|href)="([^"]*)"/).compact_map do |m|
    value = HTML.unescape(m[1])
    next if value.ends_with?(".html") || value.includes?(':') || value.starts_with?('/')
    File.join(notes_dir, URI.decode(value))
  end
end

private def bytes(text : String) : Bytes
  text.to_slice.dup
end

describe "Burl::Database#export_html, attachments (BUG EXPORTIMG)" do
  it "writes an image beside its page and points the <img> at it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Pictures", body: "![the outline](outline.png)")
      notes.attachments.add(note.id, "outline.png", bytes("PNG-BYTES"), "image/png")

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, note, dir)
        page.should contain(%(src="#{note.id}-files/outline.png"))
        File.read(File.join(dir, "notes", "#{note.id}-files", "outline.png")).should eq("PNG-BYTES")
      end
    end
  end

  it "resolves an SVG and a linked file as burl-ui does: by basename, case and %20" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Mixed",
        body: "![diagram](img/Diagram.SVG)\n\n[the talk](My%20Talk.pdf)")
      notes.attachments.add(note.id, "diagram.svg", bytes("<svg/>"), "image/svg+xml")
      notes.attachments.add(note.id, "My Talk.pdf", bytes("PDF"), "application/pdf")

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, note, dir)
        page.should contain(%(src="#{note.id}-files/diagram.svg"))
        page.should contain(%(href="#{note.id}-files/My%20Talk.pdf"))
        notes_dir = File.join(dir, "notes")
        targets = file_targets(page, notes_dir)
        targets.size.should eq(2)
        targets.each { |path| File.exists?(path).should be_true }
      end
    end
  end

  it "keeps two notes' attachments of one name apart" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      a = notes.create(nil, "A", body: "![a](shot.png)")
      b = notes.create(nil, "B", body: "![b](shot.png)")
      notes.attachments.add(a.id, "shot.png", bytes("from A"))
      notes.attachments.add(b.id, "shot.png", bytes("from B"))

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir)
        File.read(File.join(dir, "notes", "#{a.id}-files", "shot.png")).should eq("from A")
        File.read(File.join(dir, "notes", "#{b.id}-files", "shot.png")).should eq("from B")
      end
    end
  end

  it "gives two names that clean to one file name a file each" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Clash", body: "![one](a*b.png) ![two](a?b.png)")
      notes.attachments.add(note.id, "a*b.png", bytes("one"))
      notes.attachments.add(note.id, "a?b.png", bytes("two"))

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, note, dir)
        notes_dir = File.join(dir, "notes")
        targets = file_targets(page, notes_dir)
        targets.map { |path| File.read(path) }.should eq(["one", "two"])
      end
    end
  end

  it "leaves a destination that names no attachment as written (the control)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Gaps",
        body: "![gone](missing.png) ![remote](https://example.com/a.png) ![here](here.png)")
      notes.attachments.add(note.id, "here.png", bytes("here"))

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, note, dir)
        page.should contain(%(src="missing.png"))
        page.should contain(%(src="https://example.com/a.png"))
        page.should contain(%(src="#{note.id}-files/here.png"))
      end
    end
  end

  it "writes absolute paths under the base URL when asked" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Abs", body: "![x](x.png)")
      notes.attachments.add(note.id, "x.png", bytes("x"))

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, note, dir, absolute: true, base_url: "https://notes.example/")
        page.should contain(%(src="https://notes.example/notes/#{note.id}-files/x.png"))
      end
    end
  end

  it "exports a 300-character name and a 400-byte one, each capped under 255 bytes (burl-support's X2)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      long = "#{"L" * 300}.png"
      wide = "#{"é" * 200}.png"
      note = notes.create(nil, "Long", body: "![l](<#{long}>) ![w](<#{wide}>)")
      notes.attachments.add(note.id, long, bytes("long"))
      notes.attachments.add(note.id, wide, bytes("wide"))

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, note, dir)
        targets = file_targets(page, File.join(dir, "notes"))
        targets.map { |path| File.read(path) }.should eq(["long", "wide"])
        targets.each do |path|
          File.basename(path).bytesize.should be <= 255
          File.basename(path).should end_with(".png")
        end
      end
    end
  end

  it "draws a picture moved by attachment.move, which master writes as an embed, from the target's file (X1)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      trip = notes.create(nil, "Trip", format: "markdown", body: "A day out.\n\n![beach](shot.png)")
      album = notes.create(nil, "Album", format: "markdown", body: "Photos")
      notes.attachments.add(trip.id, "shot.png", bytes("the beach"))
      move = Burl::Verbs.find("attachment.move").not_nil!
      move.call(notes, Burl::Verbs::Args.new(JSON.parse(%({"note":#{trip.id},"file":"shot.png","to":#{album.id}}))))
      notes.find(trip.id).not_nil!.body.should contain("![[Album::")

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, trip, dir)
        page.should contain(%(src="#{album.id}-files/shot.png"))
        targets = file_targets(page, File.join(dir, "notes"))
        targets.map { |path| File.read(path) }.should eq(["the beach"])
      end
    end
  end

  it "resolves an embedded line against its own note, even when the host has a file of that name (X1)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      source = notes.create(nil, "Source", body: "![b](shot.png)")
      notes.attachments.add(source.id, "shot.png", bytes("source's"))
      line = notes.blocks.of(source.id).first.stable_id
      host = notes.create(nil, "Host", body: "![[Source::#{line}]]\n\n![own](shot.png)")
      notes.attachments.add(host.id, "shot.png", bytes("host's"))

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, host, dir)
        targets = file_targets(page, File.join(dir, "notes"))
        targets.map { |path| File.read(path) }.should eq(["source's", "host's"])
      end
    end
  end

  it "never takes a wiki link's page for an attachment named like the page (X3)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      b = notes.create(nil, "B", body: "page B")
      page_file = Burl::HtmlExport.filename_for(b)
      e = notes.create(nil, "E", body: "[[B]] and ![x](shot.png)")
      notes.attachments.add(e.id, page_file, bytes("not a page"))
      notes.attachments.add(e.id, "shot.png", bytes("x"))

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, e, dir)
        page.should contain(%(<a class="burl-link burl-link--note" href="#{URI.encode_path(page_file)}">B</a>))
        page.should_not contain("#{e.id}-files/#{URI.encode_path(page_file)}")
      end
    end
  end

  it "draws an attachment whose name holds a %, written once as %25 (burl-tables' review)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Percent", body: "![half](<50%.png>)")
      notes.attachments.add(note.id, "50%.png", bytes("half"))

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, note, dir)
        page.should contain(%(src="#{note.id}-files/50%25.png"))
        targets = file_targets(page, File.join(dir, "notes"))
        targets.map { |path| File.read(path) }.should eq(["half"])
      end
    end
  end

  it "writes only the exported subtree's attachments" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      keep = notes.create(nil, "Keep", body: "![k](k.png)")
      other = notes.create(nil, "Other", body: "![o](o.png)")
      notes.attachments.add(keep.id, "k.png", bytes("k"))
      notes.attachments.add(other.id, "o.png", bytes("o"))

      with_scratch_path(".html-export") do |dir|
        db.export_html(dir, root_id: keep.id)
        Dir.exists?(File.join(dir, "notes", "#{keep.id}-files")).should be_true
        Dir.exists?(File.join(dir, "notes", "#{other.id}-files")).should be_false
      end
    end
  end

  # Plan 285, item 9 (burl-support's N2 on BUG EXPORTIMG, measured on
  # 3c21196c): a subtree export (`root_id`) drew a picture embedded from a
  # note OUTSIDE the subtree as a broken <img>, because that note's files
  # were not written and the destination was left as typed. The bytes are
  # in the .burl, so the export writes them -- only the ones the embedded
  # lines name, never the rest of a note nobody chose to export. The AC's
  # other arm, the embed's literal text instead, is Paul's to pick and is
  # not built.
  it "writes a picture embedded from outside a subtree export, and only the files the embed names" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      source = notes.create(nil, "Source", body: "Look: ![shot](shot.png)")
      notes.attachments.add(source.id, "shot.png", bytes("SHOT"), "image/png")
      notes.attachments.add(source.id, "private.pdf", bytes("PRIVATE"), "application/pdf")
      line = notes.blocks.of(source.id).first.stable_id
      root = notes.create(nil, "Root")
      host = notes.create(root.id, "Host", body: "![[Source::#{line}|look]]")

      with_scratch_path(".html-export") do |dir|
        page = export_page(db, host, dir, root_id: root.id)
        page.should contain(%(src="#{source.id}-files/shot.png"))
        File.read(File.join(dir, "notes", "#{source.id}-files", "shot.png")).should eq("SHOT")
        File.exists?(File.join(dir, "notes", "#{source.id}-files", "private.pdf")).should be_false
        # Still a subtree export: the source note is not a page of it.
        File.exists?(File.join(dir, "notes", Burl::HtmlExport.filename_for(source))).should be_false
      end
    end
  end

  # Opening a notebook does not check the names in it, so the export has to
  # hold for one that no add or drain would take. A NUL ends a name when it
  # is read back, so that one is only "nul", and it is a chunked file because
  # a `sqlar` row is looked up by the name read back.
  it "writes an attachment inside its note's folder, whatever its stored name says" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Held", body: "text")
      ["../../escaped.txt", "/absolute.txt", ".."].each_with_index do |name, i|
        added = notes.attachments.add_sqlar(note.id, "plain-#{i}.txt", bytes("bytes #{i}"))
        db.db.exec("UPDATE sqlar SET name = ?, filename = ? WHERE name = ?", "notes/#{note.id}/#{name}", name, added.sqlar_name)
      end
      chunked = notes.attachments.add_chunked(note.id, "plain.txt", bytes("bytes 3"))
      db.db.exec("UPDATE note_files SET filename = ? WHERE file_id = ?", "nul\0.txt", chunked.file_id)

      with_scratch_path("") do |scratch|
        target = File.join(scratch, "a", "b", "out")
        Dir.mkdir_p(File.dirname(target))
        db.export_html(target)
        held = File.join(target, "notes", "#{note.id}-files")
        Dir.children(held).sort.should eq(["-absolute.txt", "..-..-escaped.txt", "attachment", "nul"])
        File.read(File.join(held, "..-..-escaped.txt")).should eq("bytes 0")
        Dir.children(scratch).should eq(["a"])
        Dir.children(File.join(scratch, "a")).should eq(["b"])
        Dir.children(File.join(scratch, "a", "b")).should eq(["out"])
      end
    end
  end
end
