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
  # Outside `.kept` nothing is looked at: burl itself is where a person ticks.
  module QuestionTicks
    # Raised in place of the COMMIT.
    class Refused < Exception
    end

    # `burl-md` reads an option whose text starts so as a filled field.
    private OTHER    = "Other: "
    private STALE    = /(\{(?:single|multi)) stale\}/
    private BOUND_ID = /::[0-9a-f]{32}\]\]/

    private record Question, title : String, lines : Array(String), ticked : Bool,
      lone_field : Bool, lone_text : Bool

    # A note, a question in it and the question's lines.
    private alias Ticked = {String, String, Array(String)}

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
        was = questions(format, lines)
        fields = was.compact_map { |q| q.title if q.lone_field }
        was.each { |q| were << {title, q.title, q.lines} if q.ticked }
        questions(now_format, now).each do |q|
          # A lone field has no label, so a filled one reads as any lone
          # option: it is known by having been a field.
          are << {now_title, q.title, q.lines} if q.ticked || (q.lone_text && fields.includes?(q.title))
        end
      end
      note, question = difference(are, were) || difference(were, are) || return
      raise Refused.new("#{note} has the question \"#{question}\", and only the person ticks or " \
                        "unticks an option of a question. Nothing was written. " \
                        "burl_question_stale closes a question that no longer needs an answer.")
    end

    # The note and title of the first of `these` whose question and lines
    # `those` does not hold as often.
    private def self.difference(these : Array(Ticked), those : Array(Ticked)) : {String, String}?
      left = those.map { |(_, title, lines)| {title, lines} }
      these.each do |(note, title, lines)|
        at = left.index({title, lines})
        return {note, title} unless at
        left.delete_at(at)
      end
      nil
    end

    # The questions of a note's `lines`, each from its heading to the end of
    # its last option, without what a write may change under a tick: the
    # stale word, and the id burl binds into a link.
    private def self.questions(format : String, lines : Array(String)) : Array(Question)
      found = [] of Question
      return found unless format == "markdown"
      body = lines.join('\n')
      return found unless Verbs::QuestionsKept.marked?(body)
      boxes = MarkdownTasks.scan(body).select(&.checked).map(&.line)
      BurlMd.questions(body).each do |q|
        last = {q.marker_line, q.items.last?.try(&.last_line) || 0}.max
        ticked = q.items.any? { |i| i.checked? || i.filled_label == OTHER } ||
                 boxes.any? { |line| q.line <= line <= last }
        text = (q.line..last).map do |at|
          line = lines[at].gsub(BOUND_ID, "]]")
          at == q.marker_line ? line.sub(STALE, "\\1}") : line
        end
        lone = q.items.size == 1 ? q.items.first : nil
        found << Question.new(q.title, text, ticked, !!lone.try(&.field?), !!lone.try { |i| !i.field? })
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
