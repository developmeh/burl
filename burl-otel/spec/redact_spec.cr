require "./spec_helper"

# Stand-ins for the backend classes the allowlist names. The allowlist
# matches on `#class.name`, so these carry the real names -- which is
# the point of matching by name rather than by type: `backend/` is not
# on this shard's require path and ADR-0044 §5 says it must not become
# one.
module Burl
  module Migrate
    class Error < Exception; end
  end

  module Notes
    class TooManyNotesError < Exception; end
  end

  module ZipWriter
    class TooManyEntriesError < Exception; end
  end

  # The real `Burl::Database::CheckpointBusy` is a `SQLite3::Exception`
  # whose message is `"#{@path}: the WAL could not be checkpointed ..."`
  # (`backend/src/burl/database.cr:99`, read 2026-09-24). The path in
  # this stand-in is what the assertion below is about.
  module Database
    class CheckpointBusy < Exception; end
  end
end

# A subclass of an allowlisted class, of the kind somebody adds next
# year without reading what its messages carry. It exists only for the
# exact-match example.
class LateMigrateSubclass < Burl::Migrate::Error; end

private def attributes_of(redactor : Burl::OTel::Redactor, exception : Exception) : Burl::OTel::Attributes
  redactor.call(exception)
end

describe Burl::OTel::Redact do
  describe "the default, which is the private one" do
    it "withholds the message of a class that is not on the list" do
      # The failure direction is always "too little detail". This is the
      # same shape `Tracer::DEFAULT_REDACTOR` produces, and it has to
      # be: a reader looking at a trace cannot tell which redactor wrote
      # an event, so a second spelling would read as a second meaning.
      attributes = attributes_of(
        Burl::OTel::Redact.redactor,
        ArgumentError.new("notes.title = 'Paul''s private thing'")
      )

      attributes["exception.type"].should eq("ArgumentError")
      attributes[Burl::OTel::Redact::WITHHELD_KEY].should eq(true)
      attributes.has_key?("exception.message").should be_false
    end

    it "spells the withholding notice exactly as Tracer::DEFAULT_REDACTOR does" do
      mine = attributes_of(Burl::OTel::Redact.redactor, ArgumentError.new("x"))
      theirs = Burl::OTel::Tracer::DEFAULT_REDACTOR.call(ArgumentError.new("x"))

      mine.keys.should eq(theirs.keys)
      mine[Burl::OTel::Redact::WITHHELD_KEY].should eq(theirs[Burl::OTel::Redact::WITHHELD_KEY])
    end

    it "never emits a stacktrace, because a Crystal backtrace carries absolute paths" do
      exception = ArgumentError.new("x")
      begin
        raise exception
      rescue
        # Now it has a populated callstack, which is the only state in
        # which this assertion could fail.
      end

      attributes = attributes_of(Burl::OTel::Redact.redactor, exception)
      attributes.has_key?("exception.stacktrace").should be_false
    end
  end

  describe "the allowlist" do
    it "emits the message of Burl::Migrate::Error verbatim" do
      # The entry #563 asked for. `Migrate.check_foreign_keys` is the
      # class's only construction site and its message is table names,
      # rowids and foreign-key indices -- burl's own schema.
      attributes = attributes_of(
        Burl::OTel::Redact.redactor,
        Burl::Migrate::Error.new("migration left dangling references: blocks row 7 -> notes (fk 0)")
      )

      attributes["exception.type"].should eq("Burl::Migrate::Error")
      attributes["exception.message"].should eq("migration left dangling references: blocks row 7 -> notes (fk 0)")
      attributes.has_key?(Burl::OTel::Redact::WITHHELD_KEY).should be_false
    end

    it "emits the two limit errors, whose whole message is prose and a count" do
      redactor = Burl::OTel::Redact.redactor

      notes = attributes_of(redactor, Burl::Notes::TooManyNotesError.new("cannot create note: this .burl already holds 65535 notes"))
      notes["exception.message"].as(String).should contain("65535")

      zip = attributes_of(redactor, Burl::ZipWriter::TooManyEntriesError.new("cannot write 65536 ZIP entries"))
      zip["exception.message"].as(String).should contain("65536")
    end

    # **The departure from what #563 listed, asserted rather than left
    # in a comment.** `CheckpointBusy`'s message is built as
    # `"#{@path}: ..."`, so it carries the absolute path of the
    # person's notebook. ADR-0044 §3 makes the database path the one
    # hard case and splits it -- a stable hash by default, the real path
    # only under `BURL_TRACE_PATHS=1` -- and an allowlisted
    # `exception.message` is a channel with no such gate on it.
    it "does NOT emit Burl::Database::CheckpointBusy, whose message carries the notebook path" do
      attributes = attributes_of(
        Burl::OTel::Redact.redactor,
        Burl::Database::CheckpointBusy.new(
          "/home/paul/notes/private.burl: the WAL could not be checkpointed - " \
          "another reader is holding it open, so nothing was written"
        )
      )

      attributes["exception.type"].should eq("Burl::Database::CheckpointBusy")
      attributes.has_key?("exception.message").should be_false
      attributes[Burl::OTel::Redact::WITHHELD_KEY].should eq(true)
    end

    it "matches the exact class name and never an ancestor's" do
      # A subclass added next year would otherwise inherit its parent's
      # place on the list without anybody reading its messages.
      attributes = attributes_of(Burl::OTel::Redact.redactor, LateMigrateSubclass.new("a message somebody added next year"))

      attributes.has_key?("exception.message").should be_false
      attributes[Burl::OTel::Redact::WITHHELD_KEY].should eq(true)
    end

    it "takes a caller-supplied list" do
      redactor = Burl::OTel::Redact.redactor(["ArgumentError"])
      attributes = attributes_of(redactor, ArgumentError.new("allowed now"))

      attributes["exception.message"].should eq("allowed now")
    end

    it "withholds for an allowlisted class that is not the one raised" do
      # The positive control for the example above: the same redactor,
      # a different class, and silence. Without it "the allowlist
      # works" is satisfied by a redactor that emits every message.
      redactor = Burl::OTel::Redact.redactor(["ArgumentError"])
      attributes = attributes_of(redactor, KeyError.new("not allowed"))

      attributes.has_key?("exception.message").should be_false
    end
  end

  describe "refusals" do
    it "refuses Exception, which is what a bare `raise \"string\"` produces" do
      expect_raises(ArgumentError, /may not be allowlisted/) do
        Burl::OTel::Redact.redactor(["Exception"])
      end
    end

    it "refuses SQLite3::Exception, the class a constraint failure arrives as" do
      expect_raises(ArgumentError, /SQLite3::Exception/) do
        Burl::OTel::Redact.redactor(["SQLite3::Exception"])
      end
    end

    it "refuses at construction rather than filtering at emission time" do
      # ADR-0044 §7's shape applied to this setting: a name dropped from
      # a list without a word is a configuration somebody believes is in
      # force. A redactor that silently ignored the entry would be
      # indistinguishable from one that honoured it until the day it
      # mattered.
      expect_raises(ArgumentError) do
        Burl::OTel::Redact.validate(["Burl::Migrate::Error", "Exception"])
      end
    end

    it "does not refuse the default list, which is the control for the three above" do
      Burl::OTel::Redact.validate(Burl::OTel::Redact::DEFAULT_ALLOWLIST).size.should eq(3)
    end
  end

  describe "the message itself" do
    it "clamps a long message and says that it did" do
      long = "x" * (Burl::OTel::Redact::MESSAGE_LIMIT + 50)
      attributes = attributes_of(Burl::OTel::Redact.redactor, Burl::Migrate::Error.new(long))

      attributes["exception.message"].as(String).size.should eq(Burl::OTel::Redact::MESSAGE_LIMIT)
      attributes[Burl::OTel::Redact::TRUNCATED_KEY].should eq(true)
    end

    it "does not claim truncation on a message that fit" do
      attributes = attributes_of(Burl::OTel::Redact.redactor, Burl::Migrate::Error.new("short"))

      attributes.has_key?(Burl::OTel::Redact::TRUNCATED_KEY).should be_false
    end

    it "emits neither attribute for an allowlisted exception with no message" do
      # Not a withholding: nothing was withheld. The semantic convention
      # makes `exception.message` optional, so omitting it is
      # conformant, and a notice here would claim a redaction that did
      # not happen.
      attributes = attributes_of(Burl::OTel::Redact.redactor, Burl::Migrate::Error.new(""))

      attributes.has_key?("exception.message").should be_false
      attributes.has_key?(Burl::OTel::Redact::WITHHELD_KEY).should be_false
      attributes["exception.type"].should eq("Burl::Migrate::Error")
    end
  end

  it "is usable as a Tracer's redactor, which is the only thing it is for" do
    captured = [] of Burl::OTel::Span
    tracer = Burl::OTel::Tracer.new(
      ->(span : Burl::OTel::Span) { captured << span; nil },
      Burl::OTel::Redact.redactor,
    )

    expect_raises(Burl::Migrate::Error) do
      tracer.span("burl.db.migrate") do
        raise Burl::Migrate::Error.new("migration left dangling references: blocks row 7 -> notes (fk 0)")
      end
    end

    event = captured.first.events.first
    event.name.should eq("exception")
    event.attributes["exception.message"].as(String).should contain("dangling references")
  end
end
