require "./spec_helper"

# `MainFile.key_of` reads the descriptor out of SQLite's `unixFile`, a
# struct `sqlite3.h` does not declare. These check that what it reads is
# the descriptor SQLite has open on the notebook, on this SQLite.
describe Burl::MainFile do
  it "reads a descriptor this process has open on the notebook" do
    {% unless flag?(:linux) %}
      pending!("reads /proc/self/fd, which only Linux has")
    {% end %}
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        key = db.db.using_connection { |conn| Burl::MainFile.key_of(conn) }
        key.should eq(Burl::Database.file_key(path))
        on_notebook = Dir.children("/proc/self/fd").select do |fd|
          File.readlink("/proc/self/fd/#{fd}") == File.realpath(path) rescue false
        end
        on_notebook.should_not be_empty
      ensure
        db.close
      end
    end
  end

  it "still names the opened file after another is renamed onto its path" do
    with_scratch_path do |path|
      db = Burl::Database.create(path)
      begin
        opened = Burl::Database.file_key(path)
        Burl::Database.create("#{path}.y").close
        File.rename("#{path}.y", path)
        Burl::Database.file_key(path).should_not eq(opened)
        db.db.using_connection { |conn| Burl::MainFile.key_of(conn) }.should eq(opened)
      ensure
        db.close
      end
    end
  end
end
