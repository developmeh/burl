module BurlRecipe
  # A note an example's throwaway notebook starts with (ADR-0064, section
  # 8): its title, its format, one of burl's note formats, and its body.
  # A `Sample [[Title]]:` line gives one, and the module under test is
  # one too.
  record SampleNote, title : String, format : String, body : String

  # What an `Example:` block starts from (ADR-0064, sections 6 and 8;
  # plan 430, RL7): the samples of the note's `Background:` and then its
  # own. The backend builds the throwaway notebook from these and runs
  # the example's lines there.
  module Examples
    # The word after a Doc String's opening quotes, and the note format it
    # names. A Doc String that names none is markdown.
    FORMATS = {
      "todo.txt" => "todotxt", "todotxt" => "todotxt",
      "markdown" => "markdown", "md" => "markdown",
      "plain" => "plain", "text" => "plain",
      "recipe" => "recipe", "code" => "code",
    }

    # The note's `Example:` blocks, in order.
    def self.blocks(note : NoteModule) : Array(Block)
      note.blocks.select(&.kind.example?)
    end

    # The note's `Background:` block, if it has one.
    def self.background(note : NoteModule) : Block?
      note.blocks.find(&.kind.background?)
    end

    # The note format a Doc String names, or nil for a word that names
    # none, which the linter marks.
    def self.format(text : DocString) : String?
      word = text.format || return "markdown"
      FORMATS[word.downcase]?
    end

    # The samples `example` starts with: the background's, then its own. A
    # sample of its own replaces the background's of the same title, as
    # titles match, ignoring case. A sample the parser or linter marks
    # (no link, no text, no such format) makes no note: a marked note does
    # not run, so no example of it runs either.
    def self.samples(note : NoteModule, example : Block) : Array(SampleNote)
      made = [] of SampleNote
      lines = (background(note).try(&.lines) || [] of Line) + example.lines
      lines.each do |line|
        next unless line.is_a?(Sample)
        title = line.target.try(&.ref).try(&.target) || next
        text = line.text || next
        format = format(text) || next
        made.reject! { |s| s.title.compare(title, case_insensitive: true) == 0 }
        made << SampleNote.new(title, format, text.text)
      end
      made
    end
  end
end
