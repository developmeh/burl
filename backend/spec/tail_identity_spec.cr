require "./spec_helper"

# Plan 1509: an autosave rebuilds the whole lean tail (ADR-0011), and
# building it at an exact size instead of a growing buffer
# (ZipWriter.size_of) must not change one byte of what is written. This
# spec carries the writer as it was before, verbatim, and checks the tail
# every save writes against it, over a long seeded sequence of edits:
# creates, body edits (unicode, citations, empty, a 3,000-line note),
# renames, format changes, deletes, compaction, and reopening the file in
# between (burl-coordinator's conditions).

# The writer before plan 1509, copied unchanged: the reference.
private module OldTail
  def self.build(entries : Array(Burl::ZipWriter::Entry), at : Time) : Bytes
    io = IO::Memory.new
    central = IO::Memory.new
    dos_time, dos_date = dos_datetime(at)
    entries.each do |entry|
      offset = io.pos.to_u32
      crc = Digest::CRC32.checksum(entry.data)
      name_bytes = entry.name.to_slice
      size = entry.data.size.to_u32
      io.write_bytes(Burl::ZipWriter::LOCAL_FILE_SIG, IO::ByteFormat::LittleEndian)
      io.write_bytes(20_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(dos_time, IO::ByteFormat::LittleEndian)
      io.write_bytes(dos_date, IO::ByteFormat::LittleEndian)
      io.write_bytes(crc, IO::ByteFormat::LittleEndian)
      io.write_bytes(size, IO::ByteFormat::LittleEndian)
      io.write_bytes(size, IO::ByteFormat::LittleEndian)
      io.write_bytes(name_bytes.size.to_u16, IO::ByteFormat::LittleEndian)
      io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      io.write(name_bytes)
      io.write(entry.data)
      central.write_bytes(Burl::ZipWriter::CENTRAL_DIR_SIG, IO::ByteFormat::LittleEndian)
      central.write_bytes(20_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(20_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(dos_time, IO::ByteFormat::LittleEndian)
      central.write_bytes(dos_date, IO::ByteFormat::LittleEndian)
      central.write_bytes(crc, IO::ByteFormat::LittleEndian)
      central.write_bytes(size, IO::ByteFormat::LittleEndian)
      central.write_bytes(size, IO::ByteFormat::LittleEndian)
      central.write_bytes(name_bytes.size.to_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
      central.write_bytes(0_u32, IO::ByteFormat::LittleEndian)
      central.write_bytes(offset, IO::ByteFormat::LittleEndian)
      central.write(name_bytes)
    end
    central_offset = io.pos.to_u32
    central_size = central.pos.to_u32
    io.write(central.to_slice)
    io.write_bytes(Burl::ZipWriter::EOCD_SIG, IO::ByteFormat::LittleEndian)
    io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(entries.size.to_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(entries.size.to_u16, IO::ByteFormat::LittleEndian)
    io.write_bytes(central_size, IO::ByteFormat::LittleEndian)
    io.write_bytes(central_offset, IO::ByteFormat::LittleEndian)
    io.write_bytes(0_u16, IO::ByteFormat::LittleEndian)
    io.to_slice.dup
  end

  def self.dos_datetime(t : Time) : {UInt16, UInt16}
    time = (t.hour.to_u16 << 11) | (t.minute.to_u16 << 5) | (t.second.to_u16 // 2)
    date = ((t.year - 1980).to_u16 << 9) | (t.month.to_u16 << 5) | t.day.to_u16
    {time, date}
  end

  # `#tail_entries` and `#notes_as_markdown` as they were, read through
  # the database's own session, with the old interpolation.
  def self.entries(db : Burl::Database) : Array(Burl::ZipWriter::Entry)
    session = db.db
    rows = [] of {Int64, String, String, String}
    session.query "SELECT id, title, body, format FROM notes ORDER BY id" do |rs|
      rs.each { rows << {rs.read(Int64), rs.read(String), rs.read(String), rs.read(String)} }
    end
    notes = Burl::Notes.new(session)
    entries = [Burl::ZipWriter::Entry.new("README.txt", Burl::Database::README_TEXT.to_slice)]
    rows.each do |(id, title, body, format)|
      body = cited(notes, body) if format == "markdown"
      entries << Burl::ZipWriter::Entry.new("notes/#{id}-#{title}.md", "# #{title}\n\n#{body}\n".to_slice)
    end
    entries
  end

  def self.cited(notes : Burl::Notes, body : String) : String
    return body unless body.includes?("![[")
    Burl::Citations.to_markdown_footnotes(body) do |line_id|
      block = notes.blocks.find(line_id)
      source = block.try { |b| notes.find(b.note_id) }
      Burl::Citations::Line.new(block.not_nil!.text, source.title) if block && source
    end
  end

  def self.timestamp(db : Burl::Database) : Time
    newest = db.db.scalar("SELECT MAX(updated_at) FROM notes").as(String?)
    return Time.utc(1980, 1, 1) unless newest
    (Time.parse_rfc3339(newest) rescue Time.utc(1980, 1, 1)).clamp(Time.utc(1980, 1, 1), Time.utc(2107, 12, 31))
  end

  def self.tail(db : Burl::Database) : Bytes
    build(entries(db), timestamp(db))
  end
end

private def tail_on_disk(path : String, size : Int32) : Bytes
  bytes = File.read(path).to_slice
  bytes[bytes.size - size, size]
end

private WORDS = %w(burl note tree é ünïcode 漢字 tab\tbed "quoted" ![[ ]] ** # - [ ] x)

private def random_body(rng : Random, lines : Int32 = rng.rand(0..12)) : String
  (1..lines).map { (1..rng.rand(0..9)).map { WORDS.sample(rng) }.join(' ') }.join('\n')
end

describe "the lean tail an autosave writes (plan 1509)" do
  it "is byte-identical to the writer before exact sizing, over 400 seeded edits with compaction and reopens" do
    rng = Random.new(1509)
    path = File.tempname("burl-tail-identity", ".burl")
    db = Burl::Database.create(path)
    ids = [] of Int64
    saves = 0
    begin
      400.times do |step|
        notes = Burl::Notes.new(db.db)
        case rng.rand(100)
        when 0...30
          parent = ids.empty? || rng.rand(3) == 0 ? nil : ids.sample(rng)
          ids << notes.create(parent, "n#{step} #{WORDS.sample(rng)}", body: random_body(rng)).id
        when 30...65
          ids << notes.create(nil, "first #{step}").id if ids.empty?
          notes.set_body(ids.sample(rng), random_body(rng))
        when 65...73
          notes.rename(ids.sample(rng), "renamed #{step} #{WORDS.sample(rng)}") unless ids.empty?
        when 73...78
          notes.set_format(ids.sample(rng), %w(markdown plain todotxt).sample(rng)) unless ids.empty?
        when 78...85
          unless ids.empty?
            gone = ids.sample(rng)
            notes.delete(gone)
            ids.reject! { |id| Burl::Notes.new(db.db).find(id).nil? }
          end
        when 85...88
          # A 3,000-line note, the size whose growing buffers this fixes.
          ids << notes.create(nil, "long #{step}", body: random_body(rng, 3_000)).id
        when 88...92
          db.compact!
        when 92...96
          db.close
          db = Burl::Database.open(path)
        else
          notes.set_body(ids.sample(rng), "") unless ids.empty?
        end
        db.save
        saves += 1
        expected = OldTail.tail(db)
        Burl::ZipWriter.size_of(OldTail.entries(db)).should eq(expected.size)
        tail_on_disk(path, expected.size).should eq(expected)
      end
    ensure
      db.close
      File.delete(path) if File.exists?(path)
      File.delete("#{path}-wal") if File.exists?("#{path}-wal")
      File.delete("#{path}-shm") if File.exists?("#{path}-shm")
    end
    saves.should eq(400)
  end

  it "sizes the stream exactly, and writes the same bytes as the writer before" do
    entries = [Burl::ZipWriter::Entry.new("README.txt", "hi".to_slice),
               Burl::ZipWriter::Entry.new("notes/1-é.md", "# é\n\n漢字\n".to_slice)]
    built = Burl::ZipWriter.build(entries, at: Time.utc(2026, 11, 20))
    built.size.should eq(Burl::ZipWriter.size_of(entries))
    built.should eq(OldTail.build(entries, Time.utc(2026, 11, 20)))
  end
end
