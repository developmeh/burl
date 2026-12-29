require "./spec_helper"
require "../src/burl/phone_engine"

# The phone publishes into the folder it published into last time, and
# writes only the files that differ. What it leaves is what a publish into
# an empty folder would leave, byte for byte.

private def with_published_copy(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      root = notes.create(nil, "Book", body: "see [[First]] and [[Second]]")
      first = notes.create(root.id, "First", body: "one")
      second = notes.create(root.id, "Second", body: "## Which? {single}\n\n- [ ] A\n- [ ] B\n")
      notes.attachments.add(first.id, "data.txt", ("the first bytes " * 200).to_slice)
      home.save
      home.publish_copy_to(copy_path)
      with_scratch_path(".pages") do |pages|
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        engine = Burl::PhoneEngine.open(copy_path, "SM-S921U")
        begin
          engine.publish(pages)
          yield engine, Burl::Notes.new(engine.db.db), pages, {root: root.id, first: first.id, second: second.id}
        ensure
          FileUtils.rm_rf(pages)
          File.delete?(pages + ".kept")
          engine.db.save
          engine.close
          Burl::Attribution.process = previous_process
          if previous_host
            ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host
          else
            ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
      end
    end
  end
end

# Every file under `dir`, hidden ones too, with its bytes.
private def tree_of(dir : String, under : String = "") : Hash(String, String)
  files = {} of String => String
  Dir.each_child(File.join(dir, under)) do |name|
    path = under.empty? ? name : File.join(under, name)
    full = File.join(dir, path)
    if File.directory?(full)
      files.merge!(tree_of(dir, path))
    else
      files[path] = File.read(full)
    end
  end
  files
end

# What a publish into an empty folder writes.
private def fresh(engine : Burl::PhoneEngine) : Hash(String, String)
  with_scratch_path(".fresh") do |dir|
    begin
      engine.db.export_html(dir, answerable: true, title: engine.notebook_title)
      return tree_of(dir)
    ensure
      FileUtils.rm_rf(dir)
    end
  end
end

LONG_AGO = Time.utc(2001, 1, 1)

private def age(dir : String) : Nil
  tree_of(dir).each_key { |path| File.touch(File.join(dir, path), LONG_AGO) }
end

private def written(dir : String) : Array(String)
  tree_of(dir).keys.reject { |path| File.info(File.join(dir, path)).modification_time == LONG_AGO }.sort!
end

private def attach(notes : Burl::Notes, note : Int64, filename : String, bytes : String) : Nil
  notes.attachments.add(note, filename, bytes.to_slice)
end

private def data_path(tree : Hash(String, String)) : String
  tree.keys.find!(&.ends_with?("data.txt"))
end

describe "Burl::PhoneEngine#publish into the folder published before" do
  it "writes no file when nothing changed" do
    with_published_copy do |engine, _, pages, _|
      age(pages)
      engine.publish(pages)
      written(pages).should be_empty
    end
  end

  it "writes only the page of the note whose text changed" do
    with_published_copy do |engine, notes, pages, ids|
      age(pages)
      notes.set_body(ids[:first], "one, changed")
      engine.publish(pages)
      written(pages).size.should eq(1)
      written(pages).first.should contain("First")
      tree_of(pages).should eq(fresh(engine))
    end
  end

  it "leaves what a fresh publish leaves after a retitle and a delete" do
    with_published_copy do |engine, notes, pages, ids|
      notes.rename(ids[:second], "Renamed")
      engine.publish(pages)
      tree_of(pages).should eq(fresh(engine))
      notes.delete(ids[:first])
      engine.publish(pages)
      tree_of(pages).should eq(fresh(engine))
    end
  end

  it "writes an attachment again when its bytes changed under the same name, and drops a removed one" do
    with_published_copy do |engine, notes, pages, ids|
      store = notes.attachments
      held = store.list(ids[:first]).first
      store.remove(held)
      attach(notes, ids[:first], "data.txt", "other bytes " * 200)
      engine.publish(pages)
      tree = tree_of(pages)
      tree[data_path(tree)].should start_with("other bytes")
      tree.should eq(fresh(engine))
      store.remove(store.list(ids[:first]).first)
      engine.publish(pages)
      tree_of(pages).keys.any?(&.ends_with?("data.txt")).should be_false
      tree_of(pages).should eq(fresh(engine))
    end
  end

  it "puts back a file that went missing, was cut short or did not belong" do
    with_published_copy do |engine, _, pages, _|
      tree = tree_of(pages)
      data = data_path(tree)
      page = tree.keys.find!(&.ends_with?(".html"))
      File.delete(File.join(pages, data))
      File.write(File.join(pages, page), "<p>half")
      File.write(File.join(pages, "stray.html"), "x")
      engine.publish(pages)
      tree_of(pages).should eq(fresh(engine))
    end
  end

  it "writes every attachment again after a publish that did not finish" do
    with_published_copy do |engine, _, pages, _|
      tree = tree_of(pages)
      data = data_path(tree)
      # A publish removes its list before it writes; a killed one leaves
      # none, and a file of the right size with the wrong bytes.
      File.delete(pages + ".kept")
      File.write(File.join(pages, data), "x" * tree[data].bytesize)
      engine.publish(pages)
      tree_of(pages).should eq(fresh(engine))
    end
  end

  it "keeps the list of what it wrote outside the pages" do
    with_published_copy do |_, _, pages, _|
      File.exists?(pages + ".kept").should be_true
      tree_of(pages).keys.any?(&.includes?("kept")).should be_false
    end
  end

  it "is still the fresh tree after a tap redrew one page" do
    with_published_copy do |engine, _, pages, ids|
      engine.answer(ids[:second], 0, 0, true)
      engine.publish(pages)
      tree_of(pages).should eq(fresh(engine))
    end
  end
end

private def attached(pages : String) : String
  File.join(pages, data_path(tree_of(pages)))
end

describe "what a publish leaves when it is stopped, or its list is not to be trusted" do
  it "writes a page and an attachment whole, under another name first" do
    with_published_copy do |engine, notes, pages, ids|
      page = File.join(pages, tree_of(pages).keys.find!(&.includes?("First.html")))
      data = attached(pages)
      with_scratch_path(".held") do |held_page|
        with_scratch_path(".held") do |held_data|
          # A second name for the file as it is: written in place, it would
          # change under this name too.
          File.link(page, held_page)
          File.link(data, held_data)
          before_page, before_data = File.read(page), File.read(data)
          notes.set_body(ids[:first], "one, changed")
          notes.attachments.remove(notes.attachments.list(ids[:first]).first)
          attach(notes, ids[:first], "data.txt", "other bytes " * 200)
          engine.publish(pages)
          File.read(held_page).should eq(before_page)
          File.read(held_data).should eq(before_data)
          File.exists?(pages + ".part").should be_false
        end
      end
    end
  end

  it "removes the list before the first file and saves it after the last" do
    with_scratch_path(".pages") do |pages|
      Dir.mkdir_p(pages)
      begin
        digest = ->(_a : Burl::Attachment) { "unused" }
        first = Burl::HtmlExport::Kept.new(pages, digest)
        first.page("a.html", "a")
        File.exists?(pages + ".kept").should be_false
        first.finish_tree
        File.exists?(pages + ".kept").should be_true
        second = Burl::HtmlExport::Kept.new(pages, digest)
        File.exists?(pages + ".kept").should be_false
        second.page("a.html", "b")
        File.exists?(pages + ".kept").should be_false
      ensure
        FileUtils.rm_rf(pages)
        File.delete?(pages + ".kept")
      end
    end
  end

  it "removes a deleted note's page in the same publish" do
    with_published_copy do |engine, notes, pages, ids|
      tree_of(pages).keys.any?(&.includes?("First.html")).should be_true
      notes.delete(ids[:first])
      engine.publish(pages)
      tree_of(pages).keys.any?(&.includes?("First.html")).should be_false
    end
  end

  {
    "is missing"               => ->(_list : String) { nil.as(String?) },
    "is damaged"               => ->(list : String) { (list + "half a li").as(String?) },
    "is from another version"  => ->(list : String) { list.sub("burl-kept 2 ", "burl-kept 1 ").as(String?) },
    "is not the list it wrote" => ->(_list : String) { "nonsense\n".as(String?) },
  }.each do |how, spoil|
    it "writes every file again when the list #{how}" do
      with_published_copy do |engine, _, pages, _|
        data = attached(pages)
        File.write(data, "x" * File.info(data).size)
        list = pages + ".kept"
        if text = spoil.call(File.read(list))
          File.write(list, text)
        else
          File.delete(list)
        end
        age(pages)
        engine.publish(pages)
        written(pages).should eq(tree_of(pages).keys.sort!)
        tree_of(pages).should eq(fresh(engine))
      end
    end
  end

  it "does not make a list by redrawing one page" do
    with_published_copy do |engine, _, pages, ids|
      File.delete(pages + ".kept")
      engine.answer(ids[:second], 0, 0, true)
      File.exists?(pages + ".kept").should be_false
    end
  end
end
