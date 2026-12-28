require "burl-md"
require "../blocks"
require "../markdown_tasks"

module Burl
  module Verbs
    # A recipe changes no question in a note and answers none
    # (burl-coordinator, 2026-12-22; note 2898). A question is a heading
    # marked `{single}` or `{multi}` over a checkbox list, its answer is a
    # tick, and the tick is read as the word of the person who was asked.
    module QuestionsKept
      alias Line = {String?, String}

      # A question's lines with their ids, from its heading to the end of its
      # last option, and whether they hold a tick. What is nested under an
      # option is no answer to burl, but a person who reads the note sees it
      # there (security-coordinator, 2026-12-22).
      private record Asked, title : String, lines : Array(Line), ticked : Bool

      # Raises `Refused` when a step that turns the lines `before` of the note
      # `title` into `after` would change a question that was there, or leave
      # one that was not there with a tick. The two are compared, and not
      # the text a step brings: a marked heading put above ticks that were
      # there answers a question too.
      def self.check!(title : String, before : Array(Line), after : Array(Line)) : Nil
        were, are = asked(before), asked(after)
        were.each do |id, question|
          next if are[id]?.try(&.lines) == question.lines
          raise Refused.new("#{title} has the question \"#{question.title}\", and a recipe does not change a question")
        end
        are.each { |id, question| unanswered!(title, question) unless were.has_key?(id) }
      end

      # Raises `Refused` when `body`, the text of a new note, has a question
      # with a tick.
      def self.check_new!(title : String, body : String) : Nil
        lines = Blocks.split(body).map { |text| {nil.as(String?), text} }
        asked(lines).each_value { |question| unanswered!(title, question) }
      end

      # Whether `after`, the lines of `before` with some changed, holds no
      # line that could mark a question, given that `before` holds none. False
      # when lines came or went.
      def self.unmarked?(before : Array(Line), after : Array(Line)) : Bool
        after.size == before.size &&
          after.each_with_index.all? { |(_, text), at| text == before[at][1] || !marked?(text) }
      end

      # Whether `body` can hold a question at all: a quick look before it is
      # parsed.
      def self.marked?(body : String) : Bool
        body.includes?("{single") || body.includes?("{multi")
      end

      private def self.unanswered!(title : String, question : Asked) : Nil
        return unless question.ticked
        raise Refused.new("#{title} would have the question \"#{question.title}\" answered, and a recipe does not answer a question")
      end

      # The questions in `lines` by their heading's id, or by its place for a
      # heading the step writes.
      private def self.asked(lines : Array(Line)) : Hash(String | Int32, Asked)
        found = {} of String | Int32 => Asked
        Pages.whole_reads += 1
        body = Blocks.join(lines.map(&.[1]))
        return found unless marked?(body)
        ticks = MarkdownTasks.scan(body).select(&.checked).map(&.line)
        BurlMd.questions(body).each do |question|
          last = {question.marker_line, question.items.last?.try(&.last_line) || 0}.max
          ticked = question.items.any?(&.checked?) || ticks.any? { |line| question.line <= line <= last }
          found[lines[question.line][0] || question.line] = Asked.new(question.title, lines[question.line..last], ticked)
        end
        found
      end
    end
  end
end
