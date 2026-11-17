module BurlMd
  # Closing a question as stale, and reopening it (plan 1303): the one
  # line edit that adds ` stale` to its marker or takes it away.
  #
  # **Spliced by position, never substituted.** The marker is found the
  # way `Reader.marker` finds it, at the end of the marker line once the
  # trailing spaces and an ATX closing `##` are set aside, and only those
  # characters are replaced. A `sub` would hit the first `{single}` on
  # the line, which can be the title's own words (`## Why {single} beats
  # {multi} {single}`), and rebuilding the tail would drop a closing
  # `##`, trailing spaces or a `\r`.
  module Closing
    # The edit that makes *question*'s marker say stale (*stale* true) or
    # not, or no edit when it already does. Raises `Stale` when the
    # marker line no longer ends in the marker the question was read
    # with, and `Error` when the edited body would not read back as the
    # same question with the word added or removed.
    def self.mark(body : String, question : Question, stale : Bool) : Array(Edit)
      return [] of Edit if question.stale_marked? == stale
      lines = body.split('\n')
      at = question.marker_line
      raw = lines[at]? || raise Stale.new("line #{at} is gone since the question was read")
      cr = raw.ends_with?('\r')
      line = cr ? raw[0, raw.size - 1] : raw
      from = marker(question.kind, question.stale_marked?)
      to = marker(question.kind, stale)
      kept = line.rstrip.sub(Reader::ATX_CLOSE, "").rstrip
      unless kept.ends_with?(from)
        raise Stale.new("line #{at} no longer ends in #{from} since the question was read")
      end
      start = kept.size - from.size
      after = line[0, start] + to + line[kept.size..] + (cr ? "\r" : "")
      edit = Edit.new(at, raw, after)
      read_back!(BurlMd.apply(body, [edit]), question, stale)
      [edit]
    end

    def self.marker(kind : Kind, stale : Bool) : String
      "{#{kind.single? ? "single" : "multi"}#{stale ? " stale" : ""}}"
    end

    # The question has to read back where it was, with the same title and
    # kind and only the word changed: the edit's own invariant, as
    # `Compose.read_back!` is the composer's.
    private def self.read_back!(body : String, question : Question, stale : Bool) : Nil
      found = Reader.questions(body).find { |q| q.line == question.line }
      return if found && found.stale_marked? == stale && found.title == question.title &&
                found.kind == question.kind && found.items.map(&.raw) == question.items.map(&.raw)
      raise Error.new("the question on line #{question.line} does not read back with stale " \
                      "#{stale ? "added" : "removed"}")
    end
  end
end
