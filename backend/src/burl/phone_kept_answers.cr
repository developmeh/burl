require "./discovery/advert"
require "json"
require "./phone_engine"

module Burl
  # Answers kept in a phone copy's write log (plan note 3067,
  # PHONE-KEPT-ANSWER). An app older than the copy's format could not write
  # a tapped answer into it, and kept it in `write_log`. Nothing on a phone
  # replayed that log.
  #
  # The phone does not replay it. It sets each entry aside in a file beside
  # the copy (`KEPT_SUFFIX`), read while the copy still reads as it did when
  # the tap was made, so a tap shows as the one line it changed. From there
  # a pull that replaces the copy leaves it alone. The conflicts sheet shows
  # it, and only the person's tap writes it, through `#answer`.
  class PhoneEngine
    KEPT_SUFFIX = ".kept"
    # How much of an entry's words the dialog shows.
    KEPT_WORDS_SHOWN = 200
    # And of a note's title.
    KEPT_TITLE_SHOWN = 60

    # One thing kept: an answer (`line` set), or words for an entry that is
    # more than an answer, which is shown and never offered. `seq` and `at`
    # are the log row it came from. `option` is the option's text when it
    # was set aside, and `typed` what was typed into an Other field.
    class Kept
      include JSON::Serializable

      getter seq : Int64
      getter at : String
      getter note : String
      getter line : String?
      getter now : String = ""
      getter option : String = ""
      getter question : String = ""
      getter question_line : String = ""
      getter? want : Bool = false
      getter typed : String? = nil
      getter words : String = ""
      property? told : Bool = false
      # Said since its line or note went: its words, once.
      property? gone_told : Bool = false

      # What makes two entries the same one, read twice.
      def tapped
        {seq, at, note, line, option, want?, typed, words}
      end

      def initialize(@seq, @at, @note, @line = nil, @now = "", @option = "", @question = "",
                     @question_line = "", @want = false, @typed = nil, @words = "")
      end
    end

    # What is set aside for the copy at `path`. A file that does not read is
    # moved to a name of its own, never deleted, and said in the file that takes
    # its place.
    def self.kept_at(path : String) : Array(Kept)
      file = "#{path}#{KEPT_SUFFIX}"
      File.exists?(file) ? Array(Kept).from_json(File.read(file)) : [] of Kept
    rescue JSON::ParseException
      aside = "#{path}#{KEPT_SUFFIX}.unreadable"
      number = 1
      while File.exists?(aside)
        aside = "#{path}#{KEPT_SUFFIX}.unreadable-#{number += 1}"
      end
      File.rename("#{path}#{KEPT_SUFFIX}", aside)
      said = [Kept.new(0_i64, "", "", words: "a file of kept answers that cannot be read, left as #{File.basename(aside)}")]
      keep!(path, said)
      said
    end

    protected def self.keep!(path : String, kept : Array(Kept)) : Nil
      temp = "#{path}#{KEPT_SUFFIX}.part"
      File.open(temp, "w") do |file|
        file.print(kept.to_json)
        file.fsync
      end
      File.rename(temp, "#{path}#{KEPT_SUFFIX}")
    end

    # Empties the write log of a fetched file, before it is put in place: a
    # fetched file starts with an empty write log. Leaves no `-wal` holding
    # anything beside it, since `.replace!` moves the main file alone. A log
    # left beside `path` by an earlier download is deleted unread. A file
    # whose log is empty already is not written to.
    def self.empty_log!(path : String) : Nil
      drop_log_files(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        next unless log?(db) && db.query_one?("SELECT 1 FROM write_log LIMIT 1", as: Int64)
        db.exec "DELETE FROM write_log"
        db.query_one("PRAGMA wal_checkpoint(TRUNCATE)", as: {Int64, Int64, Int64})
      end
      raise Refused.new("the fetched file could not be closed") if File.info?("#{path}-wal").try { |i| i.size > 0 }
    end

    def self.drop_log_files(path : String) : Nil
      {"#{path}-wal", "#{path}-shm"}.each { |left| File.delete?(left) }
    end

    private def self.log?(db : DB::Database) : Bool
      !db.query_one?("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'write_log'", as: Int64).nil?
    end

    # `.set_aside` for a copy no engine holds open.
    def self.put_aside_closed(path : String) : Nil
      return unless File.exists?(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |db| set_aside(db, path) }
    end

    # How many kept answers the copy at `path` still waits on, read with no
    # engine: what removing the notebook would lose.
    def self.kept_waiting_at(path : String) : Int32
      return 0 unless File.exists?(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        set_aside(db, path)
        kept_at(path).count do |k|
          line = k.line || next false
          text = db.query_one?("SELECT text FROM blocks WHERE stable_id = ?", line, as: String)
          !text.nil? && text != k.now
        end
      end
    end

    # Moves every row of the copy's write log into the file beside it,
    # writing no note and signing nothing. The file is written before the
    # rows are deleted, so a stop between the two reads the same rows again,
    # and a row already set aside is not set aside twice.
    def self.set_aside(db : DB::Database, path : String) : Nil
      return unless log?(db)
      rows = db.query_all("SELECT seq, at, kind, note, base, change FROM write_log ORDER BY at, seq",
        as: {Int64, String, String, String, String?, String})
      return if rows.empty?
      kept = kept_at(path)
      # By what was tapped too: the log numbers its rows from 1 again once it
      # is emptied.
      before = kept.map(&.tapped).to_set
      # The entries of rows still in the log: read before, and stopped before
      # their rows were deleted.
      again = rows.map { |r| {r[0], r[1]} }.to_set
      rows.each do |(seq, at, kind, note, base, change)|
        found = read_entry(db, seq, at, kind, note, base, change).reject do |one|
          # An older row read again never replaces the later tap held.
          before.includes?(one.tapped) || (!one.question_line.empty? && kept.any? do |k|
            k.note == one.note && k.question_line == one.question_line &&
              again.includes?({k.seq, k.at}) && ({k.at, k.seq} <=> {one.at, one.seq}) > 0
          end)
        end
        # Under {single} the latest tap of a question is the answer.
        found.each do |one|
          next if one.question_line.empty?
          kept.reject! { |k| k.note == one.note && k.question_line == one.question_line }
        end
        kept.concat(found)
      end
      keep!(path, kept)
      rows.each { |row| db.exec "DELETE FROM write_log WHERE seq = ?", row[0] }
    end

    # The answers one log row holds, or one `Kept` of words for a row that
    # is anything else.
    private def self.read_entry(db : DB::Database, seq : Int64, at : String, kind : String, note : String,
                                base : String?, change : String) : Array(Kept)
      as_words = ->(words : String) { [Kept.new(seq, at, note, words: words)] }
      return as_words.call("#{kind}: #{change}") unless kind == "save"
      id = db.query_one?("SELECT id FROM notes WHERE stable_id = ?", note, as: Int64)
      return as_words.call(change) unless id
      lines = begin
        Array({String?, String}).from_json(change)
      rescue JSON::ParseException
        return as_words.call(change)
      end
      blocks = Blocks.new(db).of(id)
      known = WriteLog::Entry.new(seq, at, note, kind, base, change, nil).known_base
      was = known ? known.to_h : blocks.to_h { |b| {b.stable_id.as(String), b.text} }
      same_lines = lines.map(&.[0]) == blocks.map(&.stable_id.as(String?))
      if same_lines
        changed = (0...lines.size).reject { |i| was[blocks[i].stable_id.as(String)]? == lines[i][1] }
        if answers = read_answers(seq, at, note, blocks, lines, changed)
          return answers
        end
      end
      added = lines.map(&.[1]) - blocks.map(&.text)
      as_words.call((added.empty? ? lines.map(&.[1]) : added).join(" / "))
    end

    # The changed lines read as answers, or nil when any of them is not one.
    private def self.read_answers(seq : Int64, at : String, note : String, blocks : Array(Blocks::Block),
                                  lines : Array({String?, String}), changed : Array(Int32)) : Array(Kept)?
      current = BurlMd.questions(Blocks.join(blocks.map(&.text)))
      tapped = BurlMd.questions(Blocks.join(lines.map(&.[1])))
      found = [] of {Int32, Bool, Kept}
      changed.each do |row|
        question = current.find { |q| q.items.any? { |i| i.line == row } } || return nil
        item = question.items.find { |i| i.line == row } || return nil
        after = tapped.flat_map(&.items).find { |i| i.line == row } || return nil
        typed = nil
        unless after.text == item.text
          label = item.label || item.filled_label
          return nil unless label && after.checked? && after.text.starts_with?(label)
          typed = after.text[label.size..]
        end
        single = question.kind.single?
        kept = Kept.new(seq, at, note, blocks[row].stable_id, lines[row][1], item.text, question.title,
          single ? blocks[question.line].stable_id.to_s : "", after.checked?, typed)
        found << {question.line, single, kept}
      end
      # A tick under {single} unticks the others by itself: only the tick was
      # tapped.
      ticked = found.select { |f| f[2].want? }.map { |f| f[0] }.to_set
      found.reject { |f| f[1] && !f[2].want? && ticked.includes?(f[0]) }.map { |f| f[2] }
    end

    # The answers still owed on this copy, by note stable id: one whose line
    # already reads as the tap left it asks nothing.
    private def kept_answers : Hash(String, Array(Kept))
      owed = Hash(String, Array(Kept)).new
      PhoneEngine.kept_at(@db.path).each do |k|
        line = k.line || next
        text = @db.db.query_one?("SELECT text FROM blocks WHERE stable_id = ?", line, as: String)
        next if text.nil? || text == k.now
        (owed[k.note] ||= [] of Kept) << k
      end
      owed
    end

    # What was set aside since this was last asked: how many answers wait,
    # and the words of each entry that is not an answer, or whose line or note
    # is gone, which is shown nowhere else. Long words are cut here; the file
    # keeps them whole. Third, each note the counted answers are on, once: its
    # title as the dialog shows it, and its page.
    def kept_untold : {Int32, Array(String), Array({String, String})}
      kept = PhoneEngine.kept_at(@db.path)
      answers = 0
      words = [] of String
      on = [] of String
      said = false
      kept.each do |k|
        line = k.line
        text = line && @db.db.query_one?("SELECT text FROM blocks WHERE stable_id = ?", line, as: String)
        if line && text.nil?
          next if k.gone_told?
          k.gone_told = true
          words << (k.question.empty? ? k.now : "#{k.question} #{k.now}")
        else
          next if k.told?
          if line.nil?
            words << k.words
          elsif text != k.now
            answers += 1
            on << k.note
          end
        end
        k.told = true
        said = true
      end
      PhoneEngine.keep!(@db.path, kept) if said
      {answers, words.map { |w| cut(w, KEPT_WORDS_SHOWN) }, on.uniq.compact_map { |sid| kept_note(sid) }}
    end

    private def cut(words : String, at : Int32) : String
      words.size > at ? "#{words[0, at]}..." : words
    end

    # A title is somebody's text: cleaned as a stated name is, and cut.
    private def kept_note(sid : String) : {String, String}?
      id = @db.db.query_one?("SELECT id FROM notes WHERE stable_id = ?", sid, as: Int64) || return
      note = Notes.new(@db.db).find(id) || return
      title = Discovery::Advert.clean(note.title.gsub(/[\x00-\x1F\x7F-\x9F]/, " ")).presence || "(no name)"
      {cut(title, KEPT_TITLE_SHOWN), File.join(HtmlExport::NOTES_DIR, HtmlExport.filename_for(note))}
    end

    # `#answer_conflict` on a line a kept answer waits on. 0 leaves the note
    # as it is; N takes the Nth, through `#answer` or `#answer_text`, so it
    # is checked and signed as a tap is. The line's kept answers go once one
    # is chosen.
    private def answer_kept(note_id : Int64, line : String, version : Int32, signer : Identity::Signs?) : String
      notes = Notes.new(@db.db)
      note = notes.find(note_id) || raise Refused.new("note #{note_id} is not in this copy")
      # The list `#conflicts` numbered: the entries still owed.
      mine = (kept_answers[note.stable_id]? || [] of Kept).select { |k| k.line == line }
      path = if version.zero?
               page(note_id)
             else
               kept = mine[version - 1]? || raise Refused.new("that line was not sent a version #{version}")
               row = notes.blocks.of(note_id).index { |b| b.stable_id == line } ||
                     raise Refused.new("The note changed before your answer was saved.")
               questions = BurlMd.questions(note.body)
               asked = questions.index { |q| q.items.any? { |i| i.line == row } } ||
                       raise Refused.new("The note changed before your answer was saved.")
               option = questions[asked].items.index! { |i| i.line == row }
               raise Refused.new("The note changed before your answer was saved.") unless questions[asked].items[option].text == kept.option
               if typed = kept.typed
                 answer_text(note_id, asked, option, typed, signer)
               else
                 answer(note_id, asked, option, kept.want?, signer)
               end
             end
      PhoneEngine.keep!(@db.path, PhoneEngine.kept_at(@db.path).reject { |k| k.line == line })
      path
    end
  end
end
