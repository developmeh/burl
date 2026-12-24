module BurlRecipe
  # What `as next and _` ends with: it takes its value and binds no name, as
  # in Erlang (Paul, 2026-12-21: "a way to throw away the rest without
  # binding it").
  NOTHING       = "_"
  KEEPS_NOTHING = "_ keeps nothing. Give it a name to use it."

  # One piece of a step's line, in characters from the start of the line
  # (`start` inclusive, `stop` exclusive), as the linter underlines it.
  enum TokenKind
    Word
    Link
    Quoted
    Json
    # The text block or code fence under a step, after its last token.
    Block
  end

  # `closed` is false for a quote or JSON value the line ends inside, so
  # the linter can mark where it opened. `ref` is set on a link, and `block`
  # on the text under a step. A field, `task.due` or `call[Due date]`, is a
  # word (`Fields`). `ids` are what a place's quote remembers, taken off its
  # `text` (`Remembered.read`).
  record Token, kind : TokenKind, text : String, start : Int32, stop : Int32,
    ref : BurlMd::WikiLinks::Ref? = nil, closed : Bool = true, block : DocString? = nil, ids : Array(String)? = nil

  # A table under a step: its first row names the fields, and each later
  # row is one item (ADR-0064, section 3).
  record DataTable, line : Int32, fields : Array(String), rows : Array(Array(String))

  # Text between two `"""` lines. `format` is the word after the opening
  # quotes (`"""todo.txt`), if any. A code fence is read as one too: `fence`
  # is its marker, `format` what follows that on its line, and `text` what
  # is between, which is copied exactly (Paul, 2026-12-21, "copy code
  # fences exactly, no filling in values").
  record DocString, line : Int32, format : String?, text : String, fence : String? = nil do
    # The text as `Add text` writes it: a fence with its own two lines.
    def written : String
      marker = fence || return text
      ["#{marker}#{format}", text, marker].reject(&.empty?).join('\n')
    end
  end

  alias Attached = DataTable | DocString

  # A step: a verb's pattern with its slots filled. `keyword` is a leading
  # Given, When, Then or And, which carries no meaning; `names` are the
  # names after `as`, joined by `and` when there are several (RL8, REVIEW
  # 2468 item 1), and empty when it binds nothing; `attached` is the table
  # or text under a step whose line ends in `:`. `skip` is the `or skip`
  # the step ends with (note 2943).
  record Step, line : Int32, indent : Int32, keyword : Token?, tokens : Array(Token),
    names : Array(Token), attached : Attached?, skip : Token? = nil

  # A meta line under a header, before the first step: `Doc:`, `Schedule:`,
  # `Skip if ...` and `Only if ...` under `Recipe:`, and `Doc:` and one
  # `<slot>: <meaning>` per slot under `Verb:`. `at` is the column of the
  # key, and `value_at` the column where the value starts.
  record Meta, line : Int32, key : String, at : Int32, value : String, value_at : Int32

  # `Sample [[Title]]:` in an example or background, with the text under it.
  record Sample, line : Int32, target : Token?, text : DocString?

  # `Run`, or `Run <call>` in a verb module.
  record RunLine, line : Int32, call : Step?

  # `Expect <clause>`.
  record Expect, line : Int32, tokens : Array(Token)

  alias Line = Step | Meta | Sample | RunLine | Expect

  enum BlockKind
    Recipe
    Verb
    Background
    Example
    # A ```recipe fence in a markdown note: steps alone, with no header.
    Fence
    # A recipe-format note whose first line is no header.
    Headless
  end

  # A header and the lines indented under it. `head` is the text after the
  # header word (a recipe's or example's name, a verb's pattern), starting
  # at column `head_at`.
  record Block, kind : BlockKind, line : Int32, head : String, head_at : Int32, lines : Array(Line)

  # A line the parser could not read, or read in the wrong place, with the
  # reason a person is shown. Columns as a token's. An `info` mark is not
  # a problem: it says something worth seeing, such as a note's own verb
  # shadowing a public one, is not counted, and stops nothing (Paul,
  # REVIEW 2114 item 2). `fix` is set on a mark with one right answer
  # (`Fix`).
  record Problem, line : Int32, start : Int32, stop : Int32, message : String, info : Bool = false,
    fix : Edit? = nil

  # A fix, as text: the note lines from `line` (1-based) on, one for each
  # of `lines`, become `lines`, so fixes on other lines stay where they
  # were. An `insert` adds `lines` after note line `line` instead: the one
  # fix that adds lines, which writes a verb's clause for an empty list
  # (RL8, REVIEW 2468 item 2). `Fix` applies inserts after every other
  # edit, from the bottom of the note up.
  record Edit, line : Int32, lines : Array(String), insert : Bool = false

  # A recipe note, or one fence, as the parser read it.
  record NoteModule, blocks : Array(Block), problems : Array(Problem) do
    # The block every caller means by "the recipe": the first.
    def export : Block?
      blocks.first?
    end
  end
end
