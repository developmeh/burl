require "./spec_helper"

# Plan 430's manifest read guard (existing_file_connection.cr): the render
# manifest is written after the database has closed, and a section that
# reads the notebook then fails, naming the section.
private def mg_read(path : String) : Nil
  db = Burl::Database.open(path)
  begin
    db.db.scalar("SELECT 1")
  ensure
    db.close
  end
end

describe Burl::ManifestGuard do
  # Predicted: with a section named, opening a notebook raises, naming the
  # section, and records it. The control: with none named, the same open
  # reads.
  it "fails a read made while a section is named, naming the section" do
    with_test_db do |db|
      mg_read(db.path)
      error = expect_raises(Burl::ManifestReadError) do
        Burl::ManifestGuard.in_section("manifest_example") { mg_read(db.path) }
      end
      error.message.not_nil!.should contain("in manifest_example")
      Burl::ManifestGuard.section.should be_nil
    end
  end

  # Predicted: a helper that swallows the read's error with a bare rescue
  # still fails the write, which raises at its end naming the section.
  it "fails the write when a helper rescued the read" do
    with_test_db do |db|
      error = expect_raises(Burl::ManifestReadError) do
        Burl::ManifestGuard.watching do
          Burl::ManifestGuard.in_section("manifest_rescuing") do
            begin
              mg_read(db.path)
            rescue
              # A helper's quiet default.
            end
          end
        end
      end
      error.message.not_nil!.should contain("in manifest_rescuing")
      error.message.not_nil!.should contain("rescued")
      Burl::ManifestGuard.violation.should be_nil
      Burl::ManifestGuard.section.should be_nil
    end
  end

  # Predicted: a write whose sections read nothing passes, and a section
  # that raises leaves no section named after it.
  it "passes a write that reads nothing, and clears the section after a raise" do
    Burl::ManifestGuard.watching do
      Burl::ManifestGuard.in_section("manifest_quiet") { 1 + 1 }
    end
    expect_raises(Exception, "boom") do
      Burl::ManifestGuard.in_section("manifest_boom") { raise "boom" }
    end
    Burl::ManifestGuard.section.should be_nil
  end
end
