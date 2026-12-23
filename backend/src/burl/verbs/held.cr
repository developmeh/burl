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

      def initialize(@books : Array(Book), @waiting : Array(Hash(String, JSON::Any)), @moves : Array(Move),
                     @titles : Hash(Int64, String))
      end

      # Raises when the landing may not write, inside its own write.
      property guard : Proc(Notes, Nil)? = nil
      # The lines the list was given, and what it would be given now: asked
      # only when one of them changed.
      property picked = Set(String).new
      property repick : Proc(Set(String))? = nil

      # Writes what the list made, in one write, merged with what somebody
      # wrote since it was read: their text stays. A note it writes that is
      # deleted or archived by now refuses all of it. Undo takes back what
      # this changed.
      def land(notes : Notes) : Nil
        notes.atomically do
          refuse_unwritable!(notes)
          @guard.try(&.call(notes))
          books = @books.to_h { |id, base, lines| {id, Landing.new(base.dup, lines.dup)} }
          carry(notes, books)
          befores = books.map { |id, book| merge(notes, id, book.base, book.lines) }
          next if befores.empty? || @waiting.empty?
          @waiting.last.merge!(LineRuns.record(notes, befores[0][0], befores).undo.as_h)
        end
      end

      # A note that takes no line refuses them all: a list writes all or
      # none, and a move written to one end only would lose the task.
      private def refuse_unwritable!(notes : Notes) : Nil
        @books.each do |id, _, _|
          note = notes.find(id)
          next if note && !note.deleted? && !note.archived?
          how = note.try(&.archived?) && !note.try(&.deleted?) ? "archived" : "deleted"
          raise Refused.new("#{note.try(&.title) || @titles[id]?} was #{how} while the recipe ran, so nothing was written.")
        end
      end

      # A note as the file has it now, read once for the whole landing.
      private class Now
        getter rows : Array(LineRuns::Line)
        getter at = {} of String => Int32
        @tasks : Set(String)? = nil

        def initialize(@id : Int64, @rows : Array(LineRuns::Line))
          @rows.each_with_index { |(own, _), i| @at[own] = i if own }
        end

        def task?(text : String) : Bool
          tasks = @tasks ||= @rows.compact_map { |(_, line)| BurlRecipe::TaskSets.task(@id, line).try(&.text) }.to_set
          tasks.includes?(text)
        end
      end

      # Where each line of a book's base stands in it.
      private alias Places = Hash(String, Int32)

      # Makes each moved line move as it reads now, with the lines under it.
      # One deleted since is not moved. One the recipe would no longer pick,
      # or whose task the target has by now, stays where it was, and so do the
      # lines under it.
      private def carry(notes : Notes, books : Hash(Int64, Landing)) : Nil
        seen = {} of Int64 => Now
        places = {} of Int64 => Places
        dropped = Set(String).new
        texts = {} of String => String
        stays = {} of Int64 => Int32
        under = [] of {Move, Array(LineRuns::Line)}
        still = nil.as(Set(String)?)
        @moves.each do |move|
          from = books[move.from]? || next
          next unless books.has_key?(move.to)
          read = places[move.from] ||= from.base.each_with_index.to_h { |block, i| {block.stable_id, i} }
          was = read[move.old]? || next
          now = seen[move.from] ||= now_of(notes, move.from)
          unless at = now.at[move.old]?
            dropped << move.id
            next
          end
          text, before = now.rows[at][1], from.base[was].text
          from.base[was] = from.base[was].copy_with(text: text)
          held_back = (stays[move.from]?.try { |depth| indent(before) > depth }) || false
          target = seen[move.to] ||= now_of(notes, move.to)
          gone = text != before && @picked.includes?(move.old) &&
                 !(still ||= @repick.try(&.call) || @picked).includes?(move.old)
          if held_back || gone || in_target?(target, move.to, text)
            stays[move.from] = indent(before) unless held_back
            dropped << move.id
            stay(from, was, move.old, text)
          else
            stays.delete(move.from)
            texts[move.id] = text
            under << {move, written_under(from, read, now, at)}
          end
        end
        books.each_value do |book|
          book.lines.reject! { |(own, _)| own && dropped.includes?(own) }
          book.lines.map! { |(own, text)| {own, (own && texts[own]?) || text} }
        end
        under.each { |move, lines| follow(books[move.to], move.id, lines) unless lines.empty? }
      end

      private def now_of(notes : Notes, id : Int64) : Now
        Now.new(id, LineRuns.read(notes, id))
      end

      # The lines somebody wrote under line `at` since it was read, which
      # leave with it: the base gets them, so the merge takes them out.
      private def written_under(from : Landing, read : Places, now : Now, at : Int32) : Array(LineRuns::Line)
        depth = indent(now.rows[at][1])
        found = [] of LineRuns::Line
        (at + 1...now.rows.size).each do |i|
          own, text = now.rows[i]
          break unless indent(text) > depth
          next if own.nil? || read.has_key?(own)
          read[own] = from.base.size
          from.base << from.base.last.copy_with(stable_id: own, text: text)
          found << {own.as(String?), text}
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

      private def in_target?(target : Now, note : Int64, text : String) : Bool
        task = BurlRecipe::TaskSets.task(note, text).try(&.text) || return false
        target.task?(task)
      end

      private def merge(notes : Notes, id : Int64, base : Array(Blocks::Block),
                        lines : Array(LineRuns::Line)) : {Int64, Array(LineRuns::Line)}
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
