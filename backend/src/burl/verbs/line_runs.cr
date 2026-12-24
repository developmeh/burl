require "burl-recipe"
require "../json_whole"
require "../blocks"

module Burl
  module Verbs
    # What a step that writes lines keeps of each note: the lines that
    # differ, and not the note before and after (plan 430; note 2897 unit 2).
    # Move kept both notes whole for each task, so a preview of 10,000 tasks
    # took 3.4 GB. A preview shows these runs, and an undo puts them back.
    module LineRuns
      alias Line = {String?, String}
      alias LineRun = BurlRecipe::LineRun

      # The runs of lines that turn `before` into `after`. A line that keeps
      # its id, its text and its order with the others that do is in none.
      def self.between(before : Array(Line), after : Array(Line)) : Array(LineRun)
        parts(shown(before), shown(after)).map { |b, went, _, came| LineRun.new(b, went.map(&.[1]), came.map(&.[1])) }
      end

      # An empty note is stored as one empty line, and shows none.
      private def self.shown(lines : Array(Line)) : Array(Line)
        lines.size == 1 && lines[0][1].empty? ? [] of Line : lines
      end

      # A preview's change to the body of note `id`.
      def self.change(id : Int64, before : Array(Line), after : Array(Line)) : Change
        Change.new(id, "body", nil, nil, runs: between(before, after))
      end

      # Writes each note's lines, given with those it had, and keeps what an
      # undo needs: where each run stands, the lines it took with their ids,
      # and the ids of those it left. **Called inside the run's own write
      # window.** What it left is read back when every note is written, since
      # a write can also change a line elsewhere, as a recipe's that names a
      # table by its heading.
      #
      # In a list call the lines are kept in memory, and written at its end
      # (`Pages`).
      def self.write(notes : Notes, note : Int64, books : Array({Int64, Array(Line), Array(Line)})) : Done
        notes.pages.try(&.write(note, books)) || write_now(notes, note, books)
      end

      # `.write`, to the file.
      def self.write_now(notes : Notes, note : Int64, books : Array({Int64, Array(Line), Array(Line)})) : Done
        books.each { |id, _, after| notes.set_body_lines(id, after) }
        record(notes, note, books.map { |id, before, _| {id, before} })
      end

      # What was written, for undo: each note's runs of lines from `befores`
      # to what it reads now.
      def self.record(notes : Notes, note : Int64, befores : Array({Int64, Array(Line)})) : Done
        kept = befores.map do |id, before|
          now = read(notes, id)
          runs = parts(before, now).map do |_, went, a, came|
            {"line" => a, "went" => went.map(&.to_a), "came" => came.map(&.[0])}
          end
          {"note" => id, "runs" => runs}
        end
        Verbs.done(notes, note, befores.map(&.[0]), {"lines" => kept})
      end

      # A run that found nothing to write in `note`.
      def self.nothing(notes : Notes, note : Int64) : Done
        Verbs.done(notes, note, [] of Int64, {"lines" => [] of String})
      end

      # Puts back what `.write` took, each line under its own id, and leaves
      # every other line as it is. Raises `Refused` when a note changed since.
      def self.undo(notes : Notes, undo : JSON::Any) : Nil
        Verbs.check!(notes, undo)
        books = undo["data"]["lines"].as_a
        return if books.empty?
        notes.atomically do
          books.each do |book|
            id = book["note"].as_i64
            notes.set_body_lines(id, back(of(notes, id), book["runs"].as_a))
          end
        end
      end

      # A note's lines with their ids: in a list call, as its steps left them.
      def self.of(notes : Notes, id : Int64) : Array(Line)
        notes.pages.try(&.lines(id)) || read(notes, id)
      end

      # A note's lines as the file has them.
      def self.read(notes : Notes, id : Int64) : Array(Line)
        notes.blocks.of(id).map { |block| {block.stable_id.as(String?), block.text} }
      end

      # Whether a line of note `id` is the task `text`.
      def self.task?(notes : Notes, id : Int64, text : String) : Bool
        if pages = notes.pages
          return pages.task?(id, text)
        end
        read(notes, id).any? { |(_, line)| BurlRecipe::TaskSets.task(id, line).try(&.text) == text }
      end

      # Where a row goes in table `which` of note `id`, or nil when the note
      # has no such table.
      def self.table_end(notes : Notes, id : Int64, which : Int32) : TableEnd?
        if pages = notes.pages
          return pages.table_end(id, which)
        end
        TableEnd.of(read(notes, id), which)
      end

      # From the last run to the first, so the place of each still holds.
      private def self.back(lines : Array(Line), runs : Array(JSON::Any)) : Array(Line)
        runs.reverse_each do |run|
          at = JsonWhole.of(run["line"]) || raise Refused.new("the undo names no line")
          went = run["went"].as_a.map { |line| {line[0].as_s?, line[1].as_s} }
          lines[at, run["came"].as_a.size] = went
        end
        lines
      end

      # Each run: where it stood before and its lines then, where it stands
      # after and its lines now.
      private def self.parts(before : Array(Line), after : Array(Line)) : Array({Int32, Array(Line), Int32, Array(Line)})
        # What both start with and end with is most of a note, and is left
        # out first: a step in a list asks this for every item.
        most = Math.min(before.size, after.size)
        top = (0...most).find { |i| before[i] != after[i] } || most
        foot = (0...most - top).find { |i| before[-1 - i] != after[-1 - i] } || most - top
        was_mid, now_mid = before[top...before.size - foot], after[top...after.size - foot]
        runs = [] of {Int32, Array(Line), Int32, Array(Line)}
        b = a = 0
        (kept(was_mid, now_mid) << {was_mid.size, now_mid.size}).each do |was, now|
          runs << {top + b, was_mid[b...was], top + a, now_mid[a...now]} if was > b || now > a
          b, a = was + 1, now + 1
        end
        runs
      end

      # The lines that stand in both with their id and text, as many as keep
      # one order: {place before, place after}. When one line moves up over a
      # hundred, the hundred stay and that one is a change.
      private def self.kept(before : Array(Line), after : Array(Line)) : Array({Int32, Int32})
        at = {} of String => Int32
        before.each_with_index { |(id, _), i| at[id] = i if id }
        same = [] of {Int32, Int32}
        after.each_with_index do |(id, text), i|
          was = id.try { |own| at[own]? } || next
          same << {was, i} if before[was][1] == text
        end
        longest_rising(same)
      end

      # The longest part of `pairs` whose first numbers only rise.
      private def self.longest_rising(pairs : Array({Int32, Int32})) : Array({Int32, Int32})
        # The pair each length ends with, the lowest one so far, and the pair
        # that comes before each.
        ends = [] of Int32
        previous = Array(Int32).new(pairs.size, -1)
        pairs.each_with_index do |(was, _), k|
          length = ends.bsearch_index { |last, _| pairs[last][0] >= was } || ends.size
          previous[k] = ends[length - 1] if length > 0
          length == ends.size ? (ends << k) : (ends[length] = k)
        end
        rising = [] of {Int32, Int32}
        k = ends.last? || -1
        while k >= 0
          rising << pairs[k]
          k = previous[k]
        end
        rising.reverse!
      end
    end
  end
end
