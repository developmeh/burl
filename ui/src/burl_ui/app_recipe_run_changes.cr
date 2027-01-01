require "./app"

module Burl
  module UI
    # A step's changes in words, as the RUN panel's preview and THIS STEP'S
    # CHANGE say them (moved out of app_recipe_run_panel.cr in plan 430, RL8
    # unit 4b2, when burl's own steps that are no list began adding up
    # their bodies' lines).
    @[Part("window")]
    class App
      # A step's predicted changes, in words, one line each. A file that
      # leaves one note and arrives at another is one move, not two
      # renames: attachment.move predicts it as a pair (plan 430, backlog
      # (u): it read "rename the attachment X of Inbox to" and then
      # "rename the attachment  of Screenshots to X"). `summed` says each
      # note's body once, its line deltas added up: burl's own `Move open
      # tasks of` rewrites a body once per task, and reads as the one step
      # it was (RL8 unit 4b2).
      def recipe_change_texts(changes : Array(Burl::Verbs::Change), summed : Bool = false) : Array(String)
        deltas = summed ? App.body_deltas(changes) : nil
        said = Set(Int64).new
        arrivals = changes.select { |c| c.field == "attachment" && c.before.nil? }
        paired = [] of Burl::Verbs::Change
        texts = [] of String
        changes.each do |change|
          next if paired.includes?(change)
          if deltas && change.field == "body"
            next unless said.add?(change.note_id)
            added, removed = deltas[change.note_id]
            texts << "would rewrite the body of #{recipe_note_title(change.note_id)} (+#{added} -#{removed} lines)"
          elsif change.field == "attachment" && change.after.nil? &&
                (arrival = arrivals.find { |a| a.after == change.before && !paired.includes?(a) })
            paired << arrival
            texts << "would move #{change.before} from #{recipe_note_title(change.note_id)} to #{recipe_note_title(arrival.note_id)}"
          else
            texts << recipe_change_text(change)
          end
        end
        texts
      end

      # One predicted change, in words.
      def recipe_change_text(change : Burl::Verbs::Change) : String
        title = recipe_note_title(change.note_id)
        case change.field
        when "title"    then "would rename #{change.before || title} to #{change.after}"
        when "archived" then "would archive #{title}"
        when "parent"   then "would move #{title} under #{recipe_parent_title(change.after)}"
        when "guidance" then recipe_guidance_text(change, title)
        when "remark"   then "would add a remark to line #{(change.line || 0) + 1} of #{title}: #{change.after}"
        when "moved"    then "would move #{change.before} #{change.after} in #{title}"
        when "deleted"  then "would delete #{change.before} from #{title}"
        when "attachment"
          if change.before.nil?
            "would add #{change.after} to #{title}"
          elsif change.after.nil?
            "would remove #{change.before} from #{title}"
          else
            "would rename the attachment #{change.before} of #{title} to #{change.after}"
          end
        when "body"                          then "would rewrite the body of #{title} (#{recipe_line_delta(change)})"
        when "line"                          then "would rewrite line #{(change.line || 0) + 1} of #{title}: #{change.before} -> #{change.after}"
        when "cell"                          then "would take #{change.before} out of #{title} (#{change.after})"
        when "table"                         then "would leave #{change.after} without the table #{change.before} of #{title}"
        when "question"                      then "#{title} has #{change.after}"
        when "created", "created attachment" then recipe_made_text(change, title)
        else                                      "would change #{change.field} of #{title}"
        end
      end

      # Whose guidance a moved note leaves, or comes under.
      private def recipe_guidance_text(change : Burl::Verbs::Change, title : String) : String
        return "would take #{title} out of the guidance of #{change.before}" if change.after.nil?
        "would put #{title} under the guidance of #{change.after}"
      end

      # Titles read for the panel being worded. It is worded on every frame
      # drawn and names a note once for each task or row of a list, and reading
      # a note reads its body too. `#recipe_step_lines`, `#recipe_detail_lines`
      # and `#recipe_preview_lines` empty it, so a rename shows at once.
      @panel_titles = {} of Int64 => String?

      private def recipe_panel_title(id : Int64) : String?
        @panel_titles.fetch(id) { @panel_titles[id] = @notes.find(id).try(&.title) }
      end

      private def recipe_note_title(id : Int64) : String
        recipe_panel_title(id) || "note #{id}"
      end

      # A note a verb makes, or a file it copies into one: the new note by
      # its own title, under its parent's path, and the template note it
      # copies (plan 430, backlog (u)). `title` is the existing note it is
      # made under; `before` is its path of new titles from there.
      private def recipe_made_text(change : Burl::Verbs::Change, title : String) : String
        path = (change.before || "").split(" > ")
        made = path.last
        source = change.source.try { |id| recipe_note_title(id) }
        if change.field == "created attachment"
          return source ? "would copy #{change.after} from #{source} to #{made}" : "would add #{change.after} to #{made}"
        end
        under = ([title] + path[0...-1]).join(" > ")
        source ? "would make #{made} under #{under}, a copy of #{source}" : "would make #{made} under #{under}"
      end

      # A parent change's `after`, in words: nil is the top level, an id
      # its note's title, and anything else is already words. Archive's is
      # "a new Archive section" when the notebook has none yet, which read
      # as "the top level" when every non-id did (found on 4b's goldens).
      private def recipe_parent_title(after : String?) : String
        return "the top level" if after.nil?
        id = after.to_i64? || return after
        @notes.find(id).try(&.title) || "note #{id}"
      end

      private def recipe_line_delta(change : Burl::Verbs::Change) : String
        added, removed = App.line_delta(change)
        "+#{added} -#{removed} lines"
      end

      # A body change's lines: {added, removed}, as a diff counts them: every
      # line that is not kept in its order, blank and repeated ones too.
      def self.line_delta(change : Burl::Verbs::Change) : {Int32, Int32}
        if runs = change.runs
          # Each run by itself: a line that left one and came in another moved.
          return runs.map { |run| line_delta(run.went, run.came) }.reduce({0, 0}) { |(added, removed), (a, r)| {added + a, removed + r} }
        end
        line_delta(delta_lines(change.before), delta_lines(change.after))
      end

      private def self.line_delta(before : Array(String), after : Array(String)) : {Int32, Int32}
        before, after = before.dup, after.dup
        same = 0
        while same < before.size && same < after.size && before[same] == after[same]
          same += 1
        end
        before.shift(same)
        after.shift(same)
        while (last = before.last?) && last == after.last?
          before.pop
          after.pop
        end
        kept = kept_lines(before, after)
        {after.size - kept, before.size - kept}
      end

      # An empty body has no line, where `split` gives one.
      private def self.delta_lines(body : String?) : Array(String)
        body.nil? || body.empty? ? [] of String : body.split('\n')
      end

      # How many lines the longest common subsequence of the two has. A frame
      # asks for this, so it goes 64 lines at a time (Hyyro, 2004): `row` has
      # a bit for each line of `before`, and a bit cleared is a line kept.
      private def self.kept_lines(before : Array(String), after : Array(String)) : Int32
        places = {} of String => Array(Int32)
        before.each_with_index { |line, i| (places[line] ||= [] of Int32) << i }
        row = Array(UInt64).new((before.size + 63) // 64, UInt64::MAX)
        met = Array(UInt64).new(row.size, 0_u64)
        after.each do |line|
          at = places[line]? || next
          at.each { |i| met[i // 64] |= 1_u64 << (i % 64) }
          carry = 0_u64
          row.each_with_index do |bits, k|
            hit = bits & met[k]
            sum = bits &+ hit
            total = sum &+ carry
            carry = sum < bits || total < sum ? 1_u64 : 0_u64
            row[k] = total | (bits & ~hit)
          end
          at.each { |i| met[i // 64] = 0_u64 }
        end
        row.sum { |bits| (~bits).popcount.to_i }
      end

      # Each note's body changes, their lines added up: {added, removed}
      # by note id. Other changes are not counted.
      def self.body_deltas(changes : Array(Burl::Verbs::Change)) : Hash(Int64, {Int32, Int32})
        sums = {} of Int64 => {Int32, Int32}
        changes.each do |change|
          next unless change.field == "body"
          added, removed = line_delta(change)
          was = sums[change.note_id]? || {0, 0}
          sums[change.note_id] = {was[0] + added, was[1] + removed}
        end
        sums
      end
    end
  end
end
