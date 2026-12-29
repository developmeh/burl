require "./spec_helper"
require "../src/burl/phone_engine"

# A publish into the folder published before draws only the pages that
# would come out different, and leaves what a publish into an empty folder
# leaves, byte for byte.

# The notes whose pages were drawn, by number.
private module Drawn
  class_getter ids = [] of Int64
  class_property counting = false
end

module Burl::HtmlExport
  private def self.note_html(page : Page, site : Site) : String
    Drawn.ids << page.@note.@id if Drawn.counting
    previous_def
  end
end

private record Book, db : Burl::Database, notes : Burl::Notes, ids : Hash(String, Int64), pages : String

private def with_book(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    ids = {} of String => Int64
    ids["root"] = notes.create(nil, "Root", body: "see [[Target]]").id
    ids["target"] = notes.create(ids["root"], "Target", body: "the claim\n\nmore").id
    line = notes.blocks.of(ids["target"])[0].stable_id
    body = "[[Target]] and [[Missing]] and `[[Target]]`\n\n![[Target::#{line}]]\n\n" \
           "Said,![[Target::#{line}|so]] here.\n\n## Which? {single}\n\n- [ ] A\n- [ ] B\n\n" \
           "![shot](shot.png) [data](data.txt)\n"
    ids["page"] = notes.create(ids["root"], "Page", body: body).id
    ids["kid"] = notes.create(ids["page"], "Kid", body: "kid").id
    ids["second kid"] = notes.create(ids["page"], "Second kid", body: "kid").id
    ids["deep"] = notes.create(ids["kid"], "Deep", body: "deep").id
    ids["list"] = notes.create(ids["root"], "List", body: "(A) buy [[Target]] due:2026-02-30").id
    notes.set_format(ids["list"], "todotxt")
    ids["alone"] = notes.create(ids["root"], "Alone", body: "nothing to see").id
    notes.attachments.add(ids["page"], "shot.png", "a picture".to_slice)
    notes.attachments.add(ids["page"], "data.txt", "data".to_slice)
    with_scratch_path(".pages") do |pages|
      begin
        db.update_html(pages, "Book")
        yield Book.new(db, notes, ids, pages)
      ensure
        Drawn.counting = false
        FileUtils.rm_rf(pages)
        File.delete?(pages + ".kept")
      end
    end
  end
end

private def tree_of(dir : String) : Hash(String, String)
  files = {} of String => String
  Dir.glob(File.join(dir, "**", "*")).each do |path|
    files[path.lchop(dir)] = File.read(path) if File.file?(path)
  end
  files
end

private def fresh(book : Book) : Hash(String, String)
  with_scratch_path(".fresh") do |dir|
    begin
      book.db.export_html(dir, answerable: true, title: "Book")
      return tree_of(dir)
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end

# The pages of a tree by note number.
private def note_pages(tree : Hash(String, String)) : Hash(Int64, {String, String})
  found = {} of Int64 => {String, String}
  tree.each do |path, html|
    next unless match = path.match(/\A\/notes\/(\d+)(?:-[^\/]*)?\.html\z/)
    found[match[1].to_i64] = {path, html}
  end
  found
end

# Publishes again and holds the result to a fresh publish. Returns the
# notes drawn and the notes whose page, or its name, is not as it was.
private def publish(book : Book) : {Array(Int64), Array(Int64)}
  before = note_pages(tree_of(book.pages))
  Drawn.ids.clear
  Drawn.counting = true
  book.db.update_html(book.pages, "Book")
  Drawn.counting = false
  drawn = Drawn.ids.sort
  after = tree_of(book.pages)
  after.should eq(fresh(book))
  changed = note_pages(after).compact_map { |id, page| id if before[id]? != page }.sort!
  {drawn, changed}
end

# What a page is drawn from in its own note, as it is stored.
private def stored(book : Book)
  book.notes.all.to_h { |note| {note.id, {note.title, note.body, note.format, note.parent_id}} }
end

# A page is drawn when it comes out different, or its own note is not as it
# was: a change elsewhere can rewrite a note's stored links and leave its
# page as it looked.
private def draws_what_differs(change : Book -> _) : Nil
  with_book do |book|
    was = stored(book)
    change.call(book)
    now = stored(book)
    drawn, changed = publish(book)
    rewritten = note_pages(tree_of(book.pages)).keys.select { |id| was[id]? != now[id]? }
    drawn.should eq((changed | rewritten).sort)
  end
end

private def set_line(book : Book, name : String, index : Int32, text : String) : Nil
  id = book.ids[name]
  body = book.notes.find(id).not_nil!.body.split('\n')
  body[index] = text
  book.notes.set_body(id, body.join('\n'))
end

private CHANGES = {
  "a note renamed"   => ->(book : Book) { book.notes.rename(book.ids["target"], "Renamed") },
  "a parent renamed" => ->(book : Book) { book.notes.rename(book.ids["page"], "Renamed") },
  "a note moved"     => ->(book : Book) do
    book.notes.move(book.ids["kid"], nil, book.notes.next_sort_key(nil))
  end,
  "children reordered" => ->(book : Book) do
    first = book.notes.find(book.ids["kid"]).not_nil!
    book.notes.move(book.ids["second kid"], book.ids["page"],
      book.notes.sort_key_between(nil, first.sort_key, under: book.ids["page"]))
  end,
  "a dead link made live"           => ->(book : Book) { book.notes.create(nil, "Missing"); nil },
  "a second note of an equal title" => ->(book : Book) { book.notes.create(nil, "Target"); nil },
  "a note archived"                 => ->(book : Book) { book.notes.set_archived(book.ids["page"], true) },
  "a note moved to Deleted"         => ->(book : Book) { Burl::Deleted.trash!(book.notes, book.ids["kid"]); nil },
  "a note deleted for good"         => ->(book : Book) { book.notes.delete(book.ids["target"]) },
  "an attachment renamed"           => ->(book : Book) do
    store = book.notes.attachments
    held = store.list(book.ids["page"]).find! { |a| a.filename == "data.txt" }
    store.remove(held)
    store.add(book.ids["page"], "other.txt", "data".to_slice)
    nil
  end,
  "an embedded line changed" => ->(book : Book) { set_line(book, "target", 0, "another claim") },
  "a body changed"           => ->(book : Book) { book.notes.set_body(book.ids["alone"], "something") },
}

describe "the files that draw a page" do
  sources = File.join(__DIR__, "..", "src", "burl")

  it "call no clock, environment or file, which a publish could not ask about again" do
    found = Burl::HtmlExport::DRAWING_FILES.flat_map do |name|
      File.read_lines(File.join(sources, name)).reject(&.lstrip.starts_with?('#'))
        .select(&.matches?(/\bTime\.|\bENV\b|\bDir\.|\bFile\.(?!join\b|basename\b|extname\b)/))
        .map { |line| "#{name}: #{line.strip}" }
    end
    found.should be_empty
  end

  it "are every file of the export but the two that write it" do
    named = Dir.children(sources).select { |name| name.starts_with?("html_export") && name.ends_with?(".cr") }
    (named - Burl::HtmlExport::DRAWING_FILES).sort!.should eq(["html_export_kept.cr", "html_export_write.cr"])
  end
end

describe "a publish into the folder published before, by the pages it draws" do
  it "draws none when nothing changed" do
    with_book do |book|
      publish(book).should eq({[] of Int64, [] of Int64})
    end
  end

  CHANGES.each do |what, change|
    it "draws the pages that differ after #{what}" do
      draws_what_differs change
    end
  end

  it "draws a page whose file is not the one it wrote, the same size or not" do
    with_book do |book|
      name, html = note_pages(tree_of(book.pages))[book.ids["alone"]]
      File.write(File.join(book.pages, name), "x" * html.bytesize)
      publish(book)[0].should eq([book.ids["alone"]])
    end
  end

  it "draws every page when the list was saved by another renderer" do
    with_book do |book|
      list = book.pages + ".kept"
      header, _, body = File.read(list).partition('\n')
      renderer, _, entries = body.partition('\n')
      body = "#{renderer} or another\n#{entries}"
      version = header.rpartition(' ')[0]
      File.write(list, "#{version} #{Digest::SHA256.hexdigest(body)}\n#{body}")
      publish(book)[0].size.should eq(note_pages(tree_of(book.pages)).size)
    end
  end

  it "draws the tapped page again only if something changed since" do
    with_book do |book|
      book.db.republish_html_page(book.pages, book.ids["page"])
      publish(book)[0].should be_empty
    end
  end

  it "stays the fresh tree through a long run of changes" do
    seed = ENV["SEED"]?.try(&.to_u64) || Random::Secure.rand(UInt64)
    puts "\nphone_redraw_spec seed #{seed}"
    random = Random.new(seed)
    with_book do |book|
      titles = ["Target", "Missing", "Page", "Root", "Kid", "A & B", "header", "x"]
      400.times do |step|
        notes = book.notes
        live = notes.all.reject { |n| n.stable_id == Burl::Deleted::SECTION_STABLE_ID }
        if live.size < 4
          4.times { |i| notes.create(nil, titles[i], body: "[[#{titles.sample(random)}]]") }
          next
        end
        note = live.sample(random)
        other = live.sample(random)
        line = notes.blocks.of(other.id).first?.try(&.stable_id)
        bodies = ["see [[#{other.title}]]", "[[#{titles.sample(random)}]]", "`[[#{other.title}]]`",
                  "![a](shot.png) [d](data.txt)", "## Q {single}\n\n- [ ] A\n- [x] B [[#{other.title}]]",
                  line ? "![[#{other.title}::#{line}]]" : "plain",
                  line ? "Said,![[#{other.title}::#{line}|so]] here." : "words",
                  "(A) do [[#{other.title}]] due:2026-02-30", "[page](#{other.id}-#{other.title}.html)",
                  "first #{step}\nsecond"]
        what = random.rand(12)
        begin
          case what
          when 0 then notes.create(random.rand(4) == 0 ? nil : note.id, titles.sample(random), body: bodies.sample(random))
          when 1 then notes.rename(note.id, titles.sample(random))
          when 2 then notes.set_body(note.id, bodies.sample(random))
          when 3 then notes.move(note.id, random.rand(5) == 0 ? nil : other.id, notes.next_sort_key(other.id))
          when 4
            first = notes.all.select { |n| n.parent_id == note.parent_id }.min_of(&.sort_key)
            notes.move(note.id, note.parent_id, notes.sort_key_between(nil, first, under: note.parent_id))
          when 5 then notes.delete(note.id) if live.size > 6
          when 6 then Burl::Deleted.trash!(notes, note.id)
          when 7 then notes.set_archived(note.id, !note.archived?)
          when 8 then notes.attachments.add(note.id, {"shot.png", "data.txt", "other.txt"}.sample(random), "bytes #{step}".to_slice)
          when 9
            held = notes.attachments.list(note.id)
            notes.attachments.remove(held.sample(random)) unless held.empty?
          when 10 then notes.set_format(note.id, {"markdown", "todotxt", "plain"}.sample(random))
          else         book.db.republish_html_page(book.pages, note.id)
          end
        rescue Exception
          # A change the notebook will not take, such as a move under
          # itself or a second file of one name.
        end
        begin
          publish(book)
        rescue ex
          raise "seed #{seed}, step #{step}, change #{what} on note #{note.id}: #{ex.message}"
        end
      end
    end
  end
end
