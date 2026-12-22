# The same helper as `backend/spec/support/unnamed_callers.cr`, which this
# suite's build does not hold. Change both.

# The calls in `dir` that ask a host something with a credential and do not
# say which computer was identified, as "file: verb".
def unnamed_callers(dir : String) : Array(String)
  asks = /(?:\bClient\.(?:roots|titles|fork|fresh\?|sync_ack|sync_tree|send_up|send|fetch|blob\?|pair_home|person_home)|(?<![.\w])(?:pair_home|person_home))\(/
  Dir.glob(File.join(dir, "**", "*.cr")).flat_map do |path|
    text = File.read_lines(path).reject(&.lstrip.starts_with?('#')).join('\n')
    found = [] of String
    at = 0
    while call = text.match(asks, at)
      at, depth = call.end, 1
      arguments = String.build do |said|
        while depth > 0 && (char = text[at]?)
          depth += 1 if char == '('
          depth -= 1 if char == ')'
          said << char
          at += 1
        end
      end
      found << "#{path.lchop("#{dir}/")}: #{call[0].rchop('(').lchop("Client.")}" unless arguments.matches?(/identity|proved|\bmet:/)
    end
    found
  end.sort!
end
