require "burl-backend/burl/tasks"

module Burl
  module UI
    # Accel+] and Accel+[ (plan 1501, NEXTACTION): the next or previous
    # thing in the open note that is waiting on somebody. It is
    # raylib-free and `App`-free, so `next_action_spec.cr` specs it
    # directly. `app_next_action.cr` moves the caret.
    #
    # An item is what `Tasks.of_body` counts as open: an unticked
    # markdown checkbox, an open todo.txt line, or an unanswered question.
    # A question's option lines are not items, because `Tasks` folds them
    # into their question. Using `Tasks` keeps this key from disagreeing
    # with the bell, the CONTEXT column and `burl_task_list` about what
    # "open" means.
    module NextAction
      # Where to go: the body line (0-based) and whether the search had
      # to wrap past the end of the note (or past its start, going back).
      record Target, line : Int32, wrapped : Bool

      # The open items as {line, words}, in line order: the words are the
      # task's or the question's own (`Task#text`). Empty for a format
      # that holds no tasks.
      def self.items(body : String, format : String?) : Array({Int32, String})
        return [] of {Int32, String} unless format && Tasks.reads?(format)
        Tasks.of_body(0_i64, "", body, format, done: false)
          .map { |task| {task.line, task.text} }.uniq!(&.[0]).sort_by!(&.[0])
      end

      # The body lines of the open items, in order.
      def self.lines(body : String, format : String?) : Array(Int32)
        items(body, format).map(&.[0])
      end

      # The first item after line `from`, or the last one before it when
      # `forward` is false. The search cycles: past the last item it wraps
      # to the first, and the other way going back. `from` may be -1 to
      # mean "above the first line", so an item on line 0 is found going
      # forward. Nil when the note has no open item at all.
      def self.step(items : Array(Int32), from : Int32, forward : Bool) : Target?
        return nil if items.empty?
        if forward
          if line = items.find(&.>(from))
            Target.new(line, false)
          else
            Target.new(items.first, true)
          end
        else
          if line = items.reverse_each.find(&.<(from))
            Target.new(line, false)
          else
            Target.new(items.last, true)
          end
        end
      end

      # What the footer says after a step the view can show, or nil when
      # the step needs no words. A step the view cannot show is named
      # instead, with the wrap as its prefix (`App#announce_unseen_target`,
      # burl-coordinator's ruling, 2026-11-18).
      def self.message(target : Target?, forward : Bool) : String?
        return NONE if target.nil?
        return nil unless target.wrapped
        forward ? WRAPPED_FORWARD : WRAPPED_BACK
      end

      NONE            = "No open questions or tasks in this note"
      WRAPPED_FORWARD = "wrapped to the first open item"
      WRAPPED_BACK    = "wrapped to the last open item"
    end
  end
end
