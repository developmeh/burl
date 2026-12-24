module Burl
  module MCP
    # The JSON `burl_recipe_run` answers with.
    class RecipeAnswer
      OUTCOMES = {"ran" => "written", "preview" => "would write", "needs_base" => "would write",
                  "skipped" => "not run", "failed" => "not kept"}

      def initialize(@notes : Notes, @limits : RecipeLimits, @run : Burl::Recipe::Run,
                     @outcome : SentRecipe::Outcome)
      end

      def self.marked(marks : Array(RecipeMarks::Mark), most : Int32 = marks.size) : String
        JSON.build do |json|
          json.object do
            json.field "status", "marked"
            json.field "wrote", false
            json.field "issues" do
              json.array { marks.first(most).each(&.to_json(json)) }
            end
            json.field "more", marks.size - most if marks.size > most
          end
        end
      end

      # For a run that committed and whose answer could not be made: not an
      # error, since a failed recipe is sent again and would write twice.
      def self.unsaid(run_id : String?, ex : Exception) : String
        JSON.build do |json|
          json.object do
            json.field "status", "ran"
            json.field "wrote", true
            json.field "run", run_id if run_id
            json.field "undo", !run_id.nil?
            json.field "answer_failed", "the run was written, but its answer could not be made " \
                                        "(#{ex.class}). Do not send it again; read the notes to " \
                                        "see what it wrote."
          end
        end
      end

      # What the run wrote, or would, as one digest: each step's changes, and
      # the hash each note had. A preview and the run that did what it showed
      # make the same one. Nil for an archive or a deleted note, which are always
      # told in full.
      def shown : String?
        leaves = @run.records.flat_map(&.leaves).reject(&.outcome.pending?)
        return nil if leaves.any?(&.step.signature.name.in?("note.archive", "delete.note"))
        Digest::SHA256.hexdigest(String.build do |io|
          leaves.each do |leaf|
            [leaf.step.line, leaf.outcome.to_s, leaf.dones.map(&.note)].to_json(io)
            leaf.changes.each do |change|
              added, removed = lines(change)
              [change.note_id.to_s, change.field, @outcome.before[change.note_id]?].to_json(io)
              [added, removed, [change.before, change.after].compact].to_json(io)
            end
          end
        end)
      end

      # Counts and links, for a run its preview has already shown in full.
      def brief : String
        counts = Hash(String, Int32).new(0)
        @run.records.flat_map(&.leaves).flat_map(&.changes).each { |change| counts[change.field] += 1 }
        JSON.build do |json|
          json.object do
            json.field "status", "ran"
            json.field "wrote", true
            kept(json)
            json.field "as_previewed", true
            json.field "changes", counts
            notes(json, linked: true)
          end
        end
      end

      def text : String
        JSON.build do |json|
          json.object do
            json.field "status", @outcome.status
            json.field "wrote", @outcome.status == "ran" && !@outcome.written.empty?
            if @outcome.status == "failed"
              json.field "failed" do
                json.object do
                  json.field "line", @outcome.line
                  json.field "reason", @outcome.reason
                end
              end
            end
            kept(json) if @outcome.status == "ran" && !@outcome.written.empty?
            json.field("steps") { steps(json, @run.records) }
            notes(json)
          end
        end
      end

      private def kept(json : JSON::Builder) : Nil
        @outcome.run_id.try { |id| json.field "run", id }
        json.field "undo", !@outcome.run_id.nil?
        json.field "undo_why", "this run is too big to keep, so it cannot be taken back" unless @outcome.run_id
      end

      # After a run: the hash of each note written. Before one: the hashes
      # to send back, as they stood when this call began.
      private def notes(json : JSON::Builder, linked : Bool = false) : Nil
        case @outcome.status
        when "ran"
          json.field "notes" do
            json.array do
              @outcome.written.each do |id|
                hash = @notes.merkle.hash_of(id) || next
                json.object do
                  json.field "id", id
                  json.field "hash", hash
                  if linked
                    @notes.find(id).try { |note| json.field "link", NoteLink.for(note.stable_id) }
                  end
                end
              end
            end
          end
        when "preview", "needs_base"
          json.field "base" do
            json.object do
              (@outcome.needed.to_a | @outcome.changed).each do |id|
                @outcome.before[id]?.try { |hash| json.field id.to_s, hash }
              end
            end
          end
          if @outcome.status == "needs_base"
            json.field("missing") { titled(json, @outcome.missing) }
            json.field("changed") { titled(json, @outcome.changed) }
          end
        end
      end

      private def titled(json : JSON::Builder, ids : Enumerable(Int64)) : Nil
        json.array do
          ids.each do |id|
            json.object do
              json.field "id", id
              json.field "title", @notes.find(id).try(&.title)
            end
          end
        end
      end

      private def steps(json : JSON::Builder, records : Array(Burl::Recipe::Run::Record)) : Nil
        json.array do
          records.each do |record|
            next if record.outcome.pending?
            step(json, record)
          end
        end
      end

      private def step(json : JSON::Builder, record : Burl::Recipe::Run::Record) : Nil
        json.object do
          json.field "line", record.step.line
          json.field "outcome", said(record)
          record.step.bind.try { |name| json.field "binds", name }
          # A verb note is named, with its steps under it. burl's own list
          # steps read as the one step written.
          if record.call? && !BurlRecipe::Stdlib.own_step?(record.step.verb_note)
            json.field "verb_note", record.step.verb_title
            json.field("steps") { steps(json, unrolled(record)) }
          else
            written(json, record)
          end
        end
      end

      # A list step ends by calling its verb on the rest of the list, so its
      # records are as deep as the list is long. What those calls did is told
      # in the one array, in the order it ran; JSON nests only so deep.
      private def unrolled(call : Burl::Recipe::Run::Record) : Array(Burl::Recipe::Run::Record)
        told = [] of Burl::Recipe::Run::Record
        waiting = call.children.reverse
        while record = waiting.pop?
          # A call with nothing under it that failed is the one place its
          # failure shows.
          if record.step.verb_note == call.step.verb_note && !(record.children.empty? && record.outcome.failed?)
            record.children.reverse_each { |child| waiting << child }
          else
            told << record
          end
        end
        told
      end

      private def said(record : Burl::Recipe::Run::Record) : String
        case record.outcome
        in .written?      then OUTCOMES[@outcome.status]
        in .read?         then "read"
        in .already_done? then "already done"
        in .skipped?      then record.reason || "skipped"
        in .failed?       then "failed"
        in .not_kept?     then "not kept"
        in .pending?      then "not run"
        end
      end

      private def written(json : JSON::Builder, record : Burl::Recipe::Run::Record) : Nil
        archive = record.step.signature.name == "note.archive"
        deleted = record.leaves.select(&.step.signature.name.== "delete.note").flat_map(&.dones)
        unless record.changes.empty?
          json.field "changes" do
            json.array { record.changes.each { |change| change(json, change, hide: archive && change.field == "body") } }
          end
        end
        if archive
          # By number only: a question's text is not said.
          closed = record.changes.select(&.field.== "body").sum { |c| (c.came - c.went).size }
          json.field "questions_closed", closed
        end
        if archive
          json.field "undo", "taking the run back unarchives; the history archiving collapsed stays gone"
        end
        unless deleted.empty?
          ids = deleted.flat_map { |done| @outcome.deleted[done.note]? || [done.note] }
          json.field("deleted") { titled(json, ids) }
        end
      end

      private def change(json : JSON::Builder, change : BurlRecipe::Change, hide : Bool) : Nil
        return made(json, change) if change.field.starts_with?("created")
        json.object do
          json.field("note") { named_note(json, change.note_id) }
          json.field "field", change.field
          next if hide
          added, removed = lines(change)
          room = @limits.lines
          json.field "added", added.first(room)
          room = {room - added.size, 0}.max
          json.field "removed", removed.first(room)
          more = added.size + removed.size - @limits.lines
          json.field "more", more if more > 0
        end
      end

      # A note made, or an attachment it gets: `before` is the new note's
      # title and `after` its text or the file's name, and nothing is removed.
      private def made(json : JSON::Builder, change : BurlRecipe::Change) : Nil
        json.object do
          json.field("under") { named_note(json, change.note_id) }
          json.field "field", change.field
          json.field "made", change.before
          if change.field == "created attachment"
            json.field "attachment", change.after
          elsif text = change.after.presence
            added = text.split('\n')
            json.field "added", added.first(@limits.lines)
            json.field "more", added.size - @limits.lines if added.size > @limits.lines
          end
        end
      end

      private def named_note(json : JSON::Builder, id : Int64) : Nil
        json.object do
          json.field "id", id
          json.field "title", @notes.find(id).try(&.title) || @outcome.titles[id]?
        end
      end

      # The lines that come and the lines that go. A body is cut to what
      # differs between its first and last changed lines.
      private def lines(change : BurlRecipe::Change) : {Array(String), Array(String)}
        unless change.field == "body"
          return {[change.after].compact, [change.before].compact}
        end
        if runs = change.runs
          return {runs.flat_map(&.came), runs.flat_map(&.went)}
        end
        went = change.before.presence.try(&.split('\n')) || [] of String
        came = change.after.presence.try(&.split('\n')) || [] of String
        head = 0
        while head < went.size && head < came.size && went[head] == came[head]
          head += 1
        end
        tail = 0
        while tail < went.size - head && tail < came.size - head && went[-1 - tail] == came[-1 - tail]
          tail += 1
        end
        {came[head, came.size - head - tail], went[head, went.size - head - tail]}
      end
    end
  end
end
