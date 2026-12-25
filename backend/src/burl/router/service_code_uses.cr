require "../serve/code_uses"
require "./wire"

module Burl
  module Router
    abstract class Hosting
      # What was done with a notebook's code. The default serves nothing.
      def code_uses(name : String) : CodeUseList
        CodeUseList.new
      end

      def clear_code_uses(name : String, seen : Array({Int64, Int32})) : Nil
      end

      def end_code_access(name : String, seen : Array({Int64, Int32})) : Nil
        raise Refused.new("#{name} is not being served, so no code of it is open")
      end
    end

    class Service
      # `code-uses`, `clear-code-uses` and `end-code-access`: what was done
      # with one notebook's code, "It was me" and End access. The last two say
      # which lines were on the screen (`Serve::CodeUses.seen_text`), and
      # answer with what is left.
      private def code_uses(name : String) : CodeUseList
        attached!(name)
        @hosting.code_uses(name)
      end

      private def clear_code_uses(name : String, seen : String) : CodeUseList
        attached!(name)
        @hosting.clear_code_uses(name, lines_seen(seen))
        @hosting.code_uses(name)
      end

      private def end_code_access(name : String, seen : String) : CodeUseList
        attached!(name)
        lines = lines_seen(seen)
        @hosting.end_code_access(name, lines)
        @hosting.code_uses(name)
      end

      private def lines_seen(text : String) : Array({Int64, Int32})
        Serve::CodeUses.seen_from(text) || raise Refused.new(%("seen" is each line's id and count, as 12:3,15:1))
      end
    end
  end
end
