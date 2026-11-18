module PlantUML::State
  class Parser < PlantUML::Parser
    # The jar's two style commands (`CommandStyleMultilinesCSS`,
    # `CommandStyleSingleLineCSS`, read at a00eddaf). A block runs from a
    # line that is `<style>` alone to the next line that is `<style>` or
    # `</style>`, its lines trimmed and those starting with `'` dropped. A
    # one-line block is read only when its text is the characters the
    # jar's pattern allows. Every block is read into the one sheet, in
    # order.
    STYLE_END      = /\A<\/?style>\z/i
    STYLE_ONE_LINE = /\A<style>([-#.\w \t\x{00A0};:{}]+)<\/style>\z/i

    private def style_block(text, raw, number, lines, index) : Int32
      body = if text =~ /\A<style>\z/i
               closer = (index...lines.size).find { |i| STYLE_END.matches?(lines[i].strip) }
               unless closer
                 gap(number, raw, "an unterminated <style> block")
                 return index
               end
               got = lines[index...closer].map(&.strip).reject(&.starts_with?('\''))
               index = closer + 1
               got
             elsif m = STYLE_ONE_LINE.match(text)
               [m[1]]
             else
               gap(number, raw, "a <style> line the jar does not read as a style block")
               return index
             end
      begin
        @style.read(body)
      rescue e : StyleSheet::Error
        gap(number + 1 + e.line, raw, "an error in a <style> block (#{e.message})")
      end
      index
    end
  end
end
