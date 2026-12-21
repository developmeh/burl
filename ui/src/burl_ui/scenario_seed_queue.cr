module Burl
  module UI
    module ScenarioSeed
      # Plan 2623 slice 4, frame q4-3: what a close left in the queue file
      # beside the notebook, for a scenario that photographs the next open
      # adding it. One `rename:<title>:<new title>` per line; blank lines
      # and `--` comments are skipped, as in `BURL_UI_SEED_SQL`.
      #
      # **Written through `Burl::WriteQueue`, not copied in.** A queue
      # file's header names the notebook it was made for, and a scenario's
      # notebook gets its id when it is made, so no file written ahead of
      # time could name it: the open would leave it unadded, as made for
      # another notebook. Appended here, before the window attaches its
      # own queue, the entries are the ones the window writes for the same
      # rename, byte for byte.
      QUEUE_ENV_VAR = "BURL_UI_SEED_QUEUE"

      # A rename the seed keeps: the note, as titled now, and its new title.
      record QueuedRename, title : String, new_title : String

      # The renames a spec carries, in order, or nil when a line is not
      # one: the whole seed is then refused, so a scenario never opens on
      # half of what it asked for.
      def self.parse_queue(spec : String?) : Array(QueuedRename)?
        renames = [] of QueuedRename
        (spec || "").each_line do |line|
          text = line.strip
          next if text.empty? || text.starts_with?("--")
          kind, _, rest = text.partition(':')
          title, _, new_title = rest.partition(':')
          return nil if kind != "rename" || title.empty? || new_title.empty?
          renames << QueuedRename.new(title, new_title)
        end
        renames
      end

      # Appends the spec's renames to the queue file beside `database`'s
      # file, and lets go of the queue so the window attaches it. Loud on
      # stderr and writes nothing when a line is not a rename or names no
      # note, on `.apply!`'s terms: the rules waiting on the line the open
      # adds are what fail.
      def self.queue!(database : Burl::Database, spec : String? = ENV[QUEUE_ENV_VAR]?) : Nil
        renames = parse_queue(spec)
        unless renames
          STDERR.puts "burl: #{QUEUE_ENV_VAR} holds a line that is not rename:<title>:<new title>; no queue file written"
          return
        end
        return if renames.empty?
        notes = Burl::Notes.new(database.db)
        stable_ids = renames.map { |rename| notes.resolve_title(rename.title).try { |id| notes.find(id).try(&.stable_id) } }
        if missing = renames.zip(stable_ids).find { |(_, stable)| stable.nil? }
          STDERR.puts "burl: #{QUEUE_ENV_VAR} names #{missing[0].title.inspect}, which is no note here; no queue file written"
          return
        end
        queue = Burl::WriteQueue.attach(database.db, database.path)
        begin
          renames.zip(stable_ids) do |rename, stable|
            queue.append!("rename", stable.not_nil!, rename.title.to_json, Burl::Notes.fold_title(rename.new_title).to_json)
          end
        ensure
          Burl::WriteQueue.detach(database.db)
        end
      end
    end
  end
end
