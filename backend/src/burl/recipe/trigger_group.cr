require "json"
require "./trigger_seen"

module Burl
  module Recipe
    # Triggered runs in quick succession share one history row (note 2997,
    # "Grouped runs"). The open groups live in the seen file and change only
    # under its lock. Nothing is decided from a group or its row.
    module Trigger
      # A run joins its group when the last of its kind ended within this.
      GROUP_QUIET = 1.minute
      # A group is written this long after it began, however runs keep coming.
      GROUP_SPAN = 5.minutes
      # The most change fingerprints a group keeps.
      GROUP_CHANGES = 50
      # What started its newest runs: this many.
      GROUP_RECENT = 3

      class Seen
        # The runs of one kind, ran or failed, not yet written.
        class Group
          include JSON::Serializable
          # The occurrence of its first run, its row's key, and of its last.
          property first_key : String
          property last_key : String = ""
          property began_ms : Int64
          property ended_ms : Int64
          property ran_at : String = ""
          property hash : String = ""
          property count = 0
          property failed = 0
          property written = 0
          property reason : String? = nil
          property changes = [] of {Int32, String}
          # The recipe lines that made a change an earlier run of it made.
          property again = [] of Int32
          property? while_closed = false
          property recent = [] of Because

          def initialize(@first_key : String, @began_ms : Int64)
            @ended_ms = @began_ms
          end

          def over?(now_ms : Int64) : Bool
            now_ms >= closes_ms
          end

          def closes_ms : Int64
            {ended_ms + GROUP_QUIET.total_milliseconds.to_i64, began_ms + GROUP_SPAN.total_milliseconds.to_i64}.min
          end

          # Takes in one run's row. A detail that does not read is one run
          # with nothing to add: it must not stop the looks that follow.
          def add(key : String, ran_at : String, hash : String, outcome : String, detail : String, now_ms : Int64) : Nil
            @last_key, @ran_at, @hash, @ended_ms = key, ran_at, hash, now_ms
            @count += 1
            @failed += 1 if outcome == "failed"
            said = Seen::Group.read(detail)
            written = said["written"]?.try(&.as_i64?)
            @written += written.to_i if written && 0 <= written <= 999_999
            @reason = said["reason"]?.try(&.as_s?) || @reason
            @while_closed = true if said["while_closed"]?.try(&.as_bool?)
            said["changes"]?.try(&.as_a?).try { |list| add_changes(list) }
            said["because"]?.try { |because| add_recent(because) }
          end

          # A recipe line's number as a row says it, or nil. `as_i?` would raise
          # for one past 32 bits.
          def self.line(said : JSON::Any) : Int32?
            number = said.as_i64?
            number.to_i if number && 0 <= number <= 999_999_999
          end

          # A detail as an object; an empty one for anything else.
          def self.read(detail : String) : Hash(String, JSON::Any)
            JSON.parse(detail).as_h? || {} of String => JSON::Any
          rescue JSON::ParseException
            {} of String => JSON::Any
          end

          private def add_recent(because : JSON::Any) : Nil
            @recent = (@recent + [Because.from_json(because.to_json)]).last(GROUP_RECENT)
          rescue JSON::ParseException
          end

          private def add_changes(list : Array(JSON::Any)) : Nil
            list.each do |change|
              pair = change.as_a?
              next unless pair && pair.size == 2
              line, made = Seen::Group.line(pair[0]), pair[1].as_s?
              next unless line && made
              if @changes.includes?({line, made})
                @again << line unless @again.includes?(line) || @again.size >= GROUP_CHANGES
                next
              end
              @changes << {line, made} if @changes.size < GROUP_CHANGES
            end
          end

          # The row's detail.
          def detail : String
            JSON.build do |json|
              json.object do
                json.field "written", written
                json.field "reason", reason
                json.field "count", count
                json.field "failed", failed
                json.field "first", first_key.lchop(Schedule::TRIGGERED)
                json.field "last", last_key.lchop(Schedule::TRIGGERED)
                json.field "changes", changes
                json.field "again", again unless again.empty?
                json.field "while_closed", true if while_closed?
                json.field "recent", recent
                json.field "because", recent.last unless recent.empty?
              end
            end
          end
        end
      end

      # The groups of a recipe not yet written, as this computer's seen file
      # has them.
      def self.open_groups(seen : Seen, recipe_stable_id : String) : Array(Seen::Group)
        seen.read[recipe_stable_id]?.try(&.groups.values) || [] of Seen::Group
      end

      # The same groups as the history lists them.
      def self.open_records(seen : Seen, recipe_stable_id : String, device : String) : Array(Schedule::RunRecord)
        groups = seen.read[recipe_stable_id]?.try(&.groups) || return [] of Schedule::RunRecord
        groups.map do |kind, group|
          Schedule::RunRecord.new(recipe_stable_id, group.first_key, device, kind, group.ran_at, group.detail)
        end
      end

      # Counts a finished run toward its day, and puts it in its group when
      # one of its kind ran within the last minute. Returns the key of the
      # row the group now stands for, to delete once the seen file says so.
      private def self.tally(log : RunLog, recipe_stable_id : String, entry : Seen::Entry,
                             ran : Schedule::Done, now : Time, device : String) : String?
        failed = ran.outcome == "failed"
        # A run that changed nothing left no row and counts for nothing.
        return unless failed || (ran.outcome == "ran" && ran.written > 0)
        entry.count_run(now.to_s("%F"))
        kind = failed ? "failed" : "ran"
        now_ms = now.to_unix_ms
        last = entry.ended[kind]?
        entry.ended[kind] = now_ms
        unless last && now_ms - last < GROUP_QUIET.total_milliseconds
          # The first failure after good runs is seen at once, and so are they.
          close(log, recipe_stable_id, entry, "ran", device) if failed
          return
        end
        row = log.row(recipe_stable_id, ran.scheduled_for, device) || return
        group = entry.groups[kind] ||= Seen::Group.new(ran.scheduled_for, now_ms)
        group.add(ran.scheduled_for, row[0], row[1], ran.outcome, row[2], now_ms)
        ran.scheduled_for
      end

      # Writes the group of `kind` as its row. The row is inserted before the
      # group is dropped, so a stop between the two writes it once.
      private def self.close(log : RunLog, recipe_stable_id : String, entry : Seen::Entry, kind : String,
                             device : String) : Nil
        group = entry.groups[kind]? || return
        log.group!(recipe_stable_id, group.first_key, device, kind, group.ran_at, group.hash, group.detail)
        entry.groups.delete(kind)
      end

      # Writes every group whose time is up, and deletes a run's row that a
      # stop left after its group had counted it.
      private def self.close_over(log : RunLog, entries : Hash(String, Seen::Entry), now : Time,
                                  device : String) : Nil
        entries.each do |id, entry|
          entry.groups.keys.each do |kind|
            group = entry.groups[kind]
            log.counted!(id, group.last_key, device)
            close(log, id, entry, kind, device) if group.over?(now.to_unix_ms)
          end
        end
      end
    end
  end
end
