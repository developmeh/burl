require "./trigger_group"
require "digest/sha256"
require "json"
require "../paths"

module Burl
  module Recipe
    module Trigger
      # What this computer saw under the notes its triggered recipes watch,
      # one file per notebook beside the timer's (note 2976). It grants
      # nothing: without an accept nothing runs, and a lost file costs one
      # run of an accepted recipe.
      #
      # Whoever reads, compares, runs and writes back does so inside
      # `#locked`, so two windows, or a window and the timer, start one run.
      class Seen
        # A note directly under a watched one: the hash of it and all below
        # it, and digests of its own content. The hash says whether it has to
        # be read at all, the digests whether what counts changed.
        class Child
          include JSON::Serializable

          property hash : String
          # Its text, and apart from it its title, place and put-away.
          property body : String
          property place : String

          def initialize(@hash : String, @body : String, @place : String)
          end
        end

        # `unsure` when the write names this computer and `here` cannot be
        # vouched for.
        record Writer, client : String, author : String, host : String, here : Bool, from : String?,
          unsure : Bool = false do
          include JSON::Serializable

          @[JSON::Field(emit_null: true)]
          @from : String?
        end

        record Change, note : String, kind : String, writer : Writer? do
          include JSON::Serializable

          @[JSON::Field(emit_null: true)]
          @writer : Writer?
        end

        record Because, changes : Array(Change), more : Int32 do
          include JSON::Serializable
        end

        # One change a run waits on: the note as it was, and when it was
        # made.
        record Met, was : String, at_ms : Int64 do
          include JSON::Serializable
        end

        # What is kept for one recipe.
        class Entry
          include JSON::Serializable
          # The watched note's stable id.
          property parent : String
          # By stable id.
          property children = {} of String => Child
          # When its last triggered run started, in milliseconds, for the
          # spacing.
          property last_run_ms : Int64? = nil
          # How long that run held the notebook, when it found across it.
          property kept_ms : Int64 = 0
          # The changes no run has started for, by the note's stable id, and
          # when the first of them was made: what a wait is counted from.
          property met = {} of String => Met
          property since_ms : Int64? = nil
          # When a change that waits may start a run.
          property ready_ms : Int64? = nil
          # The day it reached the ceiling. It starts no run until a person
          # says go on. Deleting this file lifts the hold.
          property held_on : String? = nil
          # A person pressed stop. Only go on lifts it.
          property? stopped = false
          # The runs that wrote or failed on `day`. Kept here and never read
          # from the history, whose rows can arrive from another file.
          property day : String? = nil
          property today = 0
          # Runs that failed since the last one that did not.
          property failures = 0
          # The open groups of its history, and when the last run of each
          # kind ended, by "ran" and "failed".
          property groups = {} of String => Group
          property ended = {} of String => Int64
          # Its last run was handed back before it wrote, so it runs again.
          property? again : Bool = false
          # Children with a change no run has started for yet: a run that
          # writes one of them does not take it as seen for this recipe.
          property owed = [] of String
          # The last recorded write and the count of syncs when its notes
          # were seen, so a later write can be told from an earlier one.
          property mark : Int64 = 0
          property syncs : Int64 = 0
          # Which file the notebook was then (`Trigger.file_id`): a pull
          # renames another over it, and the two above mean nothing in that.
          property file : String? = nil
          # What the run under way was started for, and its occurrence, until
          # its row is finished and takes it.
          property because : Because? = nil
          property because_for : String? = nil

          def initialize(@parent : String)
          end

          # How many runs count toward `date`.
          def counted(date : String) : Int32
            day == date ? today : 0
          end

          # A run that did not fail ends the row of failures; a skipped one is
          # no run.
          def count_failures(outcome : String) : Nil
            case outcome
            when "failed" then @failures += 1
            when "ran"    then @failures = 0
            end
          end

          def count_run(date : String) : Nil
            @today = counted(date) + 1
            @day = date
          end
        end

        getter path : String

        def initialize(notebook : String, state : String = Paths.state_dir)
          name = Digest::SHA256.hexdigest(File.expand_path(notebook))[0, 16]
          @path = File.join(state, "recipe-trigger-seen-#{name}.json")
        end

        # By recipe stable id. A file that is not there or does not read has
        # seen nothing.
        def read : Hash(String, Entry)
          Hash(String, Entry).from_json(File.read(@path))
        rescue File::NotFoundError | JSON::ParseException
          {} of String => Entry
        end

        # Replaces the file, private to the user. Raises `File::Error` when
        # it cannot, and the caller starts nothing until it can.
        def write(entries : Hash(String, Entry)) : Nil
          Dir.mkdir_p(File.dirname(@path))
          temporary = "#{@path}.#{Process.pid}.tmp"
          File.write(temporary, entries.to_json, perm: 0o600)
          File.rename(temporary, @path)
        end

        # Runs the block while no one else holds this notebook's file. False,
        # and the block not run, when another does: they see to the change.
        def locked(&) : Bool
          Dir.mkdir_p(File.dirname(@path))
          File.open("#{@path}.lock", "w", perm: 0o600) do |lock|
            begin
              lock.flock_exclusive(blocking: false)
            rescue IO::Error
              return false
            end
            yield
          end
          true
        end
      end
    end
  end
end
