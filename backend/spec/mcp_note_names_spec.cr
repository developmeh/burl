require "./spec_helper"
require "../src/burl/mcp"

# Every write tool, under every name the tool list gives for its note and
# for the other things a write names. The names are read from the list
# itself, so a tool or a name added later is covered here by itself.

# Integer arguments that are not the note a tool writes to. A new integer
# argument is taken as a note until it is listed here.
private NOT_A_NOTE = {"after_id", "link_threshold_mb", "line", "parent_line",
                      "before_line", "column", "table", "lines", "row", "v"}

# The arguments that name a note the guard is not asked about, and why.
# The note is still asserted unchanged.
private OWN_WORDS = {
  {"burl_note_move", "parent_id"}             => "the move refuses the destination itself",
  {"burl_attachment_move", "note"}            => "the step asks, and a move off an archived note is allowed",
  {"burl_task_move_to_note", "to"}            => "the step asks",
  {"burl_note_from_template", "template"}     => "copied from, not written",
  {"burl_note_from_template_one", "template"} => "copied from, not written",
}

# Tools whose business is a note that is put away: the archive itself, and
# the way out of Deleted.
private PUT_AWAY_IS_THE_JOB = {"burl_note_archive", "burl_note_restore"}

private ARCHIVED = /is archived: it is read-only\..*a person moves a note back/
private DELETED  = /is in Deleted: it is read-only.*burl_note_restore with its id puts back/

# One argument of a tool and the other names its description gives it.
private record Argument, names : Array(String), integer : Bool

# Other names are found only where a description ends "Also as a, b or c.".
# `unsaid` below holds that every name the code takes for a note is written so.
private def arguments_of(definition : Burl::MCP::Tools::Definition) : Array(Argument)
  properties = JSON.parse(definition.input_schema)["properties"]?.try(&.as_h) || {} of String => JSON::Any
  properties.compact_map do |key, property|
    type = property["type"]? || next
    types = type.as_a?.try(&.map(&.as_s)) || [type.as_s]
    others = property["description"]?.try(&.as_s.match(/Also as ([a-z_]+(?:(?:, | or )[a-z_]+)*)\.\z/)).try(&.[1].split(/, | or /))
    Argument.new([key] + (others || [] of String), types.includes?("integer"))
  end
end

# The names a write tool takes for its note that its text does not say: a
# name is taken when two different notes under it and the first name are
# refused as two.
private def unsaid(tools : Burl::MCP::Tools, definition : Burl::MCP::Tools::Definition,
                   one : Int64, other : Int64) : Array(String)
  argument = note_arguments(definition).find { |each| {"id", "note_id"}.includes?(each.names.first) }
  return [] of String unless argument
  first = argument.names.first
  ({"id", "note_id", "note"}.to_a - argument.names).select do |name|
    next false if name == first
    refused(tools, definition.name, {first => one, name => other}).to_s.includes?("pass one of them")
  end
end

private def required_of(definition : Burl::MCP::Tools::Definition) : Array(String)
  JSON.parse(definition.input_schema)["required"]?.try(&.as_a.map(&.as_s)) || [] of String
end

private def note_arguments(definition) : Array(Argument)
  arguments_of(definition).select { |argument| argument.integer && !NOT_A_NOTE.includes?(argument.names.first) }
end

private def write_tools(tools : Burl::MCP::Tools) : Array(Burl::MCP::Tools::Definition)
  tools.definitions.select { |definition| Burl::MCP::Tools::MUTATING.includes?(definition.name) }
end

private def with_note_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

# Everything a write could change.
private def contents(notes : Burl::Notes, db : Burl::Database, ids : Array(Int64)) : String
  parts = ids.map do |id|
    note = notes.find(id)
    "#{note.try(&.title)}|#{note.try(&.parent_id)}|#{note.try(&.body)}|#{notes.attachments.list(id).size}"
  end
  parts << db.db.scalar("SELECT count(*) FROM notes").to_s
  parts << db.db.scalar("SELECT count(*) FROM annotations").to_s
  parts.join('\n')
end

# The message a call is refused with, or nil when it is not.
private def refused(tools : Burl::MCP::Tools, tool : String, args : Hash) : String?
  tools.call(tool, JSON.parse(args.to_json))
  nil
rescue ex : Burl::MCP::Tools::ToolFailure | Burl::ReadOnly::Refused
  ex.message
end

describe "a write tool's note, under every name the tool list gives it" do
  it "reads the other names from the list" do
    with_note_tools do |tools, _, _|
      names = write_tools(tools).to_h do |definition|
        {definition.name, note_arguments(definition).flat_map(&.names)}
      end
      names["burl_note_append"].should eq(["id", "note_id", "note"])
      names["burl_note_set_line"].should eq(["id", "note_id", "note"])
      names["burl_attachment_add"].should eq(["note_id", "id"])
    end
  end

  it "says every name it takes for the note" do
    with_note_tools do |tools, notes, _|
      one = notes.create(nil, "One", body: "a").id
      other = notes.create(nil, "Other", body: "b").id
      missing = write_tools(tools).compact_map do |definition|
        names = unsaid(tools, definition, one, other)
        {definition.name, names} unless names.empty?
      end
      missing.should eq([] of {String, Array(String)})

      # Planted: the same tool with the sentence taken out of its text.
      append = write_tools(tools).find! { |definition| definition.name == "burl_note_append" }
      silent = Burl::MCP::Tools::Definition.new(append.name, append.title, append.description,
        append.input_schema.gsub(" Also as note_id or note.", ""))
      unsaid(tools, silent, one, other).should eq(["note_id", "note"])
    end
  end

  {"archived" => ARCHIVED, "in Deleted" => DELETED}.each do |state, words|
    it "leaves a note that is #{state} alone, and says where the way back is" do
      with_note_tools do |tools, notes, db|
        away = notes.create(nil, "Away", body: "one\ntwo")
        live = notes.create(nil, "Live", body: "one")
        state == "archived" ? Burl::Archive.archive!(notes, away.id) : Burl::Deleted.trash!(notes, away.id)
        wrong = [] of String
        covered = 0
        write_tools(tools).each do |definition|
          tool = definition.name
          next if PUT_AWAY_IS_THE_JOB.includes?(tool)
          arguments = note_arguments(definition)
          required = arguments.map(&.names.first).select { |name| required_of(definition).includes?(name) }
          arguments.each do |argument|
            argument.names.each do |name|
              values = argument.names.size > 1 ? [away.id, away.id.to_s] : [away.id]
              values.each do |value|
                call = {} of String => Int64 | String
                required.each { |other| call[other] = live.id unless other == argument.names.first }
                call[name] = value
                before = contents(notes, db, [away.id, live.id])
                message = refused(tools, tool, call)
                covered += 1
                wrong << "#{tool} #{call.to_json} changed the file" unless contents(notes, db, [away.id, live.id]) == before
                next if OWN_WORDS.has_key?({tool, name})
                wrong << "#{tool} #{call.to_json}: #{message.inspect}" unless message.try(&.matches?(words))
              end
            end
          end
        end
        wrong.should eq([] of String)
        covered.should be > 30
      end
    end
  end

  it "takes a string of digits for a note where it takes other names" do
    with_note_tools do |tools, notes, _|
      note = notes.create(nil, "Log", body: "first")
      line = notes.blocks.of(note.id)[0].stable_id
      refused(tools, "burl_note_append", {"id" => note.id.to_s, "text" => "second"}).should be_nil
      refused(tools, "burl_note_set_line", {"id" => note.id.to_s, "stable_id" => line, "text" => "1st", "force" => true}).should be_nil
      file = File.tempname("note-names", ".txt")
      File.write(file, "a")
      begin
        refused(tools, "burl_attachment_add", {"note_id" => note.id.to_s, "path" => file}).should be_nil
      ensure
        File.delete(file)
      end
    end
  end

  it "refuses two names with two values, naming both, and takes one value twice" do
    with_note_tools do |tools, notes, db|
      note = notes.create(nil, "Log", body: "first\nsecond")
      other = notes.create(nil, "Other", body: "x")
      lines = notes.blocks.of(note.id).map(&.stable_id)
      file = File.tempname("note-names", ".txt")
      File.write(file, "a")
      # A call of each tool that is right but for the argument under test.
      base = {
        "burl_note_append"    => {"id" => note.id, "text" => "more"},
        "burl_note_set_line"  => {"id" => note.id, "stable_id" => lines[0], "text" => "x", "force" => true},
        "burl_attachment_add" => {"note_id" => note.id, "path" => file},
      }
      second = {"id" => other.id, "note_id" => other.id, "text" => "else", "stable_id" => lines[1], "path" => "#{file}.other"}
      begin
        seen = 0
        write_tools(tools).each do |definition|
          arguments_of(definition).select { |argument| argument.names.size > 1 }.each do |argument|
            call = base[definition.name]? || fail "#{definition.name} takes another name and has no call here"
            first = argument.names.first
            given = call[first]
            different = second[first]? || fail "#{first} has no second value here"
            argument.names[1..].each do |alias_name|
              seen += 1
              args = call.to_h { |key, value| {key.as(String), value.as(Int64 | String | Bool)} }
              args[alias_name] = different
              before = contents(notes, db, [note.id, other.id])
              message = refused(tools, definition.name, args).to_s
              message.should contain(first)
              message.should contain(alias_name)
              message.should contain("pass one of them")
              contents(notes, db, [note.id, other.id]).should eq(before)

              args[alias_name] = given
              refused(tools, definition.name, args).to_s.should_not contain("pass one of them")
            end
          end
        end
        seen.should be >= 8
      ensure
        File.delete(file)
      end
    end
  end

  it "refuses a write tool that is given no note it knows" do
    with_note_tools do |tools, notes, db|
      note = notes.create(nil, "Log", body: "first")
      file = File.tempname("note-names", ".txt")
      File.write(file, "a")
      begin
        before = contents(notes, db, [note.id])
        refused(tools, "burl_note_append", {"nid" => note.id, "text" => "x"}).to_s.should contain("id is required")
        refused(tools, "burl_note_set_line", {"nid" => note.id, "text" => "x"}).to_s.should contain("id is required")
        refused(tools, "burl_attachment_add", {"nid" => note.id, "path" => file}).to_s.should contain("note_id is required")
        contents(notes, db, [note.id]).should eq(before)
      ensure
        File.delete(file)
      end
    end
  end
end
