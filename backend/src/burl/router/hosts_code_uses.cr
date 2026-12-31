module Burl
  module Router
    # What was done with a router notebook's code, for the window's page of
    # that notebook (Paul, REVIEW 3026 item 4): reading it, "It was me" and
    # End access. All three are about the one notebook they name.
    class Hosts < Hosting
      def code_uses(name : String) : CodeUseList
        uses = @code_uses[name]?.try(&.[1]) || return CodeUseList.new
        view = uses.view
        access = @entries[name]?.try(&.host.code_access_open) || Serve::CodeUses::Access.new(sending: uses.sending)
        rows = view.lines.map { |line| CodeUseRow.new(line.id, line.kind.to_s.underscore, line.address, line.count, line.at.to_unix) }
        CodeUseList.new(rows, view.more, view.more_moved, access.showing, access.browsers, access.links, access.sending, access.requests)
      end

      def clear_code_uses(name : String, seen : Array({Int64, Int32})) : Nil
        @code_uses[name]?.try(&.[1].clear!(seen))
      end

      def end_code_access(name : String, seen : Array({Int64, Int32})) : Nil
        @entries[name]?.try(&.host.end_code_access!)
        # And what a host of it that was stopped still answers.
        @code_uses[name]?.try(&.[1].end_answering!)
        clear_code_uses(name, seen)
      end

      private def uses_kept(notebook : Notebook) : Serve::CodeUses
        held = @code_uses[notebook.name]?
        return held[1] if held && held[0] == notebook.path
        Serve::CodeUses.new.tap { |uses| @code_uses[notebook.name] = {notebook.path, uses} }
      end
    end
  end
end
