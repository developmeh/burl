module Burl
  module UI
    @[Part("window")]
    class App
      # What started the action now running: `key:<Key>` for a key row,
      # `menu:context` for a context-menu row, `views:x` for a view's
      # remove button. `nil` outside those three, which is how a scripted
      # step or a button reaches an action.
      #
      # It exists so a destructive action's span can say how it was
      # asked for. `burl.notes.delete` alone carries the note and its
      # parent; on 2026-12-02 two deletes Paul did not mean to make could
      # not be traced to a key or a menu (plan 285, DELETEINPUT).
      @action_input : String? = nil

      private def with_action_input(input : String, &)
        previous = @action_input
        @action_input = input
        begin
          yield
        ensure
          @action_input = previous
        end
      end

      # A `burl.ui.action` span around `block`, naming the action and its
      # input, and the parent of every `burl.notes.*` span the block
      # causes. The input is a key name or a fixed word, never anything
      # typed, so ADR-0044 §3's rule against content in a span holds.
      #
      # `armed_by` is the input that raised a question the action then
      # answered: a guarded delete names Enter as its input and the key or
      # menu row that asked as `burl.ui.armed_by` (`app_delete_guard.cr`).
      private def action_span(action : String, armed_by : String? = nil, &)
        Burl::Trace.tracer.span("burl.ui.action") do |span|
          span.attributes["burl.ui.action"] = action
          span.attributes["burl.ui.input"] = @action_input || "other"
          armed_by.try { |input| span.attributes["burl.ui.armed_by"] = input }
          Burl::Trace.with_parent(span) { yield }
        end
      end
    end
  end
end
