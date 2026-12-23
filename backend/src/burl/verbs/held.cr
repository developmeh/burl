require "./line_runs"

module Burl
  module Verbs
    # A list call worked out on a read-only handle and not written yet
    # (note 2897 unit 4). `waiting` is what each step since the last landing
    # gave as its undo, filled once the lines are written.
    class Held
      alias Book = {Int64, Array(Blocks::Block), Array(LineRuns::Line)}

      # A line the list takes from note `from` to note `to`, where it is `id`.
      record Move, from : Int64, old : String, to : Int64, id : String

      # A note's book while it lands: the base and the lines are changed to
      # fit what a moved line reads by then.
      private record Landing, base : Array(Blocks::Block), lines : Array(LineRuns::Line)

      def initialize(@books : Array(Book), @waiting : Array(Hash(String, JSON::Any)), @moves : Array(Move))
      end

      # Writes what the list made, in one write, merged with what somebody
      # wrote since it was read: their text stays. A note that is gone or
      # archived by now is left alone. Undo takes back what this changed.
      def land(notes : Notes) : Nil
        notes.atomically do
          books = @books.to_h { |id, base, lines| {id, Landing.new(base.dup, lines.dup)} }
          carry(notes, books)
          befores = books.compact_map { |id, book| merge(notes, id, book.base, book.lines) }
          next if befores.empty? || @waiting.empty?
          @waiting.last.merge!(LineRuns.record(notes, befores[0][0], befores).undo.as_h)
        end
      end

      private def open?(notes : Notes, id : Int64) : Bool
        note = notes.find(id)
        !note.nil? && !note.deleted? && !note.archived?
      end

      # Makes each moved line move as it reads now, with the lines under it.
      # One deleted since is not moved. One ticked since, or whose task the
      # target has by now, stays where it was, and so do the lines under it.
      private def carry(notes : Notes, books : Hash(Int64, Landing)) : Nil
        stays = {} of Int64 => Int32
        under = [] of {Move, Array(LineRuns::Line)}
        @moves.each do |move|
          from, to = books[move.from]? || next, books[move.to]? || next
          now = open?(notes, move.from) ? LineRuns.read(notes, move.from) : [] of LineRuns::Line
          at = now.index { |(own, _)| own == move.old }
          was = from.base.index { |block| block.stable_id == move.old } || next
          unless at
            to.lines.reject! { |(own, _)| own == move.id }
            next
          end
          text, before = now[at][1], from.base[was].text
          from.base[was] = from.base[was].copy_with(text: text)
          held_back = (stays[move.from]?.try { |depth| indent(before) > depth }) || false
          if held_back || ticked?(move.from, before, text) || in_target?(notes, move.to, text)
            stays[move.from] = indent(before) unless held_back
            to.lines.reject! { |(own, _)| own == move.id }
            stay(from, was, move.old, text)
          else
            stays.delete(move.from)
            to.lines.map! { |(own, was_text)| {own, own == move.id ? text : was_text} }
            under << {move, written_under(from, now, at)}
          end
        end
        under.each { |move, lines| follow(books[move.to], move.id, lines) unless lines.empty? }
      end

      # The lines somebody wrote under line `at` of `now` since it was read,
      # which leave with it: the base gets them, so the merge takes them out.
      private def written_under(from : Landing, now : Array(LineRuns::Line), at : Int32) : Array(LineRuns::Line)
        read = from.base.map(&.stable_id).to_set
        depth = indent(now[at][1])
        found = now[(at + 1)..].take_while { |(_, text)| indent(text) > depth }
          .reject { |(own, _)| own.nil? || read.includes?(own) }
        found.each do |(own, text)|
          from.base << from.base.last.copy_with(stable_id: own.not_nil!, text: text)
        end
        found
      end

      # Puts `lines` under line `id` of `to`, after what is under it already.
      private def follow(to : Landing, id : String, lines : Array(LineRuns::Line)) : Nil
        at = to.lines.index { |(own, _)| own == id } || return
        depth = indent(to.lines[at][1])
        last = at + to.lines[(at + 1)..].take_while { |(_, text)| indent(text) > depth }.size
        lines.each_with_index { |(_, text), i| to.lines.insert(last + 1 + i, {nil.as(String?), text}) }
      end

      # Keeps a line that is not moved after all, where it was.
      private def stay(from : Landing, was : Int32, id : String, text : String) : Nil
        here = from.lines.compact_map(&.[0]).to_set
        return if here.includes?(id)
        prior = from.base[0...was].reverse_each.find { |block| here.includes?(block.stable_id) }
        at = prior ? from.lines.index! { |(own, _)| own == prior.stable_id } + 1 : 0
        from.lines.insert(at, {id.as(String?), text})
      end

      private def indent(line : String) : Int32
        line.size - line.lstrip.size
      end

      private def ticked?(note : Int64, before : String, now : String) : Bool
        return false if before == now
        task = BurlRecipe::TaskSets.task(note, now)
        task.nil? || (task.done && !BurlRecipe::TaskSets.task(note, before).try(&.done))
      end

      private def in_target?(notes : Notes, note : Int64, text : String) : Bool
        task = BurlRecipe::TaskSets.task(note, text).try(&.text) || return false
        open?(notes, note) && LineRuns.read(notes, note).any? { |(_, line)| BurlRecipe::TaskSets.task(note, line).try(&.text) == task }
      end

      private def merge(notes : Notes, id : Int64, base : Array(Blocks::Block),
                        lines : Array(LineRuns::Line)) : {Int64, Array(LineRuns::Line)}?
        return nil unless open?(notes, id)
        before = LineRuns.read(notes, id)
        here = before.compact_map(&.[0]).to_set
        read = base.map(&.stable_id).to_set
        # A line somebody deleted stays deleted, though the merge alone would
        # bring back one the list left as it was.
        lines = lines.reject { |(own, _)| own && read.includes?(own) && !here.includes?(own) }
        notes.merge_body_lines(id, lines, base, Blocks::Side::Theirs)
        {id, before}
      end
    end
  end
end
