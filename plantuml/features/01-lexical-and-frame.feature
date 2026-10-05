# Area 01 of ../formal-spec/: the frame, comments, line joining, case,
# whitespace, the diagram-type dispatch, newpage, and
# title/header/footer/caption/legend.
#
# Every transcript number (Tnn) is in ../formal-spec/01-lexical-and-frame.md,
# measured under PlantUML 1.2026.3 / 208af3a. Every Dnn is a row of that
# document's "Where burl differs".
#
# Numbering: "message <n>" counts messages only; "element <n>" and
# "line <n>" count as PlantUML.parse does -- elements in stream order,
# lines as 1-based source lines.
#
# A @differs scenario asserts a departure from the oracle that is
# deliberate; its "# deliberate:" comment says why. A @defect scenario
# pins a departure nobody chose and that is not fixed yet; its
# "# DEFECT:" comment says why not. Both run against the parser as it
# stands, so a change to either is seen, and the paired @oracle scenario
# states what the oracle does.

Feature: The lexical layer and the frame of a PlantUML sequence diagram

  # ---------------------------------------------------------------- the frame

  # CONFORMANCE.md: "parses a bare body with no @startuml frame at all"
  @parser
  Scenario: A bare body with no frame parses and is renderable
    Given the diagram:
      """
      Alice -> Bob : hi
      """
    When it is parsed
    Then it is renderable
    And there are 1 messages

  # T2
  @oracle
  Scenario: Pipe mode draws a bare body as if it were framed
    Given the diagram:
      """
      Alice -> Bob : hi
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob

  # T3
  @oracle
  Scenario: File mode finds no diagram in a bare body
    Given the diagram:
      """
      Alice -> Bob : hi
      """
    When it is run through the oracle in file mode
    Then the oracle exits 100
    And the oracle writes 0 files
    And the oracle's output contains "No diagram found"

  # CONFORMANCE.md: "reads the name a @startuml line carries"
  @parser
  Scenario: The text after @startuml is the diagram's name
    Given the diagram:
      """
      @startuml my-diagram
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is named "my-diagram"
    And it is renderable

  # T4
  @oracle
  Scenario: The name after @startuml names the output file in file mode
    Given the diagram:
      """
      @startuml my-diagram
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle in file mode
    Then the oracle exits 0
    And the oracle writes a file named "my-diagram.utxt"

  # CONFORMANCE.md: "is incomplete when @startuml is never closed"
  # Agrees with file mode (T6), not with pipe mode (T5); open question Q2.
  @parser
  Scenario: A @startuml that is never closed is not renderable
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      """
    When it is parsed
    Then it is not renderable

  # T5
  @oracle
  Scenario: Pipe mode closes an unclosed @startuml and draws it
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob

  # T6
  @oracle
  Scenario: File mode draws nothing for an unclosed @startuml
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      """
    When it is run through the oracle in file mode
    Then the oracle exits 100
    And the oracle writes 0 files

  # CONFORMANCE.md: "refuses a second @startuml in one source".
  # deliberate: one fence is one picture (09-errors-and-refusal.md, D4).
  @differs
  Scenario: A second diagram in one source is refused
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @enduml
      @startuml
      Carol -> Dave : two
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "a second @startuml in one source"
    And it is not renderable

  # T7
  @oracle
  Scenario: Pipe mode draws every diagram in the source, one after another
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @enduml
      @startuml
      Carol -> Dave : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Alice"
    And the oracle's output contains "Carol"

  # T8
  @oracle
  Scenario: File mode writes one file per diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @enduml
      @startuml
      Carol -> Dave : two
      @enduml
      """
    When it is run through the oracle in file mode
    Then the oracle exits 0
    And the oracle writes 2 files

  # D19.
  # deliberate: the same rule as a second diagram -- one fence is one
  # picture, and a restart that silently discards the lines before it
  # would break "no line is ever discarded".
  @differs
  Scenario: A @startuml inside an open diagram is refused
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @startuml
      Carol -> Dave : two
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "a second @startuml in one source"

  # T9
  @oracle
  Scenario: A second @startuml restarts the diagram and discards what came before
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @startuml
      Carol -> Dave : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Carol, Dave
    And the oracle's output does not contain "Alice"

  # D1, fixed in part: the line is no longer read into the diagram.
  # deliberate: it is refused rather than ignored, because no line is
  # silently discarded (09-errors-and-refusal.md, D5 and R1; ignoring it
  # as the oracle does is that document's open question Q8).
  @differs
  Scenario: A line before @startuml is refused, not read into the diagram
    Given the diagram:
      """
      Zed -> Yan : before
      @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 1 is unsupported as "Zed"
    And there are 2 participants
    And there are 1 messages
    And it is not renderable

  # T10
  @oracle
  Scenario: A line before @startuml is ignored
    Given the diagram:
      """
      Zed -> Yan : before
      @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob
    And the oracle's output does not contain "Zed"

  # D1, fixed in part, as above.
  # deliberate: refused rather than ignored (09-errors-and-refusal.md,
  # D5 and R1; Q8 is open).
  @differs
  Scenario: A line after @enduml is refused, not read into the diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      Zed -> Yan : after
      """
    When it is parsed
    Then line 4 is unsupported as "Zed"
    And there are 2 participants

  # T11
  @oracle
  Scenario: A line after @enduml is ignored
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      Zed -> Yan : after
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob
    And the oracle's output does not contain "Zed"

  # D2, fixed in part: any @end closes, and nothing after it is read into
  # the diagram.
  # deliberate: the line after it is refused rather than ignored, as for
  # D1 (09-errors-and-refusal.md, D5 and R1; Q8 is open).
  @differs
  Scenario: Parsing stops at a mismatched @end directive
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @endmindmap
      Carol -> Dave : after
      """
    When it is parsed
    Then there are 1 messages
    And there are 2 participants
    And line 4 is unsupported as "Carol"

  # T12
  @oracle
  Scenario: Any @end directive closes a @startuml diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @endmindmap
      Carol -> Dave : after
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob
    And the oracle's output does not contain "Carol"

  # Agrees with T13 in outcome: neither draws it.
  @parser
  Scenario: An upper-case @STARTUML is not a start directive
    Given the diagram:
      """
      @STARTUML
      Alice -> Bob : hi
      @ENDUML
      """
    When it is parsed
    Then line 1 is unsupported as "@STARTUML"
    And it is not renderable

  # T13 -- line 2, because pipe mode wrapped the unmarked input
  @oracle
  Scenario: The oracle rejects an upper-case @STARTUML as a syntax error
    Given the diagram:
      """
      @STARTUML
      Alice -> Bob : hi
      @ENDUML
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  @parser
  Scenario: Leading whitespace before @startuml and @enduml is allowed
    Given the diagram:
      """
         @startuml
      Alice -> Bob : hi
         @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 1 messages

  # T14
  @oracle
  Scenario: The oracle accepts indented @startuml and @enduml
    Given the diagram:
      """
         @startuml
      Alice -> Bob : hi
         @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob

  # D3, fixed.
  @parser
  Scenario: A backslash start directive is recognised
    Given the diagram:
      """
      \startuml
      Alice -> Bob : hi
      \enduml
      """
    When it is parsed
    Then there are 1 messages
    And it is renderable

  # T15
  @oracle
  Scenario: The oracle accepts \startuml and \enduml
    Given the diagram:
      """
      \startuml
      Alice -> Bob : hi
      \enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob

  # ---------------------------------------------------------------- dispatch

  # CONFORMANCE.md: "refuses a diagram type that is not a sequence diagram"
  @parser
  Scenario: Another diagram type is refused by its start directive
    Given the diagram:
      """
      @startmindmap
      * root
      ** child
      @endmindmap
      """
    When it is parsed
    Then line 1 is unsupported as "@startmindmap"
    And it is not renderable

  # T16
  @oracle
  Scenario: The oracle draws another diagram type with its own factory
    Given the diagram:
      """
      @startmindmap
      * root
      ** child
      @endmindmap
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "root"

  # T17
  @oracle
  Scenario: An unknown type word is refused by the oracle
    Given the diagram:
      """
      @startfoo
      Alice -> Bob : hi
      @endfoo
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Diagram not supported by this release of PlantUML"

  # T18, row t01
  @oracle
  Scenario: A @startuml body with a message is a sequence diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is syntax-checked by the oracle
    Then the oracle exits 0
    And the oracle's output contains "SEQUENCE"

  # T18, row t65; T19
  @oracle
  Scenario: A @startuml body the sequence grammar rejects is dispatched to another type
    Given the diagram:
      """
      @startuml
      class Foo
      @enduml
      """
    When it is syntax-checked by the oracle
    Then the oracle's output contains "CLASS"

  # CONFORMANCE.md "Where this shard differs": a rejected line stays one
  # Unsupported element.
  # deliberate: burl reads sequence diagrams only; a line of another
  # type is refused by name rather than re-read as that type.
  @differs
  Scenario: A line of another diagram type is one unsupported element, not a reclassification
    Given the diagram:
      """
      @startuml
      class Foo
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "class"
    And it is not renderable

  # T18, row t67; T20
  @oracle
  Scenario: A body with no participants is not a sequence diagram
    Given the diagram:
      """
      @startuml
      title Only
      @enduml
      """
    When it is syntax-checked by the oracle
    Then the oracle's output contains "CLASS"

  # D4, fixed: an empty diagram is refused, named "empty diagram", on its
  # @startuml line (09's Q7, ruled the oracle's way).
  @parser
  Scenario: A body with a title and no participants is refused as empty
    Given the diagram:
      """
      @startuml
      title Only
      @enduml
      """
    When it is parsed
    Then the diagram is titled "Only"
    And there are 0 participants
    And line 1 is unsupported as "empty diagram"
    And it is not renderable

  # T18, row t64; T21
  @oracle
  Scenario: A line starting with the word Title is a title, and the diagram is then not a sequence diagram
    Given the diagram:
      """
      @startuml
      Title -> Bob : hi
      @enduml
      """
    When it is syntax-checked by the oracle
    Then the oracle's output contains "CLASS"

  # D4, fixed. The title reading agrees with the oracle (G19 comes
  # first), and the diagram it leaves has no participants.
  @parser
  Scenario: A line starting with the word Title is read as a title
    Given the diagram:
      """
      @startuml
      Title -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "-> Bob : hi"
    And there are 0 participants
    And it is refused naming "empty diagram"
    And it is not renderable

  # T22
  @oracle
  Scenario: An empty frame draws the welcome screen and exits 0
    Given the diagram:
      """
      @startuml
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Welcome to PlantUML!"

  # D4, fixed.
  @parser
  Scenario: An empty frame is refused as an empty diagram
    Given the diagram:
      """
      @startuml
      @enduml
      """
    When it is parsed
    Then line 1 is unsupported as "empty diagram"
    And it is not renderable

  # T23
  @oracle
  Scenario: A frame holding only a blank line is an empty-description error
    Given the diagram:
      """
      @startuml

      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Empty description"

  # T24
  @oracle
  Scenario: A frame holding only a comment draws the welcome screen
    Given the diagram:
      """
      @startuml
      ' only a comment
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Welcome to PlantUML!"

  # ---------------------------------------------------------------- comments

  # CONFORMANCE.md: "drops a ' line comment and a /' block '/ comment"
  @parser
  Scenario: A line comment is dropped, indented or not
    Given the diagram:
      """
      @startuml
      ' a line comment
          ' an indented comment
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then element 1 is a Message
    And there are 1 messages
    And it is renderable

  # T25
  @oracle
  Scenario: The oracle drops line comments, indented or not
    Given the diagram:
      """
      @startuml
      ' a line comment
          ' an indented comment
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob

  # CONFORMANCE.md: "drops a ' line comment and a /' block '/ comment"
  # (the trailing-quote half)
  @parser
  Scenario: A quote inside a label is text
    Given the diagram:
      """
      @startuml
      Alice -> Bob : don't ' stop
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "don't ' stop"

  # T26
  @oracle
  Scenario: The oracle draws a quote inside a label
    Given the diagram:
      """
      @startuml
      Alice -> Bob : don't ' stop
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "don't ' stop"

  @parser
  Scenario: A trailing quote is text while a leading quote comments out the whole line
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one ' two
      ' Carol -> Dave : x
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And message 1 is labelled "one ' two"
    And there are 2 participants

  # T27
  @oracle
  Scenario: The oracle keeps a trailing quote and drops a commented-out message
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one ' two
      ' Carol -> Dave : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "one ' two"
    And the oracle's output does not contain "Carol"

  @parser
  Scenario: A multi-line block comment is dropped with everything inside it
    Given the diagram:
      """
      @startuml
      /' a block
      Alice -> Bob : hidden
      comment '/
      Alice -> Bob : shown
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And message 1 is labelled "shown"

  # T28
  @oracle
  Scenario: The oracle drops a multi-line block comment
    Given the diagram:
      """
      @startuml
      /' a block
      Alice -> Bob : hidden
      comment '/
      Alice -> Bob : shown
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "shown"
    And the oracle's output does not contain "hidden"

  # T29
  @parser
  Scenario: A one-line block comment is dropped
    Given the diagram:
      """
      @startuml
      /' one line block '/
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then element 1 is a Message
    And there are 1 messages

  # D5, fixed.
  @parser
  Scenario: A leading inline block comment is removed and the rest of its line kept
    Given the diagram:
      """
      @startuml
      /' lead '/ Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And message 1 is labelled "hi"
    And it is renderable

  # T30
  @oracle
  Scenario: The oracle keeps the text after a leading inline block comment
    Given the diagram:
      """
      @startuml
      /' lead '/ Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob
    And the oracle's output contains "hi"

  # D6, fixed.
  @parser
  Scenario: A trailing inline block comment is removed from the label
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi /' tail '/
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "hi"

  # T31
  @oracle
  Scenario: The oracle removes a trailing inline block comment
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi /' tail '/
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output does not contain "tail"

  @parser
  Scenario: A block comment in the middle of a line is text
    Given the diagram:
      """
      @startuml
      Alice -> Bob : a /' mid '/ b
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "a /' mid '/ b"

  # T32
  @oracle
  Scenario: The oracle draws a mid-line block comment verbatim
    Given the diagram:
      """
      @startuml
      Alice -> Bob : a /' mid '/ b
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "a /' mid '/ b"

  # D7, fixed: the comment runs on and eats @enduml, as in T33.
  @parser
  Scenario: A close marker followed by text does not end a block comment
    Given the diagram:
      """
      @startuml
      /' open
      '/ Carol -> Dave : after close
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then there are 0 messages
    And it is not renderable

  # T33
  @oracle
  Scenario: A close marker that does not end its line does not close the comment
    Given the diagram:
      """
      @startuml
      /' open
      '/ Carol -> Dave : after close
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Empty description"

  # T34
  @parser
  Scenario: A close marker at the end of a line with text before it ends the comment
    Given the diagram:
      """
      @startuml
      /' open
      close '/
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And message 1 is labelled "hi"

  # Agrees with T35 in outcome: neither draws a diagram.
  @parser
  Scenario: An unclosed block comment makes the diagram not renderable
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      /' never closed
      Carol -> Dave : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T35
  @oracle
  Scenario: An unclosed block comment eats @enduml, leaving the welcome screen
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      /' never closed
      Carol -> Dave : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Welcome to PlantUML!"

  # D20, fixed: the oracle frames the block before the comment eats
  # @enduml, so the frame is closed and what came before the comment is
  # drawn (T78). With one body line left it is refused as an empty
  # diagram, the welcome screen's case (T35); with none, T33's.
  @parser
  Scenario: An unclosed block comment after two messages leaves them drawn
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      Carol -> Dave : x
      /' never closed
      Eve -> Fay : y
      @enduml
      """
    When it is parsed
    Then there are 2 messages
    And there are 4 participants
    And it is renderable

  # T78
  @oracle
  Scenario: The oracle draws what comes before an unclosed block comment
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      Carol -> Dave : x
      /' never closed
      Eve -> Fay : y
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob, Carol, Dave
    And the oracle's output does not contain "Eve"

  # ---------------------------------------------------------------- joining

  # D8, fixed.
  @parser
  Scenario: A trailing backslash joins the next line in the parser
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one \
      two
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And message 1 is labelled "one two"
    And it is renderable

  # T36
  @oracle
  Scenario: A trailing backslash joins the next line with nothing between
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one \
      two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "one two"

  # D8, fixed.
  @parser
  Scenario: A message split after its arrow is joined into one message
    Given the diagram:
      """
      @startuml
      Alice -> \
      Bob : hi
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And message 1 goes from "Alice" to "Bob"
    And message 1 is labelled "hi"
    And it is renderable

  # T37
  @oracle
  Scenario: Line joining works in the middle of a message
    Given the diagram:
      """
      @startuml
      Alice -> \
      Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob

  @parser
  Scenario: A line ending in an even run of backslashes stands alone
    Given the diagram:
      """
      @startuml
      Alice -> Bob : ends in two \\\\
      Carol -> Dave : next
      @enduml
      """
    When it is parsed
    Then there are 2 messages

  # T38
  @oracle
  Scenario: The oracle does not join a line ending in an even run of backslashes
    Given the diagram:
      """
      @startuml
      Alice -> Bob : ends in two \\\\
      Carol -> Dave : next
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob, Carol, Dave

  # T39
  @oracle
  Scenario: A comment line between the halves of a joined line is skipped
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one \
      ' a comment between
      two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "one two"

  # ---------------------------------------------------------------- whitespace and case

  # T40
  @parser
  Scenario: Blank and whitespace-only lines are ignored
    Given the diagram:
      """
      @startuml


      Alice -> Bob : hi


      @enduml
      """
    When it is parsed
    Then element 1 is a Message
    And there are 1 messages
    And it is renderable

  # T41 (the transcript also has leading and trailing tabs)
  @parser
  Scenario: Leading and trailing whitespace on a line changes nothing
    Given the diagram:
      """
      @startuml
          Alice -> Bob : hi
              Bob -> Alice : back
      @enduml
      """
    When it is parsed
    Then there are 2 messages
    And message 1 is labelled "hi"
    And message 2 is labelled "back"

  # T41
  @oracle
  Scenario: The oracle ignores leading and trailing whitespace
    Given the diagram:
      """
      @startuml
          Alice -> Bob : hi
              Bob -> Alice : back
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "back"

  # T42 -- the separator after "title" is U+00A0
  @parser
  Scenario: A non-breaking space separates a keyword from its text
    Given the diagram:
      """
      @startuml
      title NbspTitle
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "NbspTitle"

  # T42
  @oracle
  Scenario: The oracle accepts a non-breaking space as a separator
    Given the diagram:
      """
      @startuml
      title NbspTitle
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output contains "NbspTitle"

  # CONFORMANCE.md "Where this shard differs": case of a keyword. T60.
  @parser
  Scenario: The title keyword is case-insensitive
    Given the diagram:
      """
      @startuml
      TITLE Upper
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "Upper"

  # T60
  @oracle
  Scenario: The oracle reads TITLE as title
    Given the diagram:
      """
      @startuml
      TITLE Upper
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "Upper"

  # T75 minus the legend, which burl refused when this was written (it is read now: see the legend section)
  @parser
  Scenario: The header, footer and caption keywords are case-insensitive
    Given the diagram:
      """
      @startuml
      HEADER Up
      Footer Mixed
      CAPTION Cap
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's header is "Up"
    And the diagram's footer is "Mixed"
    And the diagram's caption is "Cap"

  # T75
  @oracle
  Scenario: The oracle reads header, footer, caption and legend in any case
    Given the diagram:
      """
      @startuml
      HEADER Up
      Footer Mixed
      CAPTION Cap
      LEGEND
      Leg
      END LEGEND
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output contains "Up"
    And the oracle's output contains "Mixed"
    And the oracle's output contains "Cap"
    And the oracle's output contains "Leg"

  # ---------------------------------------------------------------- newpage

  # D9, read since Paul's 2026-10-04 ruling "Read it now" (it was
  # refused as NotImplemented). Drawing it as separate pages is the
  # renderer's (plan 193, slice 5's AC).
  @parser
  Scenario: newpage is read as a page break and the diagram stays renderable
    Given the diagram:
      """
      @startuml
      Alice -> Bob : page one
      newpage
      Carol -> Dave : page two
      @enduml
      """
    When it is parsed
    Then element 2 is a Newpage
    And the newpage at element 2 has no title
    And there are 2 messages
    And it is renderable

  # T44: the title is read and kept, though 1.2026.3 does not draw it
  @parser
  Scenario: newpage keeps the title written after it
    Given the diagram:
      """
      @startuml
      Alice -> Bob : page one
      newpage Second Page
      Alice -> Bob : page two
      @enduml
      """
    When it is parsed
    Then element 2 is a Newpage
    And the newpage at element 2 is titled "Second Page"

  # T43
  @oracle
  Scenario: The utxt backend draws a newpage as a rule across every lifeline
    Given the diagram:
      """
      @startuml
      Alice -> Bob : page one
      newpage
      Carol -> Dave : page two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob, Carol, Dave
    And the oracle's output contains "═"

  # T43
  @oracle
  Scenario: File mode writes one file per page
    Given the diagram:
      """
      @startuml
      Alice -> Bob : page one
      newpage
      Carol -> Dave : page two
      @enduml
      """
    When it is run through the oracle in file mode
    Then the oracle exits 0
    And the oracle writes 2 files

  # T43
  @oracle
  Scenario: Pipe-mode svg emits only the first page
    Given the diagram:
      """
      @startuml
      Alice -> Bob : page one
      newpage
      Carol -> Dave : page two
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "page one"
    And the oracle's output does not contain "page two"

  # T44; open question Q1
  @oracle
  Scenario: A newpage title is not drawn by 1.2026.3
    Given the diagram:
      """
      @startuml
      Alice -> Bob : page one
      newpage Second Page
      Alice -> Bob : page two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output does not contain "Second Page"

  # D9: read as the construct it is, newpage.
  @parser
  Scenario: @newpage is read as a newpage
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @newpage
      Alice -> Bob : two
      @enduml
      """
    When it is parsed
    Then element 2 is a Newpage
    And it is renderable

  # T46
  @oracle
  Scenario: @newpage is newpage
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @newpage
      Alice -> Bob : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "═"

  # T47
  @oracle
  Scenario: NEWPAGE in upper case is newpage
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      NEWPAGE
      Alice -> Bob : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "═"

  # D9, fixed.
  @parser
  Scenario: ignore newpage is refused
    Given the diagram:
      """
      @startuml
      ignore newpage
      Alice -> Bob : one
      newpage
      Alice -> Bob : two
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "ignore newpage"
    And element 3 is a Newpage

  # T45
  @oracle
  Scenario: ignore newpage makes every later newpage a no-op
    Given the diagram:
      """
      @startuml
      ignore newpage
      Alice -> Bob : one
      newpage
      Alice -> Bob : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output does not contain "═"

  # D9, fixed.
  @parser
  Scenario: autonewpage is refused
    Given the diagram:
      """
      @startuml
      autonewpage 1
      Alice -> Bob : one
      Alice -> Bob : two
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "autonewpage"

  # T48
  @oracle
  Scenario: autonewpage parses and does nothing
    Given the diagram:
      """
      @startuml
      autonewpage 1
      Alice -> Bob : one
      Alice -> Bob : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output does not contain "═"

  # ---------------------------------------------------------------- title

  # CONFORMANCE.md: "reads title, header, footer and caption". T49 minus
  # the one-line legend (D17), which is read now: see the legend section.
  @parser
  Scenario: title, header, footer and caption each take the rest of their line
    Given the diagram:
      """
      @startuml
      title Hello
      header Head
      footer Foot
      caption Cap
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "Hello"
    And the diagram's header is "Head"
    And the diagram's footer is "Foot"
    And the diagram's caption is "Cap"
    And it is renderable

  # T49
  @oracle
  Scenario: The utxt backend draws the title and nothing else of the five
    Given the diagram:
      """
      @startuml
      title Hello
      header Head
      footer Foot
      caption Cap
      legend Leg
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Hello"
    And the oracle's output does not contain "Head"
    And the oracle's output does not contain "Foot"

  # T49
  @oracle
  Scenario: The svg backend draws all five
    Given the diagram:
      """
      @startuml
      title Hello
      header Head
      footer Foot
      caption Cap
      legend Leg
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output matches transcript 49 of 01-lexical-and-frame.md

  # D10, fixed.
  @parser
  Scenario: The parser reads a colon after title as a separator
    Given the diagram:
      """
      @startuml
      title: Colon Title
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "Colon Title"

  # T50
  @oracle
  Scenario: A colon after title is a separator
    Given the diagram:
      """
      @startuml
      title: Colon Title
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "Colon Title"
    And the oracle's output does not contain ": Colon Title"

  # D11, fixed.
  @parser
  Scenario: The parser strips the quotes from a quoted title
    Given the diagram:
      """
      @startuml
      title "Quoted Title"
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "Quoted Title"

  # T51
  @oracle
  Scenario: A quoted title loses its quotes
    Given the diagram:
      """
      @startuml
      title "Quoted Title"
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output matches transcript 51 of 01-lexical-and-frame.md

  # CONFORMANCE.md: "reads a multi-line title terminated by end title". T52.
  @parser
  Scenario: A bare title line opens a block that end title closes
    Given the diagram:
      """
      @startuml
      title
        First line
        Second line
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's title reads:
      """
      First line
      Second line
      """
    And there are 1 messages

  # T52
  @oracle
  Scenario: The oracle draws a block title line by line
    Given the diagram:
      """
      @startuml
      title
        First line
        Second line
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "First line"
    And the oracle's output contains "Second line"

  # T53
  @parser
  Scenario: endtitle closes a title block
    Given the diagram:
      """
      @startuml
      title
      One
      endtitle
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "One"
    And there are 1 messages

  # T54
  @parser
  Scenario: END TITLE in upper case closes a title block
    Given the diagram:
      """
      @startuml
      title
      One
      END TITLE
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "One"

  # D12, fixed: the block never closes, and the title line is refused, as
  # T55 reports it.
  @parser
  Scenario: The parser does not close a title block at end and two spaces
    Given the diagram:
      """
      @startuml
      title
      One
      end  title
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "title"
    And there are 1 messages
    And it is not renderable

  # T55
  @oracle
  Scenario: Two spaces between end and title are not a terminator
    Given the diagram:
      """
      @startuml
      title
      One
      end  title
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # D18, fixed: the outcome agreed with T56 already; now the title line is
  # refused and the lines after it are read, instead of the title
  # swallowing them and @enduml.
  @parser
  Scenario: An unclosed title block makes the diagram not renderable
    Given the diagram:
      """
      @startuml
      title
      One
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "title"
    And there are 1 messages
    And it is not renderable

  # T56
  @oracle
  Scenario: An unclosed title block is a syntax error on the title line
    Given the diagram:
      """
      @startuml
      title
      One
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # D13, fixed: refused on its opening line, as the oracle rejects it.
  @parser
  Scenario: An empty title block is refused
    Given the diagram:
      """
      @startuml
      title
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "title"
    And there are 1 messages
    And it is not renderable

  # T57
  @oracle
  Scenario: An empty title block is an error
    Given the diagram:
      """
      @startuml
      title
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "No title defined"

  # D14, fixed.
  @parser
  Scenario: The parser refuses a title with no letter or digit
    Given the diagram:
      """
      @startuml
      title ---
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "title"
    And it is not renderable

  # T58
  @oracle
  Scenario: A title with no letter, digit, underscore or dot is a syntax error
    Given the diagram:
      """
      @startuml
      title ---
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # T77
  @parser
  Scenario: A title of dots is accepted
    Given the diagram:
      """
      @startuml
      title ...
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "..."

  # T77
  @oracle
  Scenario: The oracle accepts a title of dots
    Given the diagram:
      """
      @startuml
      title ...
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output contains "..."

  # T59
  @parser
  Scenario: The last title wins
    Given the diagram:
      """
      @startuml
      title First
      title Second
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "Second"

  # T59
  @oracle
  Scenario: The oracle draws only the last title
    Given the diagram:
      """
      @startuml
      title First
      title Second
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "Second"
    And the oracle's output does not contain "First"

  # T61
  @parser
  Scenario: A title may come after the messages
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      title Late
      @enduml
      """
    When it is parsed
    Then the diagram is titled "Late"
    And there are 1 messages

  # T62: the parser keeps \n verbatim; the renderer must break the line there.
  @parser
  Scenario: A backslash-n in a title is kept verbatim by the parser
    Given the diagram:
      """
      @startuml
      title A \n B
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "A \n B"

  # T62
  @oracle
  Scenario: The oracle breaks a title at backslash-n
    Given the diagram:
      """
      @startuml
      title A \n B
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output matches transcript 62 of 01-lexical-and-frame.md

  # T63
  @parser
  Scenario: Indentation inside a title block is not part of the title
    Given the diagram:
      """
      @startuml
      title
        a
          b
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's title reads:
      """
      a
      b
      """

  # D15, fixed: the block is read through the comment layer.
  @parser
  Scenario: The parser removes a comment line inside a title block
    Given the diagram:
      """
      @startuml
      title
      ' hidden
      One
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram is titled "One"

  # T64
  @oracle
  Scenario: A comment line inside a title block is removed
    Given the diagram:
      """
      @startuml
      title
      ' hidden
      One
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "One"
    And the oracle's output does not contain "hidden"

  # T65
  @parser
  Scenario: A blank line inside a title block is kept
    Given the diagram:
      """
      @startuml
      title
      One

      Two
      end title
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's title reads:
      """
      One

      Two
      """

  # ---------------------------------------------------------------- header, footer, caption

  # D16, fixed. The alignment is cosmetic: read, and not recorded.
  @parser
  Scenario: The parser reads left, right or center before header or footer
    Given the diagram:
      """
      @startuml
      left header Left Head
      right footer Right Foot
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's header is "Left Head"
    And the diagram's footer is "Right Foot"
    And it is renderable

  # T66
  @oracle
  Scenario: header and footer take left, right or center
    Given the diagram:
      """
      @startuml
      left header Left Head
      right footer Right Foot
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output contains "Left Head"
    And the oracle's output contains "Right Foot"

  # D10, fixed.
  @parser
  Scenario: The parser reads a colon after header, footer or caption as a separator
    Given the diagram:
      """
      @startuml
      header: Colon Head
      footer: Colon Foot
      caption: Colon Cap
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's header is "Colon Head"
    And the diagram's footer is "Colon Foot"
    And the diagram's caption is "Colon Cap"

  # T67
  @oracle
  Scenario: A colon after header, footer or caption is a separator
    Given the diagram:
      """
      @startuml
      header: Colon Head
      footer: Colon Foot
      caption: Colon Cap
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output does not contain ": Colon"
    And the oracle's output contains "Colon Head"

  # CONFORMANCE.md: "reads a multi-line title terminated by end title"
  # (the "etc." half). T68 without the aligned header.
  @parser
  Scenario: footer and caption open blocks closed by end footer and end caption
    Given the diagram:
      """
      @startuml
      footer
      F1
      end footer
      caption
      C1
      end caption
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's footer is "F1"
    And the diagram's caption is "C1"
    And there are 1 messages

  # D16, fixed. T68's block with one line in it, since the header step
  # reads a one-line value; spec/frame_spec.cr reads the two-line one.
  @parser
  Scenario: The parser reads an aligned header block closed by endheader
    Given the diagram:
      """
      @startuml
      center header
      H1
      endheader
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's header is "H1"
    And there are 1 messages
    And it is renderable

  # T68
  @oracle
  Scenario: An aligned header block closed by endheader is drawn
    Given the diagram:
      """
      @startuml
      center header
      H1
      H2
      endheader
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output contains "H2"

  # D13, fixed.
  @parser
  Scenario: An empty caption block is refused
    Given the diagram:
      """
      @startuml
      caption
      end caption
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "caption"
    And it is not renderable

  # T69
  @oracle
  Scenario: An empty caption block is an error
    Given the diagram:
      """
      @startuml
      caption
      end caption
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "No caption defined"

  # D13, fixed.
  @parser
  Scenario: An empty header block is refused
    Given the diagram:
      """
      @startuml
      header
      end header
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "header"
    And it is not renderable

  # T70
  @oracle
  Scenario: An empty header block is an error
    Given the diagram:
      """
      @startuml
      header
      end header
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Empty header"

  # ---------------------------------------------------------------- legend

  # CONFORMANCE.md: legend ... end legend. Read since 2026-10-04 (Paul:
  # "Record the words"): the text, and the position words, nil when not written
  @parser
  Scenario: A legend block is read, with no placement when its opener writes none
    Given the diagram:
      """
      @startuml
      legend
      L1
      end legend
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "L1"
    And the diagram's legend has no placement
    And there are 1 messages
    And it is renderable

  # T72
  @parser
  Scenario: A legend block's horizontal word is recorded alone
    Given the diagram:
      """
      @startuml
      legend right
      L1
      endlegend
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "L1"
    And the diagram's legend is placed right

  # T73
  @parser
  Scenario: A legend block's vertical and horizontal words are both recorded
    Given the diagram:
      """
      @startuml
      legend top left
      L1
      end legend
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "L1"
    And the diagram's legend is placed top left

  # T82 (probe g5): bottom alone, drawn at the default's point; recorded as written
  @parser
  Scenario: A legend block's vertical word is recorded alone
    Given the diagram:
      """
      @startuml
      legend bottom
      L1
      end legend
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "L1"
    And the diagram's legend is placed bottom

  # T81 (g2): the last legend wins whole, its own position with it
  @parser
  Scenario: The last legend block wins, with its own placement
    Given the diagram:
      """
      @startuml
      legend top left
      L1
      end legend
      legend bottom right
      L2
      end legend
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "L2"
    And the diagram's legend is placed bottom right

  # T81 (g3): a later legend with no position words resets the placement
  @parser
  Scenario: A later one-line legend replaces a placed block and leaves no placement
    Given the diagram:
      """
      @startuml
      legend top left
      BlockLeg
      end legend
      legend LineLeg
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "LineLeg"
    And the diagram's legend has no placement

  # T81 (g1)
  @parser
  Scenario: The last one-line legend wins
    Given the diagram:
      """
      @startuml
      legend First
      legend Second
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "Second"

  # T71
  @oracle
  Scenario: The oracle draws a legend block below the diagram
    Given the diagram:
      """
      @startuml
      legend
      L1
      L2
      end legend
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output contains "L2"

  # T72
  @oracle
  Scenario: A legend block takes an alignment and closes with endlegend
    Given the diagram:
      """
      @startuml
      legend right
      L1
      endlegend
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output matches transcript 72 of 01-lexical-and-frame.md

  # T73
  @oracle
  Scenario: legend top puts the legend above the diagram
    Given the diagram:
      """
      @startuml
      legend top left
      L1
      end legend
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output matches transcript 73 of 01-lexical-and-frame.md

  # D17, fixed twice: no longer taken for a block opener (71ea4af6), and
  # read since 2026-10-04 rather than refused by name
  @parser
  Scenario: A one-line legend is read and the rest still parses
    Given the diagram:
      """
      @startuml
      legend Single Line Legend
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "Single Line Legend"
    And the diagram's legend has no placement
    And there are 1 messages
    And it is renderable

  # T83 (g11): the one-line form takes no position; the words are its text
  @parser
  Scenario: A one-line legend's position words are its text
    Given the diagram:
      """
      @startuml
      legend right Foo
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "right Foo"
    And the diagram's legend has no placement

  # T83 (g12): a colon separates only directly after the keyword
  @parser
  Scenario: A colon after a one-line legend's first word is text
    Given the diagram:
      """
      @startuml
      legend top : Foo
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "top : Foo"
    And the diagram's legend has no placement

  # T83 (g13)
  @parser
  Scenario: A colon directly after legend separates its text
    Given the diagram:
      """
      @startuml
      legend: Foo
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the diagram's legend is "Foo"

  # T74
  @oracle
  Scenario: A one-line legend is drawn
    Given the diagram:
      """
      @startuml
      legend Single Line Legend
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle's output contains "Single Line Legend"
    And the oracle's output contains "hi"

  # ---------------------------------------------------------------- pausing

  # Agrees with the out-of-scope rule for ! lines.
  @parser
  Scenario: !exit is refused by name
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      !exit
      Carol -> Dave : two
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "!exit"

  # T76
  @oracle
  Scenario: !exit ends the diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      !exit
      Carol -> Dave : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob
    And the oracle's output does not contain "Carol"

  # G25; UNMEASURED (open question Q5)
  @unmeasured
  Scenario: Lines between @pause and @unpause are not part of the diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @pause
      Carol -> Dave : two
      @unpause
      Alice -> Bob : three
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output does not contain "Carol"
    And the oracle's output contains "three"

  # G25; UNMEASURED (open question Q5)
  @unmeasured
  Scenario: An @append line inside a pause is part of the diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      @pause
      @append Carol -> Dave : two
      @unpause
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Carol"
