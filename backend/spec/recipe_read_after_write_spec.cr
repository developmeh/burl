require "./spec_helper"

# A later step reads what an earlier step changed (note 3179). Each row is a
# write, each column a read. The two in one recipe give what they give in
# two, and the preview shows that or says the line it is known after.

private RAW_DAY = Time.utc(2026, 12, 30)

private record Writer, label : String, lines : Array(String)
private record Reader, label : String, after : Array(String), before : Array(String) = [] of String

private def said(line : String) : String
  %(Add text "#{line}" to [[Out]])
end

private def listed(label : String, step : String) : Reader
  Reader.new(label, ["#{step} as k", said("got {k}")])
end

private def held(field : String) : Reader
  Reader.new("a held note's #{field}", [said("got {page.#{field}}")],
    ["Find note linking to [[Hub]] as m", "Decompose m as page and more"])
end

# A write made inside a verb note, one note and then each of a list.
private VERB = "Verb: Shelve {p: note}\n  Doc: Archives one.\n  p: the note\n  Archive p"

private VERBS = "Verb: Shelve each of {ps: notes}\n  Doc: The first, then the rest.\n  ps: those left\n" \
                "  Decompose ps as p and others\n  Shelve p\n  Shelve each of others\n\n" \
                "Verb: Shelve each of {ps: no notes}\n  Doc: None is left.\n  ps: none"

private WRITERS = [
  Writer.new("a verb", ["Shelve [[Old]]"]),
  Writer.new("a verb through a list", [%(Notes of [[Box]] with title "Old" as s), "Shelve each of s"]),
  Writer.new("rename", [%(Rename [[Old]] to "New")]),
  Writer.new("rename the parent", [%(Rename [[Box]] to "Crate")]),
  Writer.new("rename deeper", [%(Rename [[Deep]] to "Deeper")]),
  Writer.new("delete", ["Delete [[Old]]"]),
  Writer.new("delete deeper", ["Delete [[Deep]]"]),
  Writer.new("archive", ["Archive [[Old]]"]),
  Writer.new("archive deeper", ["Archive [[Deep]]"]),
  Writer.new("move in", ["Move [[A]] under [[Box]]"]),
  Writer.new("move out", ["Move [[Old]] under [[Bin]]"]),
  Writer.new("move deeper in", ["Move [[A]] under [[First]]"]),
  Writer.new("move a list in", ["Notes of [[Src]] as s", "Move s under [[Box]]"]),
  Writer.new("make", [%(Make markdown note "Fresh" under [[Box]])]),
  Writer.new("make deeper", [%(Make markdown note "Fresh" under [[First]])]),
  Writer.new("rename a file", ["Attachments of [[Old]] as f", "Decompose f as one and others",
                               %(Rename attachment one of [[Old]] to "b.png")]),
  Writer.new("move a file", ["Attachments of [[Old]] as f", "Decompose f as one and others",
                             "Move attachment one of [[Old]] to [[Box]]"]),
  Writer.new("add text", [%(Add text "mark [[Hub]]" to [[First]])]),
]

private READERS = [
  listed("Notes of", "Notes of [[Box]]"),
  listed("Notes of, live", %(Notes of [[Box]] with status "live")),
  listed("Notes of, titled", %(Notes of [[Box]] with title "New")),
  listed("Notes of the top", "Notes of [[Top]]"),
  listed("Notes of a path", %(Notes of "Top > Box")),
  listed("Notes of the old path", %(Notes of "Top > Box > Old")),
  listed("Notes of the new path", %(Notes of "Top > Box > New")),
  listed("Find note", "Find note in [[Box]]"),
  listed("Find attachment", "Find attachment in [[Box]]"),
  listed("Attachments of", "Attachments of [[Box]]"),
  listed("Attachments of the child", "Attachments of [[Old]]"),
  Reader.new("a held note's name", [said("got {page}")],
    ["Find note linking to [[Hub]] as m", "Decompose m as page and more"]),
  held("title"),
  held("path"),
  held("parent"),
  held("status"),
  held("updated"),
  held("link"),
]

private def fixture(notes : Burl::Notes) : Nil
  notes.create(nil, "Out", "")
  notes.create(nil, "Hub", "")
  top = notes.create(nil, "Top", "")
  box = notes.create(top.id, "Box", "")
  notes.create(box.id, "First", "")
  old = notes.create(box.id, "Old", "see [[Hub]]\n")
  notes.create(old.id, "Deep", "")
  notes.attachments.add_sqlar(old.id, "a.png", "png".to_slice)
  notes.create(nil, "A", "")
  notes.create(nil, "Bin", "")
  src = notes.create(nil, "Src", "")
  notes.create(src.id, "One", "")
  notes.create(nil, "Shelve", VERB, format: "recipe")
  notes.create(nil, "Shelve each", VERBS, format: "recipe")
end

# What one run of `lines` did: what it added to Out, or why it did not run;
# and what its preview showed of the last line.
private def ran(notes : Burl::Notes, lines : Array(String)) : {String, String}
  body = (["Recipe: r"] + lines.map { |line| "  #{line}" }).join('\n')
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, nil)
  return {"marked: #{plan}", "marked"} if plan.is_a?(String)
  target = notes.children(nil).find!(&.title.== "Out").id
  last = Burl::Recipe::Run.new(notes, plan, vocabulary, RAW_DAY).preview.last
  preview = last.reason || last.changes.flat_map(&.came).select(&.starts_with?("got")).join
  run = Burl::Recipe::Run.new(notes, plan, vocabulary, RAW_DAY)
  run.run!
  unless run.status.done?
    return {"refused: #{run.records.compact_map(&.reason).first?}", preview}
  end
  {notes.find(target).not_nil!.body.lines.select(&.starts_with?("got")).join, preview}
end

# A link and an id differ from one notebook to the next.
private def plain(said : String) : String
  said.gsub(/::[0-9a-f]{32}/, "")
end

# The read in a recipe of its own, after the write has run.
private def truth(writer : Writer, reader : Reader) : String
  said = ""
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    fixture(notes)
    wrote, _ = ran(notes, writer.lines)
    return "the write does not run: #{wrote}" if wrote.starts_with?("refused") || wrote.starts_with?("marked")
    said, _ = ran(notes, reader.before + reader.after)
  end
  plain(said)
end

private def gone?(said : String) : Bool
  said.starts_with?("marked") || said.starts_with?("refused: there is no note")
end

describe "A read after a write in one recipe" do
  WRITERS.each do |writer|
    it "gives what it gives after it: #{writer.label}" do
      wrong = [] of String
      READERS.each do |reader|
        expected = truth(writer, reader)
        next if expected.starts_with?("the write does not run") && fail(expected)
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          fixture(notes)
          done, preview = ran(notes, reader.before + writer.lines + reader.after)
          done, preview = plain(done), plain(preview)
          # A held name is read as the line runs, so only its preview can be
          # old. A name or a path that no longer holds stops either way.
          right = !reader.before.empty? || done == expected || gone?(expected) && gone?(done)
          shown = preview == done || preview.starts_with?("known once") || done.starts_with?("refused") ||
                  preview == "marked" && done.starts_with?("marked")
          unless right && shown
            wrong << "#{reader.label}: alone #{expected.inspect}, together #{done.inspect}, preview #{preview.inspect}"
          end
        end
      end
      fail wrong.join('\n') unless wrong.empty?
    end
  end
end
