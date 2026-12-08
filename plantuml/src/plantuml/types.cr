require "./render/chrome_look"

# The shared vocabulary: the enums every area names, `Element` (the base
# class every line of a diagram becomes) and `Diagram`.

module PlantUML
  # What kind of column a participant is drawn as.
  #
  # The kind changes the head and foot glyph and nothing else about
  # layout: every one of these occupies a column and has a lifeline.
  enum ParticipantKind
    Participant
    Actor
    Boundary
    Control
    Entity
    Database
    Collections
    Queue

    # The keyword that declares this kind.
    #
    # ```
    # PlantUML::ParticipantKind::Database.keyword # => "database"
    # ```
    def keyword : String
      to_s.downcase
    end
  end

  # Whether an arrow's line is drawn solid or dotted.
  enum LineStyle
    Solid
    Dotted
  end

  # Which way a message travels between its two columns.
  #
  # `x` and `o` decorate an *end* without saying anything about
  # direction; `<`, `\` and `/` on the left, and `>`, `\` and `/` on the
  # right, are what set it.
  enum Direction
    LeftToRight
    RightToLeft
    Bidirectional
  end

  # The glyph drawn where an arrow meets a lifeline, at one written end
  # of it (formal-spec/03-arrows-and-messages.md, S3).
  #
  # **A circle is not a head.** `o` adds a circle and keeps the head
  # beside it -- `->o` draws both -- so `Arrow#left_circle?` and
  # `#right_circle?` say where a circle is drawn, and `Circle` here is
  # only the value of an end whose one glyph is a circle (`o->` at the
  # source). `x` is the other kind: it replaces the head at its end.
  enum Head
    None
    # `>` or `<` -- the ordinary filled arrowhead.
    Open
    # `>>` or `<<` -- the open (async) head, two stroked barbs.
    Thin
    # The top half of a filled head: `\` at the right end, `/` at the
    # left end.
    HalfTop
    # The bottom half: `/` at the right end, `\` at the left end.
    HalfBottom
    # One open (async) barb above the line: `\\` right, `//` left.
    ThinHalfTop
    # One open (async) barb below the line: `//` right, `\\` left.
    ThinHalfBottom
    # `x` -- a lost or destroyed message; replaces the head at its end.
    Cross
    # `o` at an end that has no head of its own.
    Circle
  end

  # Where a note sits relative to the columns it names.
  enum NotePosition
    # `note left` / `note right`, with no participant -- placed against
    # the previous message.
    Left
    Right
    # `note left of A` / `note right of A`.
    LeftOf
    RightOf
    # `note over A` or `note over A, B`.
    Over
    # `note top` / `note bottom`, with no participant -- placed against
    # the previous message, like `Left` and `Right`.
    Top
    Bottom
    # `note across`: every column, no participant named.
    Across
  end

  # The outline a note is drawn with: `note`, `hnote`, `rnote`.
  enum NoteShape
    Folded
    Hexagon
    Rectangle
  end

  # The kinds of `... end` block a sequence diagram can open.
  enum GroupKind
    Alt
    Opt
    Loop
    Par
    Par2
    Break
    Critical
    Group
    # `partition`: a group like the others; only its style differs (G6).
    Partition

    def keyword : String
      to_s.downcase
    end
  end

  # Anything a line of a diagram body becomes.
  #
  # Every line becomes exactly one of these, `Unsupported` included --
  # there is no path through the parser that discards a line.
  abstract class Element
    getter line_number : Int32
    getter source : String

    def initialize(@line_number, @source)
    end

    # The warning the reference implementation adds for this line, one
    # string per line of it, or nil. `Diagram#warnings` collects them.
    def warning : Array(String)?
      nil
    end
  end

  # A parsed sequence diagram.
  class Diagram
    # The name after `@startuml`, if the block gave one.
    getter name : String?
    getter title : String?
    getter header : String?
    getter footer : String?
    getter caption : String?
    getter elements : Array(Element)
    getter skinparams : Hash(String, String)
    # `hide footbox`.
    getter? footbox : Bool
    # `hide unlinked` and `hide stereotype`, as the source left them.
    getter hides : Hides
    # The last `legend`'s text, and the position words its block opener
    # wrote: nil for a word not written (drawn bottom center, 01 T82), and
    # both nil for a one-line legend, which takes no position (T83).
    getter legend : String?
    getter legend_vertical : LegendVertical?
    getter legend_horizontal : LegendHorizontal?
    # The line the last legend opened on, 1-based, as `Element#line_number`.
    getter legend_line : Int32?
    # The line each of `title`, `header`, `footer` and `caption` was last
    # set on, 1-based: what a refusal of it names.
    getter heading_lines : Hash(String, Int32)
    # The `left`, `right` or `center` the last header and the last footer
    # were written with, by key; absent for one written without (01 S24).
    getter heading_aligns : Hash(String, LegendHorizontal)
    # The keys among those four whose last value was a block with a line
    # written with spaces at either end, which the trimmed text above no
    # longer shows.
    getter heading_padded : Set(String)
    # `false` when the source never closed its `@startuml` with an
    # `@enduml`, or never opened one.
    getter? complete : Bool
    # The builtins the preprocessor called while expanding the source
    # (09 S12), by name.
    getter preprocessor_calls : Set(String)
    # Every `<style>` block a sequence diagram writes, read as one sheet
    # (plan 1354 S12c), the line each block opened on, and the lines of the
    # one-line blocks, which 1.2026.3's text art rejects.
    getter style_sheet : StyleSheet::Sheet
    getter style_lines : Array(Int32)
    getter style_one_line : Array(Int32)
    # The warnings the preprocessor added while expanding the source,
    # before any command ran (`Preproc::Context#warnings`).
    getter preprocessor_warnings : Array(Array(String))
    # What a `<style>` draws on the title, header, footer and caption, by key: set by the
    # class path before it lays its page out (formal-spec 14 S38), empty otherwise.
    property chrome_looks : Hash(String, Render::Chrome::Look) = {} of String => Render::Chrome::Look

    def initialize(@name, @title, @header, @footer, @caption, @elements,
                   @participants : Array(Participant), @skinparams,
                   @footbox, @complete, @hides = Hides.new,
                   @legend = nil, @legend_vertical = nil, @legend_horizontal = nil,
                   @legend_line = nil, @heading_lines = {} of String => Int32,
                   @heading_aligns = {} of String => LegendHorizontal,
                   @heading_padded = Set(String).new,
                   @preprocessor_calls = Set(String).new,
                   @preprocessor_warnings = [] of Array(String),
                   @style_sheet = StyleSheet::Sheet.new, @style_lines = [] of Int32, @style_one_line = [] of Int32)
    end

    # Columns in the order they are drawn: **a stable sort, by `order`,
    # of the participants in the order they were last inserted, where a
    # participant with no `order` counts as 0.**
    #
    # That is the oracle's `addWithOrder`, which inserts before the first
    # participant whose order is strictly greater. "Inserted" is first
    # mention, first declaration, or any re-declaration, which moves a
    # participant to the end of its order group and ignores the `order`
    # it gives. So `participant Big order 99` written first still draws
    # last, `order 0` keeps its place among the unordered, and a
    # negative order draws before all of them (`02-participants.md`,
    # *Column order*, transcripts 23-36).
    #
    # ```
    # d = PlantUML.parse("participant Big order 99\nZed -> Amy : x")
    # d.participants.map(&.id) # => ["Zed", "Amy", "Big"]
    # d = PlantUML.parse("Zed -> Amy : x\nparticipant Neg order -1")
    # d.participants.map(&.id) # => ["Neg", "Zed", "Amy"]
    # ```
    def participants : Array(Participant)
      @participants.each_with_index.to_a
        .sort_by! { |(p, i)| {p.order || 0, i} }
        .map(&.[0])
    end

    def participant?(id : String) : Participant?
      @participants.find { |p| p.id == id }
    end

    def messages : Array(Message)
      elements.compact_map(&.as?(Message))
    end

    def notes : Array(Note)
      elements.compact_map(&.as?(Note))
    end

    # The warnings the reference implementation adds while reading the
    # diagram (`Element#warning`), each a list of lines, each once, in
    # the order first added. A command's warning is added as the command
    # runs, so they follow the lines that raised them. They are kept in a
    # `LinkedHashSet` (`Pragma.java:51` @ a00eddaf), and a warning is
    # equal to another only when every line is, so two
    # `ParticipantPadding` lines warn once for the same value and twice
    # for two values (measured 2026-11-17 on 1.2026.10, plan 1354 M5a).
    #
    # ```
    # same = PlantUML.parse("skinparam ParticipantPadding 4\nskinparam participantpadding 4\nA -> B")
    # same.warnings.size # => 1
    # two = PlantUML.parse("skinparam ParticipantPadding 4\nskinparam participantpadding 9\nA -> B")
    # two.warnings.size # => 2
    # ```
    #
    # The preprocessor's warnings come first, whatever line raised them:
    # it runs before any command (measured 2026-11-17 on 1.2026.10, plan
    # 1354 M5b: `skinparam ParticipantPadding 4` above `!x = 1` still
    # draws the variable's warning first).
    def warnings : Array(Array(String))
      (preprocessor_warnings + elements.compact_map(&.warning)).uniq!
    end

    # Every line this shard will not draw, in source order.
    def unsupported : Array(Unsupported)
      elements.compact_map(&.as?(Unsupported))
    end

    # True when nothing in the diagram is unsupported and the block is
    # closed -- the only condition under which a renderer may draw it
    # without also telling the reader something is missing.
    def renderable? : Bool
      complete? && unsupported.empty?
    end
  end
end
