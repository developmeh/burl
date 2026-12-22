module Burl
  module UI
    module ScenarioSeed
      # Plan 2623 slice 4, frame q4-3: what a close left in the queue file
      # beside the notebook, for a scenario that photographs the next open
      # adding it. One `rename:<title>:<new title>` or, for slice 5a's
      # frames q5-1 and q5-2, `action:<verb>:<file>` per line; blank lines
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

      # An export or an import a close left (plan 2623 slices 5a and 5b,
      # frames q5-1 and q5-2):
      # its verb, as the File menu's action is named, and the file it would
      # write or read, beside the notebook.
      record QueuedAction, verb : String, file : String

      # The verbs an `action:` line may name: the exports slice 5a queues, and
      # slice 5b's import.
      QUEUE_SEED_VERBS = %w[export-sql export-markdown export-html export-stripped import-copy]

      # The lines a spec carries, in order, or nil when a line is neither a
      # rename nor an action: the whole seed is then refused, so a scenario
      # never opens on half of what it asked for.
      def self.parse_queue(spec : String?) : Array(QueuedRename | QueuedAction)?
        lines = [] of QueuedRename | QueuedAction
        (spec || "").each_line do |line|
          text = line.strip
          next if text.empty? || text.starts_with?("--")
          kind, _, rest = text.partition(':')
          first, _, second = rest.partition(':')
          return nil if first.empty? || second.empty?
          case kind
          when "rename" then lines << QueuedRename.new(first, second)
          when "action"
            return nil unless QUEUE_SEED_VERBS.includes?(first)
            lines << QueuedAction.new(first, second)
          else return nil
          end
        end
        lines
      end

      # Appends the spec's renames and actions to the queue file beside
      # `database`'s file, in order, and lets go of the queue so the window
      # attaches it. Loud on stderr and writes nothing when a line is
      # neither, or a rename names no note, on `.apply!`'s terms: the rules
      # waiting on the line the open adds are what fail.
      def self.queue!(database : Burl::Database, spec : String? = ENV[QUEUE_ENV_VAR]?) : Nil
        lines = parse_queue(spec)
        unless lines
          STDERR.puts "burl: #{QUEUE_ENV_VAR} holds a line that is not rename:<title>:<new title> or action:<verb>:<file>; no queue file written"
          return
        end
        return if lines.empty?
        notes = Burl::Notes.new(database.db)
        stable_ids = lines.map do |line|
          line.is_a?(QueuedRename) ? notes.resolve_title(line.title).try { |id| notes.find(id).try(&.stable_id) } : ""
        end
        if missing = lines.zip(stable_ids).find { |(_, stable)| stable.nil? }
          STDERR.puts "burl: #{QUEUE_ENV_VAR} names #{missing[0].as(QueuedRename).title.inspect}, which is no note here; no queue file written"
          return
        end
        queue = Burl::WriteQueue.attach(database.db, database.path)
        begin
          lines.zip(stable_ids) do |line, stable|
            case line
            in QueuedRename
              queue.append!("rename", stable.not_nil!, line.title.to_json, Burl::Notes.fold_title(line.new_title).to_json)
            in QueuedAction
              # As the window keeps an export (`App::QueuedExport`) or an import
              # (`App::QueuedImport`).
              path = File.join(File.dirname(database.path), line.file)
              change = if line.verb == App::QUEUE_IMPORT_ACTION
                         App::QueuedImport.new(path, nil, false, "Import from a copy").to_json
                       else
                         {action: line.verb, path: path, absolute: false, base_url: nil, was_bytes: nil}.to_json
                       end
              queue.append!("action", "", nil, change)
            end
          end
        ensure
          Burl::WriteQueue.detach(database.db)
        end
      end
    end
  end
end
