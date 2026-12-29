require "./draft"
require "./given"
require "./not_saved"
require "./writing"

module Burl
  module Mount
    # What a `--write` mount does with the files opened for writing: the
    # record of what was read, the save, and the text of a save nothing took.
    module Saving
      def self.hooks(writing : Writing, given : Given, keeper : NotSaved, said : String ->,
                     who : UInt32 -> ReadLog::Caller) : Draft::Hooks
        saver = Saver.new(writing.database, given)
        Draft::Hooks.new(
          who: who,
          save: ->(save : Saver::Save) do
            # A save into a file that was moved or replaced would be seen by
            # nobody.
            raise Saver::Refusal.new(Saver::Reason::NotWritable) unless writing.intact?
            # Moved out of `--note` since it was opened.
            if writing.part && !writing.notebook.tree.note(save.note)
              raise Saver::Refusal.new(Saver::Reason::MovedOut)
            end
            saver.save(save)
          end,
          read: ->(caller : ReadLog::Caller, note : String, version : String, content : Bytes) do
            record(given, caller, note, version, content)
          end,
          refused: ->(note : String, bytes : Bytes, reason : Saver::Reason?) do
            keeper.keep(note, bytes, why(reason))
            nil
          end,
          said: said,
          shut: ->(note : String) { shut?(writing, note) },
          kept: -> { shown(writing, keeper.texts) })
      end

      # Only the texts of notes the folder shows: a deleted note, or one outside
      # `--note`, has none here.
      private def self.shown(writing : Writing,
                             texts : Array(NotSaved::Text)) : Array(NotSaved::Text)
        tree = writing.notebook.tree
        texts.select { |text| tree.note(text.note) }
      end

      # Whether the note is archived, by the rule the save itself is held to,
      # so a program hears it at the open. No when that cannot be told: the
      # save still asks.
      private def self.shut?(writing : Writing, note : String) : Bool
        db = writing.database.db
        if id = db.query_one?("SELECT id FROM notes WHERE stable_id = ?", note, as: Int64)
          ReadOnly.check!(db, id, ReadOnly::Write::Body)
        end
        false
      rescue ReadOnly::Refused
        true
      rescue DB::Error | SQLite3::Exception
        false
      end

      private def self.record(given : Given, caller : ReadLog::Caller, note : String,
                              version : String, content : Bytes) : Nil
        return unless owner = Draft.owner(caller)
        return given.lost(owner, note) unless version.matches?(Given::HASH)
        given.given(owner, note, version, Given.digest(String.new(content)))
      end

      # Whether the process still runs. Yes when that cannot be told, since a
      # living process taken for a dead one would count as having read nothing.
      def self.alive?(owner : Given::Owner) : Bool
        stat = File.read("/proc/#{owner.pid}/stat")
        stat[(stat.rindex!(')') + 1)..].split[19].to_u64 == owner.start
      rescue File::NotFoundError
        false
      rescue IO::Error | ArgumentError | IndexError | Enumerable::NotFoundError
        true
      end

      # The record of what was read means something for one boot, so it goes
      # in the runtime folder, which is in memory, when there is one.
      def self.given_dir(state_dir : String) : String
        runtime = ENV["XDG_RUNTIME_DIR"]?
        runtime && !runtime.empty? ? File.join(runtime, "burl") : state_dir
      end

      def self.boot : String
        File.read("/proc/sys/kernel/random/boot_id").strip
      end

      private def self.why(reason : Saver::Reason?) : String
        case reason
        in Nil              then "the mount ended or failed first"
        in .not_text?       then "it is not text (not UTF-8, or it holds a NUL byte)"
        in .too_large?      then "it is over 4 MiB or 100,000 lines"
        in .note_gone?      then "the note is gone"
        in .moved_out?      then "the note is not under the one given to --note"
        in .read_only_note? then "the note is read-only"
        in .busy?           then "the notebook is busy"
        in .not_writable?   then "the notebook cannot be written"
        end
      end
    end
  end
end
