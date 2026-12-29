require "./spec_helper"
require "../src/burl/phone_engine"

# Everything a note's page is drawn from, taken by recording what the
# renderer reads while it draws one, and by changing each thing a notebook
# holds and looking at the pages.

private module Reads
  class_property page : Int64? = nil
  class_property depth = 0
  class_getter seen = Set(String).new

  # A field of a note or an attachment, read by the page itself rather than
  # inside an answer of the site's.
  def self.field(name : String, id : Int64? = nil) : Nil
    return unless (current = page) && depth == 0
    seen << (id ? "#{id == current ? "own" : "other"} #{name}" : name)
  end

  def self.asked(name : String) : Nil
    seen << "site #{name}" if page && depth == 0
    self.depth += 1
  end

  def self.answered : Nil
    self.depth -= 1
  end
end

private macro noted(type, *names)
  {% for name in names %}
    def {{name.id}}
      Reads.field("{{type.id}} {{name.id}}")
      previous_def
    end
  {% end %}
end

private macro asked(*signatures)
  {% for signature in signatures %}
    def {{signature.id}}
      Reads.asked({{signature.split("(")[0]}})
      begin
        previous_def
      ensure
        Reads.answered
      end
    end
  {% end %}
end

module Burl
  struct Note
    {% for name in %w[id parent_id sort_key title body icon created_at updated_at stable_id format
                     rich_spans extension view archived? deleted?] %}
      def {{name.id}}
        Reads.field({{name}}, @id)
        previous_def
      end
    {% end %}

    def self.field_names : Array(String)
      {{ @type.instance_vars.map(&.name.stringify) }}
    end
  end

  struct Attachment
    noted "attachment", kind, note_id, filename, mime, size, created_at, file_id, shortcut_id,
      external_path, presence, row_id, origin

    def self.field_names : Array(String)
      {{ @type.instance_vars.map(&.name.stringify) }}
    end
  end

  module HtmlExport
    struct EmbeddedLine
      noted "line", text, format, note_id
    end

    private struct Page
      noted "page", note, filename, base

      asked "href", "index_href"
    end

    private class Site
      asked "pages", "base", "files", "answerable", "title", "stylesheet", "furniture", "roots",
        "children_of(id : Int64)", "resolve(ref : WikiLinks::Ref)", "page(id : Int64)",
        "page_href?(href : String)", "stylesheet_href(nested : Bool)", "line(ref : WikiLinks::Ref)",
        "holds?(char : Char)", "attachment_href(note_id : Int64, url : String)", "files?(note_id : Int64)"
    end

    private def self.note_html(page : Page, site : Site) : String
      Reads.page = page.@note.@id
      begin
        previous_def
      ensure
        Reads.page = nil
      end
    end

    def self.site_methods : Array(String)
      {{ Site.methods.map(&.name.stringify) }}.sort
    end
  end
end

PICTURE = "a picture".to_slice

private record Book, db : Burl::Database, notes : Burl::Notes, ids : Hash(String, Int64)

# One note of each kind the renderer treats differently, with every sort of
# reference between them.
private def with_book(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    ids = {} of String => Int64
    ids["root"] = notes.create(nil, "Root", body: "see [[Target]]").id
    ids["target"] = notes.create(ids["root"], "Target", body: "the claim\n\nmore").id
    line = notes.blocks.of(ids["target"])[0].stable_id
    body = "[[Target]] and [[Missing]] and `[[Target]]` and [site](http://example.com)\n\n" \
           "![[Target::#{line}]]\n\nSaid,![[Target::#{line}|so]] here.\n\n" \
           "## Which? {single}\n\n- [ ] A\n- [ ] B\n\n![shot](shot.png) [data](data.txt)\n"
    ids["page"] = notes.create(ids["root"], "Page", body: body).id
    ids["kid"] = notes.create(ids["page"], "Kid", body: "kid").id
    ids["second kid"] = notes.create(ids["page"], "Second kid", body: "kid").id
    ids["deep"] = notes.create(ids["kid"], "Deep", body: "deep").id
    ids["list"] = notes.create(ids["root"], "List", body: "(A) buy [[Target]] due:2026-02-30").id
    notes.set_format(ids["list"], "todotxt")
    ids["plain"] = notes.create(ids["root"], "Plain", body: "see [[Target]]").id
    notes.set_format(ids["plain"], "plain")
    notes.attachments.add(ids["page"], "shot.png", PICTURE)
    notes.attachments.add(ids["page"], "data.txt", "data".to_slice)
    yield Book.new(db, notes, ids)
  end
end

private def published(book : Book) : Hash(String, String)
  files = {} of String => String
  with_scratch_path(".pages") do |dir|
    begin
      book.db.export_html(dir, answerable: true, title: "Book")
      Dir.glob(File.join(dir, "**", "*")).each do |path|
        files[path.lchop(dir)] = File.read(path) if File.file?(path)
      end
    ensure
      FileUtils.rm_rf(dir)
    end
  end
  files
end

# The page of the note `id`, or nil when it has none.
private def page_of(tree : Hash(String, String), id : Int64) : String?
  tree.find { |path, _| path.starts_with?("/notes/#{id}-") && path.ends_with?(".html") }.try(&.[1])
end

private def pages_of(book : Book) : Hash(String, String)
  published(book).select { |path, _| path.ends_with?(".html") }
end

private def never_in_a_page(change : Book -> _) : Nil
  with_book do |book|
    before = pages_of(book)
    change.call(book)
    pages_of(book).should eq(before)
  end
end

private def in_the_page(name : String, change : Book -> _) : Nil
  with_book do |book|
    before = page_of(published(book), book.ids[name])
    change.call(book)
    page_of(published(book), book.ids[name]).should_not eq(before)
  end
end

READ = [
  "line format", "line note_id", "line text",
  "other id", "other parent_id", "other title",
  "own body", "own format", "own id", "own parent_id", "own stable_id", "own title",
  "page note",
  "site answerable", "site attachment_href", "site base", "site children_of", "site files?",
  "site furniture", "site holds?", "site href", "site line", "site page", "site page_href?",
  "site resolve", "site stylesheet_href",
]

describe "what a note's page is drawn from" do
  it "is only what this list names, over a notebook with one of everything" do
    with_book do |book|
      Reads.seen.clear
      published(book)
      Reads.seen.to_a.sort!.should eq(READ.sort)
    end
  end

  it "knows every field and every question there is to read" do
    Burl::Note.field_names.sort.should eq(%w[archived body created_at deleted extension format icon
      id parent_id rich_spans sort_key stable_id title updated_at view])
    Burl::Attachment.field_names.sort.should eq(%w[created_at external_path file_id filename kind
      mime note_id origin presence row_id shortcut_id size])
    Burl::HtmlExport.site_methods.should eq(%w[answer answerable answerable= answers ask attachment_href base
      children_of describe drawing files files? files_named_by_lines furniture furniture= holds?
      initialize line name_files page page_href? pages resolve roots stylesheet stylesheet=
      stylesheet_href title title=])
  end

  it "has no remark in it" do
    never_in_a_page ->(book : Book) do
      line = book.notes.blocks.of(book.ids["page"])[0].stable_id
      book.notes.annotate(book.ids["page"], line, "remark", "a-device")
    end
  end

  it "has no open conflict in it, only the line as it stands" do
    with_book do |book|
      id = book.ids["target"]
      base = book.notes.blocks.of(id)
      buffer = base.map { |block| {block.stable_id.as(String?), block.text} }
      buffer[0] = {buffer[0][0], "the claim, mine"}
      book.notes.blocks.set_text(base[0].stable_id, "the claim, theirs")
      before = published(book)
      book.notes.merge_body_lines(id, buffer, base, Burl::Blocks::Side::Mine)
      Burl::WriteConflicts.pending_count(book.db).should eq(1)
      after = published(book)
      # The merge may keep either side; the queued one is in no page.
      kept = book.notes.blocks.of(id)[0].text
      after.values.join.should contain(kept)
      other = kept.ends_with?("mine") ? "theirs" : "mine"
      after.values.join.should_not contain("the claim, #{other}")
      after.should eq(before) if kept.ends_with?("theirs")
    end
  end

  it "has a question's state in it, from the body" do
    in_the_page "page", ->(book : Book) do
      id = book.ids["page"]
      book.notes.set_body(id, book.notes.find(id).not_nil!.body.sub("- [ ] A", "- [x] A"))
    end
  end

  it "has no guidance state in it" do
    never_in_a_page ->(book : Book) do
      Burl::Guidance.new(book.db.db).set(book.ids["page"], ["Ask first."])
    end
  end

  it "has neither the archived mark nor the icon in it" do
    never_in_a_page ->(book : Book) { book.notes.set_archived(book.ids["page"], true) }
    never_in_a_page ->(book : Book) { book.notes.set_icon(book.ids["page"], "star") }
  end

  it "keeps a page for a note moved to Deleted, under its new path" do
    in_the_page "page", ->(book : Book) { Burl::Deleted.trash!(book.notes, book.ids["page"]) }
  end

  it "has an attachment's name and presence in it, and not its bytes or size" do
    never_in_a_page ->(book : Book) do
      store = book.notes.attachments
      store.list(book.ids["page"]).each { |held| store.remove(held) }
      store.add(book.ids["page"], "shot.png", ("another picture " * 50).to_slice)
      store.add(book.ids["page"], "data.txt", ("more data " * 50).to_slice)
    end
    in_the_page "page", ->(book : Book) do
      store = book.notes.attachments
      held = store.list(book.ids["page"]).find! { |a| a.filename == "shot.png" }
      store.remove(held)
    end
  end

  it "has a link's target in it: renamed, deleted or made later" do
    in_the_page "plain", ->(book : Book) { book.notes.rename(book.ids["target"], "Renamed") }
    in_the_page "page", ->(book : Book) { book.notes.delete(book.ids["target"]) }
    in_the_page "page", ->(book : Book) { book.notes.create(nil, "Missing") }
  end

  it "has its children in it, and their order" do
    in_the_page "page", ->(book : Book) { book.notes.create(book.ids["page"], "Third kid") }
    in_the_page "page", ->(book : Book) { book.notes.rename(book.ids["second kid"], "Other name") }
    in_the_page "page", ->(book : Book) do
      first = book.notes.find(book.ids["kid"]).not_nil!
      book.notes.move(book.ids["second kid"], book.ids["page"],
        book.notes.sort_key_between(nil, first.sort_key, under: book.ids["page"]))
    end
  end

  it "has no list of the notes that link to it" do
    with_book do |book|
      before = page_of(published(book), book.ids["target"])
      book.notes.create(nil, "Later", body: "[[Target]]")
      page_of(published(book), book.ids["target"]).should eq(before)
    end
  end

  it "has the whole path above it" do
    in_the_page "deep", ->(book : Book) { book.notes.rename(book.ids["page"], "Renamed") }
    in_the_page "deep", ->(book : Book) do
      book.notes.move(book.ids["kid"], nil, book.notes.next_sort_key(nil))
    end
  end

  it "has the note's number in it, which a merge can change" do
    note = Burl::Note.new(1_i64, nil, "a", "Title", "## Q {single}\n\n- [ ] A\n", nil, "", "", "stable")
    renumbered = Burl::Note.new(2_i64, nil, "a", "Title", note.body, nil, "", "", "stable")
    pages = [note, renumbered].map do |one|
      html = {} of String => String
      with_scratch_path(".pages") do |dir|
        begin
          Burl::HtmlExport.write([one], dir, "Book", {} of String => Burl::HtmlExport::EmbeddedLine, nil,
            {} of Int64 => Array(Burl::Attachment), answerable: true) { }
          Dir.glob(File.join(dir, "notes", "*.html")).each { |path| html[File.basename(path)] = File.read(path) }
        ensure
          FileUtils.rm_rf(dir)
        end
      end
      html
    end
    pages[0].keys.should eq(["1-Title.html"])
    pages[1].keys.should eq(["2-Title.html"])
    pages[1].values[0].should_not eq(pages[0].values[0])
  end
end
