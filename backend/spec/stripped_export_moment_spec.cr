require "./spec_helper"

# Plan 196 S3, AC 3, for the stripped export (burl-3a's X1 on S3,
# 47debbaf): its copy is one moment of the notebook. Off the frame, the
# frame can commit while the export runs. The stripped copy is made by
# `VACUUM INTO` and then has its markdown tail appended, and the tail was
# read from the SOURCE after `Strip.apply!`, so a commit in that window
# gave a copy whose SQLite half and zip tail disagreed.
#
# The commit is injected inside `Strip.apply!`, which is that window,
# through the writer's own handle. `StrippedMoment.fired` is the control
# that it happened, and the source reading the new body is the control
# that it landed.
module StrippedMoment
  class_property writer : Burl::Notes? = nil
  class_property id = 0_i64
  class_property fired = 0
end

module Burl::Strip
  def self.apply!(path : String) : Report
    if writer = StrippedMoment.writer
      StrippedMoment.writer = nil
      writer.set_body(StrippedMoment.id, "AFTERMARK the frame typed this")
      StrippedMoment.fired += 1
    end
    previous_def
  end
end

# The file's zip tail alone: the bytes after its SQLite half, whose length
# the header gives (page size at offset 16, page count at offset 28).
private def zip_tail_of(path : String) : String
  bytes = File.read(path).to_slice
  page_size = IO::ByteFormat::BigEndian.decode(UInt16, bytes[16, 2]).to_i64
  page_size = 65536_i64 if page_size == 1
  pages = IO::ByteFormat::BigEndian.decode(UInt32, bytes[28, 4]).to_i64
  String.new(bytes[page_size * pages, bytes.size - page_size * pages])
end

describe "Database#publish_stripped_snapshot_to, with a commit mid-export" do
  it "gives a copy whose SQLite half and zip tail are one moment" do
    with_scratch_path do |path|
      writer = Burl::Database.create(path)
      notes = Burl::Notes.new(writer.db)
      id = notes.create(nil, "Kept").id
      notes.set_body(id, "BEFOREMARK as it stood")
      dest = path + ".stripped.burl"
      reader = Burl::Database.open_reader(path, query_only: false)
      begin
        StrippedMoment.writer = notes
        StrippedMoment.id = id
        reader.publish_stripped_snapshot_to(dest)
        StrippedMoment.fired.should eq(1)
        notes.find(id).not_nil!.body.should start_with("AFTERMARK")

        copy_body = DB.open("sqlite3://#{dest}") do |copy|
          copy.scalar("SELECT body FROM notes WHERE id = ?", id).as(String)
        end
        copy_body.should eq("BEFOREMARK as it stood")
        tail = zip_tail_of(dest)
        tail.should contain("BEFOREMARK as it stood")
        tail.should_not contain("AFTERMARK")
      ensure
        StrippedMoment.writer = nil
        reader.close
        writer.close
        File.delete?(dest)
      end
    end
  end
end
