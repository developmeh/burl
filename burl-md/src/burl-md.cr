require "./burl-md/regex_bytes"
require "./burl-md/doc"
require "./burl-md/question"
require "./burl-md/reader"
require "./burl-md/answer"
require "./burl-md/compose"
require "./burl-md/closing"
require "./burl-md/table_source"
require "./burl-md/table"
require "./burl-md/totals"
require "./burl-md/board"
require "./burl-md/named_table"
require "./burl-md/outline"
require "./burl-md/board_lanes"
require "./burl-md/wiki_links"
require "./burl-md/review"
require "./burl-md/reviews"

# burl's markdown extensions as grammar and model (plan 308). The first
# is the question:
#
#     ## Ship it? {single}
#
#     - [ ] Yes
#     - [ ] No
#     - [ ] Other: ___
#
# A heading whose text ends in `{single}` or `{multi}` is a question, and
# the checkbox list under it holds its options. An item whose text is
# `___`, or ends in it, is a short-answer field. A heading with no marker
# is never a question, so no existing note is reread.
#
# ```
# body = "## Ship it? {single}\n\n- [ ] Yes\n- [ ] No\n"
# q = BurlMd.questions(body).first
# q.state # => BurlMd::State::Unanswered
# body = BurlMd.apply(body, BurlMd.answer(body, q, 0))
# BurlMd.questions(body).first.answers # => ["Yes"]
# ```
module BurlMd
  # Every question in *body*, in document order.
  def self.questions(body : String) : Array(Question)
    Reader.questions(body)
  end

  # The edits that choosing *item* (an index into `question.items`)
  # makes: under `{single}`, it is ticked and the others unticked; under
  # `{multi}`, it is toggled. Raises `Error` for an open field, which is
  # answered with text.
  def self.answer(body : String, question : Question, item : Int32) : Array(Edit)
    Answer.choose(body, question, item)
  end

  # The edits that filling field *item* with *text* makes: its `___`
  # replaced by *text* and its box ticked, and under `{single}` the
  # others unticked.
  def self.answer(body : String, question : Question, item : Int32, text : String) : Array(Edit)
    Answer.fill(body, question, item, text)
  end

  # The block an ask appends: an `##` heading with *kind*'s marker, a
  # blank line, a box per option, and `Other: ___` when *other* is set
  # (a bare `___` when there are no options). Raises `Error` for text
  # that does not read back as exactly that question.
  def self.compose(title : String, kind : Kind, options : Array(String), other : Bool) : String
    Compose.block(title, kind, options, other)
  end

  # The edit that closes *question* as stale (*stale* true) or reopens it,
  # or none when its marker already says so (plan 1303). See `Closing`.
  def self.mark_stale(body : String, question : Question, stale : Bool) : Array(Edit)
    Closing.mark(body, question, stale)
  end

  # *body* with *edits* made. Raises `Stale` when a line no longer reads
  # as the edit's `before`.
  def self.apply(body : String, edits : Array(Edit)) : String
    lines = body.split('\n')
    edits.each do |edit|
      raise Stale.new("line #{edit.line} has changed since the edit was computed") unless lines[edit.line]? == edit.before
      lines[edit.line] = edit.after
    end
    lines.join('\n')
  end
end
