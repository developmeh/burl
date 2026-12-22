module BurlMd
  # What a question's marker asks for. A short-answer question is not a
  # kind of its own: it is either marker over only `___` items (plan 308,
  # "a short-answer-only question uses either marker").
  enum Kind
    Single
    Multi
  end

  # Where a question stands, read from its text alone. A stored note
  # cannot depend on a clock, so this never waits on anything: a
  # `{multi}` is answered at its first tick (plan 308's ruling on N).
  enum State
    Unanswered
    Answered
    # Something a person typed that no answer write produces: two ticks
    # under `{single}`, a ticked field with nothing in it, a marked
    # heading with no checkbox list. Reported rather than corrected
    # (plan 308: "reported as answered-invalid rather than silently
    # corrected"); `Question#problem` says which.
    Invalid
    # Closed without an answer (plan 1303): the marker says
    # `{single stale}` or `{multi stale}` and nothing is ticked. A tick
    # outranks the word, so a stale heading with one reads `Answered`:
    # the mark and an answer can meet in a drain, on different lines, and
    # the answer is what a person gave.
    Stale
  end

  # One checkbox of a question, on its own line.
  struct Item
    # 0-based line in the body, the line its checkbox is on.
    getter line : Int32
    # That line, whole, as the body had it when it was read. An answer's
    # edit carries it as `Edit#before`, so a caller can refuse a write
    # over a line that has changed since.
    getter raw : String
    # The text after the checkbox on that line, as written (markup kept:
    # an answer is read back as the person typed it), less any todo.txt
    # adoption stamp (`Reader::STAMP`, ruling D1).
    getter text : String
    getter? checked : Bool
    # The text before the `___` of an open short-answer field (`""` for
    # a bare `___`, `"Other: "` for `Other: ___`); nil for a choice.
    # Once filled, the `___` is gone and the item reads as a ticked
    # choice whose text is the label and the answer.
    getter label : String?
    # The label of a field that has been **filled**: `""` or `"Other: "`,
    # with the answer after it in `text`. Nil for an open field and for a
    # choice. Filled text carries no mark of having been a field (Paul's
    # answer shape is `- [x] <the answer>`), so this is read by shape, by
    # two rules the coordinator ruled on 2026-10-05 (plan 308, P1):
    #
    # * **R1**: the only item of a question is its field. A question of
    #   one option is not a choice, so one item is a short answer.
    # * **R2**: an item whose text starts `Other: ` is a field labelled
    #   `Other: ` -- `BurlMd.compose`'s spelling.
    #
    # Accepted costs, named in the specs: a field with any other label
    # (`Name: ___`) reads as a choice once filled, and a one-option
    # `{multi}` reads as a short answer.
    getter filled_label : String?
    # 0-based last line of what the option holds: its own line, or the last
    # one of the text and lists nested under it.
    getter last_line : Int32

    def initialize(@line, @raw, @text, @checked, @label, @filled_label = nil, last_line : Int32? = nil)
      @last_line = last_line || @line
    end

    # An open short-answer field: its text is `___`, or ends in it.
    def field? : Bool
      !@label.nil?
    end

    # A field with an answer in it (`filled_label`). It can be chosen as
    # it stands, like a choice, or filled again with new text.
    def filled? : Bool
      !@filled_label.nil?
    end
  end

  # A heading marked `{single}` or `{multi}` and the checkbox list under
  # it (plan 308).
  struct Question
    # 0-based line of the heading. For a setext heading, its first line.
    getter line : Int32
    getter level : Int32
    # The heading's text as written, markup kept, with the marker
    # removed. A heading inside a block quote or list item has cmark's
    # text instead (see `Reader.written_title`).
    getter title : String
    getter kind : Kind
    # The list's own checkboxes, in order. A nested list's checkboxes
    # belong to the item they are nested under, not to the question.
    getter items : Array(Item)
    getter state : State
    # Why the state is `Invalid`; nil otherwise.
    getter problem : String?
    # Whether the marker carries ` stale`, whatever the state reads: an
    # answered or invalid question can carry the word too.
    getter? stale_marked : Bool
    # 0-based line holding the marker. It is `line` except on a heading
    # wrapped over several lines, where the marker ends the last one.
    getter marker_line : Int32

    def initialize(@line, @level, @title, @kind, @items, @state, @problem, @stale_marked = false,
                   marker_line : Int32? = nil)
      @marker_line = marker_line || @line
    end

    def answered? : Bool
      @state.answered?
    end

    # The ticked items' text: the answer, as written.
    def answers : Array(String)
      @items.select(&.checked?).map(&.text)
    end
  end

  # One line's replacement. `before` is the line the edit was computed
  # against; `BurlMd.apply` refuses when the body no longer has it there.
  record Edit, line : Int32, before : String, after : String

  class Error < Exception
  end

  # The body has changed under a question or an edit: a line no longer
  # reads as it did when the question was read.
  class Stale < Error
  end
end
