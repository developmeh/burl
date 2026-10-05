module PlantUML
  module Txt
    class Classic
      # Text as a `Display`. A real newline -- the multi-line participant
      # form joins its lines with one -- separates lines; each line is
      # then read as `Display.getWithNewlines` reads it. A message with no
      # label still has one, empty, line: the oracle gives it the same
      # three rows as a one-line label (measured, an unlabelled `A -> B`).
      def self.display(text : String?) : Array(String)
        return [""] if text.nil? || text.empty?
        text.split('\n').flat_map { |piece| escaped_lines(piece) }
      end

      # `Display.getWithNewlines` (`klimt/creole/Display.java:259-340`):
      # `\n`, `\r` and `\l` end a line, `\t` is a tab, `\\` is one
      # backslash, and any other `\x` stays as written. Inside `[[...]]`,
      # `<math>...</math>` and `<latex>...</latex>` nothing is read.
      def self.escaped_lines(s : String) : Array(String)
        result = [] of String
        current = String::Builder.new
        raw = false
        chars = s.chars
        i = 0
        while i < chars.size
          c = chars[i]
          rest = s[i..]
          if rest.starts_with?("<math>") || rest.starts_with?("<latex>") || rest.starts_with?("[[")
            raw = true
          elsif rest.starts_with?("</math>") || rest.starts_with?("</latex>") || rest.starts_with?("]]")
            raw = false
          end
          if !raw && c == '\\' && i < chars.size - 1
            c2 = chars[i + 1]
            i += 1
            case c2
            when 'n', 'r', 'l'
              result << current.to_s
              current = String::Builder.new
            when 't'  then current << '\t'
            when '\\' then current << '\\'
            else           current << c << c2
            end
          else
            current << c
          end
          i += 1
        end
        result << current.to_s
        result
      end
    end
  end
end
