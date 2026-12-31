require "burl-md"
require "./markdown_tasks"
require "./verbs/questions_kept"

module Burl
  # No tool of `burl-mcp` ticks or unticks an option of a question (note
  # 2899; Paul, 2026-12-22: "It can only mark them stale"). Inside `.kept`,
  # each write window is compared before its COMMIT: the ticked questions of
  # the notes it wrote must be the ones they had, each with the same lines.
  # A raise there rolls the window back, so nothing of the write lands.
  #
  # The comparison is of what the file held under the write lock, so a tick a
  # person made since the caller read is on both sides. The questions are
  # taken together over the window's notes, so one moved whole keeps its tick.
  #
  # A write kept in the write log opens no such window, and a newer burl's
  # replay is not held to this, so it is compared before it is kept
  # (`.keeping!`): what the caller changes, against the lines it read, or
  # the file's where it read none.
  #
  # Outside `.kept` nothing is looked at: burl itself is where a person ticks.
  module QuestionTicks
    # Raised in place of the COMMIT, or of the kept entry.
    class Refused < Exception
    end

    # `burl-md` reads an option whose text starts so as a filled field.
    private OTHER = "Other: "
    private STALE = /(\{(?:single|multi)) stale\}/

    private record Question, title : String, lines : Array(String), ticked : Bool,
      lone_field : Bool, lone_text : Bool, unboxed_other : Bool

    # A ticked question, and the note that holds it.
    private record Ticked, note : String, question : Question

    private class Watch
      # Each note the open window wrote, as it was before the first write.
      getter before = {} of Int64 => {String, String, Array(String)}
    end

    # The fibers inside `.kept`. The lock is for the one other thread a
    # process here has, as `WriteTransaction`'s busy timeouts say.
    @@watches = {} of Fiber => Watch
    @@lock = Mutex.new

    # Runs the block with its writes held to the rule.
    def self.kept(&)
      fiber = Fiber.current
      return yield if watch?(fiber)
      @@lock.synchronize { @@watches[fiber] = Watch.new }
      begin
        yield
      ensure
        @@lock.synchronize { @@watches.delete(fiber) }
      end
    end

    # Told before note `id`'s lines or format change, on the window's
    # connection.
    def self.writing(session : DB::Database | DB::Connection, id : Int64) : Nil
      watch = watch?(Fiber.current) || return
      return if watch.before.has_key?(id)
      watch.before[id] = read(session, id)
    end

    # Raises `Refused` when the window about to commit on `conn` changes what
    # is ticked.
    def self.check!(conn : DB::Connection) : Nil
      watch = watch?(Fiber.current) || return
      return if watch.before.empty?
      were, are = [] of Ticked, [] of Ticked
      watch.before.each do |id, (title, format, lines)|
        now_title, now_format, now = read(conn, id)
        next if format == now_format && lines == now
        ticked({title, format, lines}, {now_title, now_format, now}, were, are)
      end
      compare!(were, are)
    end

    # Raises `Refused` when a write about to be kept for note `id` changes
    # what is ticked in `from`, the lines its caller read, or the file's.
    def self.keeping!(session : DB::Database | DB::Connection, id : Int64,
                      change : Array(String), from : Array(String)? = nil) : Nil
      watch?(Fiber.current) || return
      title, format, lines = read(session, id)
      were, are = [] of Ticked, [] of Ticked
      ticked({title, format, from || lines}, {title, format, change}, were, are)
      compare!(were, are)
    end

    # `.keeping!` for a note that is not made yet.
    def self.keeping_new!(title : String, format : String, lines : Array(String)) : Nil
      watch?(Fiber.current) || return
      were, are = [] of Ticked, [] of Ticked
      ticked({title, format, [] of String}, {title, format, lines}, were, are)
      compare!(were, are)
    end

    # Adds one note's ticked questions, before and after a write.
    private def self.ticked(before : {String, String, Array(String)}, after : {String, String, Array(String)},
                            were : Array(Ticked), are : Array(Ticked)) : Nil
      was = questions(before[1], before[2])
      fields = was.compact_map { |q| BurlMd::WikiLinks.as_read(q.title) if q.lone_field }
      was.each { |q| were << Ticked.new(before[0], q) if q.ticked }
      questions(after[1], after[2]).each do |q|
        # A lone field has no label, so a filled one reads as any lone
        # option: it is known by having been a field.
        are << Ticked.new(after[0], q) if q.ticked || (q.lone_text && fields.includes?(BurlMd::WikiLinks.as_read(q.title)))
      end
    end

    # Raises `Refused` unless each ticked question of `are` is one of `were`,
    # and none of `were` is left over. The unchanged ones are paired first.
    private def self.compare!(were : Array(Ticked), are : Array(Ticked)) : Nil
      left = were.dup
      changed = are.reject do |now|
        take(left) { |was| was.question.title == now.question.title && was.question.lines == now.question.lines }
      end
      added = changed.reject do |now|
        take(left) { |was| ids_added?(was.question.lines, now.question.lines) }
      end
      found = added.first? || left.first? || return
      hint = if found.question.unboxed_other
               " An option that starts \"Other: \" and words reads as filled in: " \
               "ask with burl_question_ask with other: true, or word the option otherwise."
             end
      raise Refused.new("#{found.note} has the question \"#{found.question.title}\", and only the person " \
                        "ticks or unticks an option of a question. Nothing was written. " \
                        "burl_question_stale closes a question that no longer needs an answer.#{hint}")
    end

    private def self.take(from : Array(Ticked), & : Ticked -> Bool) : Bool
      at = from.index { |one| yield one } || return false
      from.delete_at(at)
      true
    end

    # Whether `now` is `were` with at most a link's id added where the link
    # had none: a rename binds one. An id that changes or goes points the
    # same words at another note.
    private def self.ids_added?(were : Array(String), now : Array(String)) : Bool
      return false unless were.size == now.size
      were.zip(now).all? do |old, new|
        next true if old == new
        next false unless BurlMd::WikiLinks.as_read(old) == BurlMd::WikiLinks.as_read(new)
        had = BurlMd::WikiLinks.extract(old).map(&.id)
        has = BurlMd::WikiLinks.extract(new).map(&.id)
        had.size == has.size && had.zip(has).all? { |was, is| was.nil? || was == is }
      end
    end

    # The questions of a note's `lines`, each from its heading to the end of
    # its last option, without the stale word, which a write may change under
    # a tick.
    private def self.questions(format : String, lines : Array(String)) : Array(Question)
      found = [] of Question
      return found unless format == "markdown"
      body = lines.join('\n')
      return found unless Verbs::QuestionsKept.marked?(body)
      boxes = MarkdownTasks.scan(body).select(&.checked).map(&.line)
      BurlMd.questions(body).each do |q|
        last = {q.marker_line, q.items.last?.try(&.last_line) || 0}.max
        boxed = q.items.any?(&.checked?) || boxes.any? { |line| q.line <= line <= last }
        other = q.items.any? { |i| i.filled_label == OTHER }
        text = (q.line..last).map { |at| at == q.marker_line ? lines[at].sub(STALE, "\\1}") : lines[at] }
        lone = q.items.size == 1 ? q.items.first : nil
        found << Question.new(q.title, text, boxed || other, !!lone.try(&.field?),
          !!lone.try { |i| !i.field? }, other && !boxed)
      end
      found
    end

    # The window on this fiber is over, committed or not.
    def self.closed : Nil
      watch?(Fiber.current).try(&.before.clear)
    end

    private def self.watch?(fiber : Fiber) : Watch?
      @@lock.synchronize { @@watches[fiber]? }
    end

    private def self.read(session : DB::Database | DB::Connection, id : Int64) : {String, String, Array(String)}
      row = session.query_one?("SELECT title, format FROM notes WHERE id = ?", id, as: {String, String})
      lines = session.query_all("SELECT text FROM blocks WHERE note_id = ? ORDER BY ordinal", id, as: String)
      title, format = row || {"", ""}
      {title, format, lines}
    end
  end
end
