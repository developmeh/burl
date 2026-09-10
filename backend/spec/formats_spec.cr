require "./spec_helper"
require "../src/burl/mcp"

# The guard `Burl::Note::FORMATS` is worth having (ticket #170).
#
# `notes.format` used to be a closed set enumerated by hand in ten
# places with nothing checking they agreed, and adding one value --
# `code`, ticket #160 -- cost 163 files and seven commits. The fix was
# one canonical list with the live sites derived from it, and *this file
# is the half of the fix that makes it stay true*. Without a spec that
# fails when a value is added in one place and not the others, a
# canonical list is not a single source of truth, it is an eleventh
# copy.
#
# So the question every example here asks is the same one: **if somebody
# adds a sixth format, does the suite tell them what they still have to
# touch?** Concretely, they must edit schema.sql's CHECK and
# `Note::FORMATS`, and doing either one alone fails below. Everything
# else -- `MCP::Tools::FORMATS`, both published tool schemas, the UI's
# format menu -- derives, so it cannot be forgotten; what these examples
# add is that it cannot quietly stop deriving either.
#
# Two things are deliberately *not* asserted here:
#
#   - **The historical CHECKs.** `Migrate#to_v1` and `#to_v9` and both
#     `spec/fixtures/*.sql` schemas hold their own format lists, and a
#     spec that made them agree with `Note::FORMATS` would enforce
#     exactly the bug their comments warn about: they are snapshots of
#     what the schema *was*, and `#to_v1`'s four values are correct
#     because they are stale. `migrate_spec.cr` already checks the thing
#     that does matter -- that a migrated database's schema matches a
#     freshly created one's.
#
#   - **`App::CONTEXT_MENU_FORMATS`.** It lives behind raylib, which
#     `ui/spec` deliberately never links, so there is no spec that could
#     reach it. It does not need one: since #170 it is *computed* from
#     `Note::FORMATS` by applying an order to it, so a missing entry is
#     unrepresentable rather than merely untested. That is the stronger
#     guarantee, and the reason it was worth restructuring instead of
#     asserting.
describe "notes.format's canonical set" do
  # The CHECK, read back out of the schema the binary actually applies.
  #
  # `Database::SCHEMA_SQL` rather than `File.read` of `db/schema.sql`:
  # it is the compile-time-embedded copy, so this reads the same bytes
  # `Database.create` executes even from a spec binary run somewhere
  # else entirely.
  #
  # SQL comments are stripped first, and not for tidiness -- schema.sql's
  # own comment about this constraint contains the words
  # `CHECK (format IN (...))`, and a regex run over the raw text would
  # match the *prose* before the constraint and cheerfully compare
  # against `...`. `migrate_spec.cr`'s `normalize_sql` strips comments
  # the same way for a related reason.
  schema_formats = begin
    ddl = Burl::Database::SCHEMA_SQL.lines.map(&.sub(/--.*$/, "")).join("\n")
    matches = ddl.scan(/CHECK\s*\(\s*format\s+IN\s*\(([^)]+)\)\s*\)/)
    # Exactly one, asserted rather than assumed: a regex that silently
    # matched nothing would make every example below pass vacuously,
    # which is the one failure mode a guard spec must not have.
    raise "expected exactly 1 format CHECK in schema.sql, found #{matches.size}" \
      unless matches.size == 1
    matches[0][1].split(',').map(&.strip.strip('\''))
  end

  it "is what schema.sql's CHECK constraint says it is" do
    # The load-bearing example. schema.sql's CHECK is the authority --
    # it is SQL text SQLite applies before any Crystal runs, so it
    # cannot be interpolated from the constant -- which makes
    # `Note::FORMATS` a mirror, and a mirror is only safe while
    # something compares it to what it reflects. This is that
    # comparison, and it fails in *both* directions: a value added to
    # schema.sql alone and a value added to the constant alone are the
    # same failure here.
    # `view` (#500) is admitted by the CHECK and deliberately absent from
    # `FORMATS`: a smart view is made by keeping a search and never by
    # setting a note's format, so the settable set and the storable set
    # differ by exactly that word.
    schema_formats.sort.should eq((Burl::Note::FORMATS + [Burl::Note::VIEW_FORMAT]).sort)
  end

  it "is exactly the set the database will accept" do
    # The CHECK parsed above is text; this is the constraint running.
    # Between them they close the gap where the regex is right about the
    # file and the file is not what got applied.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      Burl::Note::FORMATS.each do |format|
        note = notes.create(nil, "A #{format} note", format: format)
        notes.find(note.id).try(&.format).should eq(format)
      end
      expect_raises(SQLite3::Exception) { notes.create(nil, "Bad", format: "rtf") }
    end
  end

  it "is the set the MCP tool surface validates against" do
    # `Tools::FORMATS` *is* `Note::FORMATS` since #170, so this reads as
    # a tautology -- and that is the point of writing it down. It was a
    # fourth hand-typed spelling of the same five strings, and the
    # failure it produced was a `ToolFailure` rejecting a value the
    # database was perfectly happy with, with nothing in the message to
    # say the tool layer had simply fallen behind.
    Burl::MCP::Tools::FORMATS.to_a.should eq(Burl::Note::FORMATS)
  end

  it "is the set every published tool schema advertises" do
    # The sharp end of #170. These enums live inside JSON *string
    # literals*: no compiler, no type and no call site reaches into one,
    # so before this they were the copies most able to rot and least
    # able to say so. A server that accepts a format its own advertised
    # schema calls invalid fails as a client-side validation error with
    # nothing pointing at a heredoc.
    #
    # Every definition carrying a `format` property, found by looking
    # rather than by name: the two that have one today are
    # `burl_note_create` and `burl_note_set_format`, but a *third* tool
    # added later with a hand-written enum is precisely the regression
    # worth catching, and naming the pair would not catch it.
    #
    # The enums are interpolated from `Tools::FORMAT_ENUM` now, so this
    # cannot fail by drift -- only by somebody typing a list back in.
    # That is the regression this spec exists to make loud.
    checked = 0
    Burl::MCP::Tools::DEFINITIONS.each do |definition|
      schema = JSON.parse(definition.input_schema)
      next unless format = schema["properties"]?.try(&.["format"]?)
      checked += 1
      format["enum"].as_a.map(&.as_s).should eq(Burl::Note::FORMATS)
    end
    # Same vacuity guard as the CHECK regex above: a `properties` shape
    # that changed would make the loop body never run.
    checked.should be >= 2
  end

  it "round-trips every format through the MCP tool" do
    # The three layers agreeing at runtime rather than one at a time:
    # the published schema advertises the value, `#validate_format`
    # allows it, and the CHECK stores it. A format that any one of those
    # disagreed about is a format a model would be told to use and then
    # refused, which is the bug shape #170 was filed to make impossible.
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      tools = Burl::MCP::Tools.new(notes, db)
      note = notes.create(nil, "Note")
      Burl::Note::FORMATS.each do |format|
        tools.call("burl_note_set_format",
          JSON.parse(%({"id":#{note.id},"format":#{format.to_json}})))
        notes.find(note.id).not_nil!.format.should eq(format)
      end
      expect_raises(Burl::MCP::Tools::ToolFailure, /format must be one of/) do
        tools.call("burl_note_set_format", JSON.parse(%({"id":#{note.id},"format":"rtf"})))
      end
    end
  end
end
