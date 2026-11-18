require "./plantuml/version"
require "./plantuml/style_sheet"
require "./plantuml/types"
require "./plantuml/preproc"
require "./plantuml/unsupported"
require "./plantuml/participants"
require "./plantuml/arrows"
require "./plantuml/lifelines"
require "./plantuml/groups_notes"
require "./plantuml/autonumber"
require "./plantuml/skinparam"
require "./plantuml/frame"
require "./plantuml/parser"
require "./plantuml/folds/*"
require "./plantuml/txt/*"

# A parser for the **sequence-diagram** dialect of PlantUML.
#
# PlantUML has no specification. It is defined by one implementation,
# and the rules this shard follows were read off that implementation
# rather than out of a document -- see `CONFORMANCE.md`, which names the
# oracle version every claim was checked against and the spec example
# that proves each one.
#
# The parse is total: every line of a diagram becomes an element, and a
# line this shard does not understand becomes an `Unsupported` element
# naming the construct rather than disappearing. That is the whole point
# of the design. A subset renderer that silently drops what it cannot
# draw produces a picture that is wrong in a way nobody can see, and the
# only defence is that dropping is impossible to express.
#
# ```
# diagram = PlantUML.parse("@startuml\nAlice -> Bob : hello\n@enduml")
# diagram.participants.map(&.name) # => ["Alice", "Bob"]
# diagram.messages.size            # => 1
# diagram.messages.first.label     # => "hello"
# diagram.complete?                # => true
# ```
module PlantUML
  # Parse one diagram.
  #
  # A `@startuml`/`@enduml` frame is optional: a bare body parses too,
  # which is what a markdown fence in a burl note holds. A second
  # `@startuml` in the same source is recorded as `Unsupported` rather
  # than parsed, because one fence is one picture.
  #
  # ```
  # d = PlantUML.parse("Alice -> Bob : hi")
  # d.participants.size # => 2
  # d.complete?         # => true
  # ```
  def self.parse(source : String) : Diagram
    Parser.new(source).parse
  end

  # A source's lines as the oracle reads them: `\r\n`, `\r` and `\n` each
  # end a line (`BufferedReader.readLine`), and a terminator at the very
  # end opens no empty last line. Crystal's `String#lines` ends a line at
  # `\n` only, so a lone CR would stay inside one. Measured 2026-11-07 on
  # 1.2026.8 and 1.2026.3, pipe and file mode alike: `A -> B : x<CR>A ->
  # B : y` draws two messages, `A -> B : x<CR>y` is refused at the line
  # `y` starts, and a file separated by CR alone draws (09 T160).
  def self.source_lines(text : String) : Array(String)
    lines = text.split(/\r\n|\r|\n/)
    lines.pop if lines.last? == ""
    lines
  end
end
