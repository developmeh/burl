# The burl side of creole-diff (see run.sh beside this file).
#
# For each pattern in ARGV[0], parses the same diagram the oracle side
# draws and writes one row to ARGV[1]:
#
#   <pattern> TAB OK TAB <text>        `Number#text`, the visible text
#   <pattern> TAB NI TAB <message>     refused by name (`NotImplemented`)
#   <pattern> TAB REFUSED TAB <what>   the parser refused the diagram
#   <pattern> TAB CRASH TAB <message>  anything else raised
#
# A tab, newline or backslash in a field is written as `\t`, `\n` or `\\`,
# so one row stays one line; the oracle side escapes the same way.
require "../../src/plantuml"

def creole_escape(s : String) : String
  s.gsub('\\', "\\\\").gsub('\t', "\\t").gsub('\n', "\\n")
end

pats = ARGV[0]? || abort "usage: burl.cr <patterns> <out>"
dest = ARGV[1]? || abort "usage: burl.cr <patterns> <out>"
File.open(dest, "w") do |f|
  File.read_lines(pats).each do |p|
    d = PlantUML.parse("@startuml\nparticipant A\nparticipant B\nautonumber 7 \"#{p}\"\nA -> B : MSG\n@enduml")
    status, value = if d.renderable?
                      begin
                        {"OK", PlantUML::AutonumberFold.fold(d).values.first.text}
                      rescue e : PlantUML::AutonumberFold::NotImplemented
                        {"NI", e.message.to_s}
                      rescue e
                        {"CRASH", "#{e.class}: #{e.message}"}
                      end
                    else
                      {"REFUSED", d.unsupported.map(&.construct).join(",")}
                    end
    f.puts "#{p}\t#{status}\t#{creole_escape(value)}"
  end
end
