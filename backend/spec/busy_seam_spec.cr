require "./spec_helper"

# `spec/support/busy.cr`'s seam (#382, plan 281 BUSYWAIT) shortens the
# busy timeout for a spec that holds a lock on purpose. These examples
# hold the line that it cannot shorten anything else: outside the block
# every open still gets `Database::BUSY_TIMEOUT_MS`, which is still five
# seconds, and nothing under `src/` can reach the seam at all.

private def busy_timeout(db : Burl::Database) : Int64
  db.db.using_connection { |conn| conn.scalar("PRAGMA busy_timeout").as(Int64) }
end

describe "the busy timeout a production open gets (BUSYWAIT)" do
  it "is five seconds" do
    Burl::Database::BUSY_TIMEOUT_MS.should eq(5_000)
  end

  it "is BUSY_TIMEOUT_MS on a created, an opened and a reader's connection" do
    with_test_db do |db|
      busy_timeout(db).should eq(Burl::Database::BUSY_TIMEOUT_MS)
      db.save
      opened = Burl::Database.open(db.path)
      begin
        busy_timeout(opened).should eq(Burl::Database::BUSY_TIMEOUT_MS)
      ensure
        opened.close
      end
      reader = Burl::Database.open_reader(db.path)
      begin
        busy_timeout(reader).should eq(Burl::Database::BUSY_TIMEOUT_MS)
      ensure
        reader.close
      end
    end
  end

  it "is shortened only inside with_short_busy_timeout, and only for opens made there" do
    with_test_db do |outside|
      with_short_busy_timeout do
        with_test_db do |inside|
          busy_timeout(inside).should eq(Burl::SpecBusy::SHORT_MS)
        end
        busy_timeout(outside).should eq(Burl::Database::BUSY_TIMEOUT_MS)
      end
      outside.save
      after = Burl::Database.open(outside.path)
      begin
        busy_timeout(after).should eq(Burl::Database::BUSY_TIMEOUT_MS)
      ensure
        after.close
      end
    end
  end

  it "is not reachable from src/: no source file names the seam" do
    src = File.expand_path("../src", __DIR__)
    Dir.glob(File.join(src, "**", "*.cr")).size.should be > 50
    named = Dir.glob(File.join(src, "**", "*.cr")).select do |file|
      File.read(file).matches?(/SpecBusy|with_short_busy_timeout|busy_wait/)
    end
    named.should eq([] of String)
  end
end
