Feature: Errors and refusal
  What the oracle (PlantUML 1.2026.3, `plantuml -tutxt -pipe`) rejects,
  reclassifies or silently accepts, and the refusal rules burl's parser
  keeps instead. Every scenario cites a transcript of
  formal-spec/09-errors-and-refusal.md by number. "The oracle reports a
  syntax error on line N" is any exit-200 ERROR report whose position
  plus one is N, whatever its message (S3). Message scenarios use four
  or more source lines on purpose: a three-line source always reports
  "Syntax Error?" (S4, the three-line mask).

  # ---------------------------------------------------------------
  # The oracle: exit codes and the shape of a rejection
  # ---------------------------------------------------------------

  # T7
  @oracle
  Scenario: The oracle exits 0 on a well-formed diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T8 -- the "Welcome placeholder with exit 0" report was a pipeline's $? (T2)
  @oracle
  Scenario: The oracle rejects an unquoted hyphen in a declared name with a syntax error on its line
    Given the diagram:
      """
      @startuml
      participant Foo-Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # T8 -- the error image of a source under five lines carries the Welcome text
  @oracle
  Scenario: The oracle prepends the Welcome text to the error image of a short source
    Given the diagram:
      """
      @startuml
      participant Foo-Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Welcome to PlantUML!"

  # T9 -- CONFORMANCE.md saw 1.2026.8 without dot reclassify this; 1.2026.3 with dot does not
  @oracle
  Scenario: The oracle keeps a source-side hyphenated name a sequence syntax error
    Given the diagram:
      """
      @startuml
      Foo-Bar -> Baz : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 2

  # T13 -- mirrors CONFORMANCE.md's third hyphen row
  @oracle
  Scenario: The oracle does not make a quoted hyphenated name addressable bare
    Given the diagram:
      """
      @startuml
      participant "Foo-Bar"
      Foo-Bar -> Baz : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T12
  @oracle
  Scenario: The oracle reclassifies a target-side hyphenated name and exits 0
    Given the diagram:
      """
      @startuml
      Alice -> Foo-Bar : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T16
  @oracle
  Scenario: The oracle draws the welcome placeholder for an empty diagram and exits 0
    Given the diagram:
      """
      @startuml
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Welcome to PlantUML!"

  # T17
  @oracle
  Scenario: The oracle treats a comment-only diagram as empty and exits 0
    Given the diagram:
      """
      @startuml
      ' just a comment
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T50
  @oracle
  Scenario: The oracle reports a bad line by its own line number
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      this is junk
      Bob -> Alice : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T51
  @oracle
  Scenario: The oracle reports only the first of two bad lines
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      first junk
      second junk
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T46
  @oracle
  Scenario: The oracle rejects a single unknown word alone on a line
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      Foo
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T47
  @oracle
  Scenario: The oracle rejects two bare words on a line
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      Foo Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T49
  @oracle
  Scenario: The oracle rejects a line starting with a dash
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      - item
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T61 -- mirrors CONFORMANCE.md "refuses and as a par separator"
  @oracle
  Scenario: The oracle rejects and as a par separator
    Given the diagram:
      """
      @startuml
      par
      Alice -> Bob : a
      and
      Alice -> Carol : b
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 4

  # T62
  @oracle
  Scenario: The oracle rejects a declaration that quotes both halves of as
    Given the diagram:
      """
      @startuml
      participant "Foo" as "Bar"
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 2

  # T55
  @oracle
  Scenario: The oracle accepts unicode names and labels
    Given the diagram:
      """
      @startuml
      Ålice -> Bøb : héllo
      日本 -> 中国 : 你好
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T56
  @oracle
  Scenario: The oracle accepts tabs as the only whitespace in a message
    Given the diagram:
      """
      @startuml
      	Alice	->	Bob	:	hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T59
  @oracle
  Scenario: The oracle accepts a message with no target
    Given the diagram:
      """
      @startuml
      Alice ->
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T60
  @oracle
  Scenario: The oracle accepts a message from the left edge written without a bracket
    Given the diagram:
      """
      @startuml
      -> Bob : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T81
  @oracle
  Scenario: The oracle rejects autonumber followed by a word
    Given the diagram:
      """
      @startuml
      autonumber abc
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 2

  # T86
  @oracle
  Scenario: The oracle rejects an order that is not a number
    Given the diagram:
      """
      @startuml
      participant Alice order abc
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 2

  # T88
  @oracle
  Scenario: The oracle accepts a group that is never closed
    Given the diagram:
      """
      @startuml
      alt yes
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T89
  @oracle
  Scenario: The oracle rejects a multi-line note that is never closed on the note line
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      note over Alice
      never closed
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T99 -- CONFORMANCE.md says 1.2026.8's ASCII backend throws here
  @oracle
  Scenario: The oracle's ASCII backend draws a note
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      note over Alice : n
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # ---------------------------------------------------------------
  # The oracle: the rejection messages (S7), all on 4+ line sources
  # ---------------------------------------------------------------

  # T63 -- M4
  @oracle
  Scenario: The oracle rejects end with no open group as "Cannot create group"
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3
    And the oracle's output contains "Cannot create group"

  # T66 -- M2
  @oracle
  Scenario: The oracle rejects a return with nothing to return to
    Given the diagram:
      """
      @startuml
      return x
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Nowhere to return to."

  # T65 -- the three-line mask hides M2
  @oracle
  Scenario: The oracle reports a three-line source's error as "Syntax Error?" whatever the line
    Given the diagram:
      """
      @startuml
      return x
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Syntax Error? (Assumed diagram type: sequence)"

  # T75 -- M1
  @oracle
  Scenario: The oracle rejects a create whose next message goes elsewhere
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create Carol
      Alice -> Bob : not carol
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 4
    And the oracle's output contains "After create command, you have to send a message to"

  # T74 -- M12
  @oracle
  Scenario: The oracle rejects an activation straight after a delay
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      ...
      activate Bob
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "You cannot Activate/Deactivate just after a ..."

  # T69 -- M13
  @oracle
  Scenario: The oracle rejects a deactivate before any message
    Given the diagram:
      """
      @startuml
      deactivate Bob
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "You cannot deactivate here"

  # T73 -- M6
  @oracle
  Scenario: The oracle rejects a bare deactivate with nothing active
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      deactivate
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Nothing to deactivate."

  # T76 -- M17
  @oracle
  Scenario: The oracle rejects end box with no box open
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      end box
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Missing starting box"

  # T78 -- M42
  @oracle
  Scenario: The oracle rejects the misspelling accross by name
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      note accross : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Use 'across' instead of 'accross'"

  # T79 -- M22
  @oracle
  Scenario: The oracle rejects an activation colour it does not know
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      activate Bob #notacolour
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "No such color"

  # T82 -- M8
  @oracle
  Scenario: The oracle rejects an autonumber format DecimalFormat cannot read
    Given the diagram:
      """
      @startuml
      autonumber 1 1 "0.0.0"
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Error in pattern : 0.0.0"

  # T84 -- M23, the only stack trace in this area
  @oracle
  Scenario: The oracle turns a Java exception in a command into an exit-200 error
    Given the diagram:
      """
      @startuml
      autonumber 1 99999999999
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "You should send a mail to plantuml@gmail.com"

  # T90 -- M27
  @oracle
  Scenario: The oracle rejects an empty legend block
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      legend
      end legend
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "No legend defined"

  # T91 -- M28
  @oracle
  Scenario: The oracle rejects an empty title block
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      title
      end title
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "No title defined"

  # T95 -- M32
  @oracle
  Scenario: The oracle rejects scale 0
    Given the diagram:
      """
      @startuml
      scale 0
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Scale cannot be zero"

  # T98 -- M34
  @oracle
  Scenario: The oracle rejects the renamed graphviz_dot pragma by name
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      !pragma graphviz_dot jdot
      Bob -> Alice : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "This directive has been renamed to '!pragma layout smetana'"

  # T97 -- the mask after noise removal moves the error to the innocent next line
  @oracle
  Scenario: The oracle reports a first-line pragma's error on the line after it
    Given the diagram:
      """
      @startuml
      !pragma graphviz_dot jdot
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # T34 -- M43
  @oracle
  Scenario: The oracle answers a digraph inside @startuml with a hint
    Given the diagram:
      """
      @startuml
      digraph G {
      a -> b
      }
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "This looks like a DOT diagram. Please use @startdot instead of @startuml."

  # T33 -- M48
  @oracle
  Scenario: The oracle answers an unknown diagram type as unsupported with exit 200
    Given the diagram:
      """
      @startfoo
      Alice -> Bob : hi
      @endfoo
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Diagram not supported by this release of PlantUML"

  # ---------------------------------------------------------------
  # The oracle: dispatch and reclassification (S5)
  # ---------------------------------------------------------------

  # T32
  @oracle
  Scenario: The oracle draws a mind map for @startmindmap
    Given the diagram:
      """
      @startmindmap
      * root
      ** child
      @endmindmap
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T35
  @oracle
  Scenario: The oracle reclassifies a sequence diagram holding a class arrow and exits 0
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      Foo ..> Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T36
  @oracle
  Scenario: The oracle reclassifies a sequence diagram holding a class declaration and exits 0
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      class Foo
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T38
  @oracle
  Scenario: The oracle reclassifies a sequence diagram holding an unknown hide and exits 0
    Given the diagram:
      """
      @startuml
      hide nothingatall
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T39
  @oracle
  Scenario: The oracle reclassifies a sequence diagram holding a state arrow and exits 0
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      [*] --> Idle
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T41
  @oracle
  Scenario: The oracle reclassifies a headless one-dash arrow and exits 0
    Given the diagram:
      """
      @startuml
      Alice -> Bob : ok
      Alice - Bob : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T43
  @oracle
  Scenario: The oracle hands a diagram with no participants to the class factory and exits 0
    Given the diagram:
      """
      @startuml
      skinparam ArrowColor red
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # ---------------------------------------------------------------
  # The oracle: the frame
  # ---------------------------------------------------------------

  # T21
  @oracle
  Scenario: The oracle draws both diagrams of a two-diagram source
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

  # T22
  @oracle
  Scenario: The oracle exits 200 when any diagram of a source is broken
    Given the diagram:
      """
      @startuml
      Alice -> Bob : ok
      @enduml
      @startuml
      this is junk
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # T23
  @oracle
  Scenario: The oracle accepts @enduml twice
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T24
  @oracle
  Scenario: The oracle ignores text after @enduml
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      this is trailing text
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T25
  @oracle
  Scenario: The oracle ignores text before @startuml
    Given the diagram:
      """
      hello
      @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T28
  @oracle
  Scenario: The oracle closes @startuml with any @end line
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @endfoo
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T29
  @oracle
  Scenario: The oracle accepts the backslash frame
    Given the diagram:
      """
      \startuml
      Alice -> Bob : hi
      \enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T20 -- pipe mode closes the frame for you; file mode would exit 100
  @oracle
  Scenario: The oracle in pipe mode draws a diagram whose @startuml is never closed
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      """
    When it is run through the oracle
    Then the oracle exits 0

  # ---------------------------------------------------------------
  # The oracle: the preprocessor (S9)
  # ---------------------------------------------------------------

  # T102 -- P1
  @oracle
  Scenario: The oracle fails an include of a missing file
    Given the diagram:
      """
      @startuml
      !include nosuch.puml
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "cannot include nosuch.puml"

  # T104 -- P2
  @oracle
  Scenario: The oracle fails a theme that does not exist
    Given the diagram:
      """
      @startuml
      !theme nosuchtheme
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Cannot load theme nosuchtheme"

  # T106
  @oracle
  Scenario: The oracle hands an unknown directive to the diagram as a syntax error
    Given the diagram:
      """
      @startuml
      !nosuchdirective
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 2

  # T103
  @oracle
  Scenario: The oracle runs a define and exits 0
    Given the diagram:
      """
      @startuml
      !define WHO Bob
      Alice -> WHO : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T107
  @oracle
  Scenario: The oracle accepts an if that is never closed
    Given the diagram:
      """
      @startuml
      !if 1
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T110
  @oracle
  Scenario: The oracle accepts an exit directive
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      !exit
      Bob -> Alice : back
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T111 -- P3
  @oracle
  Scenario: The oracle fails a false assert
    Given the diagram:
      """
      @startuml
      !assert 1 == 2
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Assertion error"

  # T129 -- P6
  @oracle
  Scenario: The oracle fails an endif with no if
    Given the diagram:
      """
      @startuml
      !endif
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "No if related to this endif"

  # T134 -- P7
  @oracle
  Scenario: The oracle fails a local variable outside a function
    Given the diagram:
      """
      @startuml
      !local $x = 1
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "Cannot use local variable here"

  # T142 -- P8
  @oracle
  Scenario: The oracle fails a directive written in capitals with the message a001
    Given the diagram:
      """
      @startuml
      !DEFINE WHO Bob
      Alice -> WHO : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "a001"

  # T138
  @oracle
  Scenario: The oracle accepts an endfunction with no function
    Given the diagram:
      """
      @startuml
      !endfunction
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T132
  @oracle
  Scenario: The oracle expands a builtin function inside a label
    Given the diagram:
      """
      @startuml
      Alice -> Bob : %upper("hi")
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "HI"

  # ---------------------------------------------------------------
  # burl: the refusal rules (S10)
  # ---------------------------------------------------------------

  # T50 -- mirrors CONFORMANCE.md "turns an unrecognised line into an element rather than discarding it"
  @parser
  Scenario: An unrecognised line becomes an Unsupported element naming its first word
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      this is junk
      Bob -> Alice : two
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "this"

  # T50 -- mirrors CONFORMANCE.md "is not renderable when anything in it is unsupported"
  @parser
  Scenario: A diagram holding one unsupported line is not renderable
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      this is junk
      Bob -> Alice : two
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T50
  @parser
  Scenario: Parsing continues past an unsupported line
    Given the diagram:
      """
      @startuml
      Alice -> Bob : one
      this is junk
      Bob -> Alice : two
      @enduml
      """
    When it is parsed
    Then there are 2 messages

  # T51 -- D6
  @parser @differs
  Scenario: Every bad line is refused, not only the first
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      first junk
      second junk
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "first"
    And line 4 is unsupported as "second"

  # T46
  @parser
  Scenario: A bare word alone on a line is refused
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      Foo
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "Foo"

  # T49
  @parser
  Scenario: A line starting with a dash is refused
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      - item
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "-"

  # T9 -- mirrors CONFORMANCE.md "refuses an unquoted participant name containing a hyphen"
  @parser
  Scenario: A source-side hyphenated name is refused naming the name
    Given the diagram:
      """
      @startuml
      Foo-Bar -> Baz : x
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "Foo-Bar"

  # T13
  @parser
  Scenario: A bare use of a name declared quoted with a hyphen is refused
    Given the diagram:
      """
      @startuml
      participant "Foo-Bar"
      Foo-Bar -> Baz : x
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "Foo-Bar"

  # T61 -- mirrors CONFORMANCE.md "refuses and as a par separator"
  @parser
  Scenario: And as a par separator is refused
    Given the diagram:
      """
      @startuml
      par
      Alice -> Bob : a
      and
      Alice -> Carol : b
      end
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "and"

  # T62
  @parser
  Scenario: A declaration quoting both halves of as is refused
    Given the diagram:
      """
      @startuml
      participant "Foo" as "Bar"
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"

  # T20 -- mirrors CONFORMANCE.md "is incomplete when @startuml is never closed"; D3
  @parser @differs
  Scenario: A diagram whose @startuml is never closed is not renderable
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      """
    When it is parsed
    Then it is not renderable

  # T19 -- D2
  @parser @differs
  Scenario: A bare body with no frame is renderable
    Given the diagram:
      """
      Alice -> Bob : hi
      """
    When it is parsed
    Then it is renderable

  # T21 -- mirrors CONFORMANCE.md "refuses a second @startuml in one source"; D4
  @parser @differs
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

  # T30 -- D4, reproduced (Paul, 2026-10-12, quirk 7): the second
  # @startuml restarts the block, discarding the empty one before it.
  @parser
  Scenario: A repeated @startuml before any @enduml restarts the diagram
    Given the diagram:
      """
      @startuml
      @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T24 -- D5, reproduced (Paul, 2026-10-12, quirk 6): ignored.
  @parser
  Scenario: Text after @enduml is ignored
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      this is trailing text
      """
    When it is parsed
    Then it is renderable

  # T25 -- D5, reproduced (Paul, 2026-10-12, quirk 6): ignored.
  @parser
  Scenario: Text before @startuml is ignored
    Given the diagram:
      """
      hello
      @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T23
  @parser
  Scenario: A second @enduml changes nothing
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @enduml
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T28
  @parser
  Scenario: Any @end line closes the frame
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      @endfoo
      """
    When it is parsed
    Then it is renderable

  # T27
  @parser
  Scenario: An indented @startuml is still the frame
    Given the diagram:
      """
        @startuml
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T32 -- mirrors CONFORMANCE.md "refuses a diagram type that is not a sequence diagram"; D8
  @parser @differs
  Scenario: A mind map is refused by its start line
    Given the diagram:
      """
      @startmindmap
      * root
      ** child
      @endmindmap
      """
    When it is parsed
    Then line 1 is unsupported as "@startmindmap"

  # T33
  @parser
  Scenario: An unknown diagram type is refused by its start line
    Given the diagram:
      """
      @startfoo
      Alice -> Bob : hi
      @endfoo
      """
    When it is parsed
    Then line 1 is unsupported as "@startfoo"

  # T35 -- D1
  @parser @differs
  Scenario: A class arrow is refused rather than reclassifying the diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      Foo ..> Bar
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "Foo"

  # T36 -- D1
  @parser @differs
  Scenario: A class declaration is refused rather than reclassifying the diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      class Foo
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "class"

  # T39 -- D1
  @parser @differs
  Scenario: A state arrow is refused rather than reclassifying the diagram
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      [*] --> Idle
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "[*]"

  # T38 -- D1
  @parser @differs
  Scenario: An unknown hide is refused rather than reclassifying the diagram
    Given the diagram:
      """
      @startuml
      hide nothingatall
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "hide nothingatall"

  # T100. Refused by name until 2026-10-04; read since Paul's ruling "Read
  # and draw it" (05 D11).
  @parser
  Scenario: A ref frame is read, not refused
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      ref over Alice : r
      @enduml
      """
    When it is parsed
    Then element 2 is a Ref
    And it is renderable

  # T90
  @parser
  Scenario: An empty legend block is refused by name
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      legend
      end legend
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "legend"

  # T89
  @parser
  Scenario: A multi-line note that is never closed leaves the diagram unrenderable
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      note over Alice
      never closed
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T88
  @parser
  Scenario: A group that is never closed is accepted, as the oracle accepts it
    Given the diagram:
      """
      @startuml
      alt yes
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T55
  @parser
  Scenario: Unicode names are read as participants
    Given the diagram:
      """
      @startuml
      Ålice -> Bøb : héllo
      日本 -> 中国 : 你好
      @enduml
      """
    When it is parsed
    Then there are 4 participants

  # T56
  @parser
  Scenario: Tabs are whitespace around the arrow and the colon
    Given the diagram:
      """
      @startuml
      	Alice	->	Bob	:	hi
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "hi"

  # ---------------------------------------------------------------
  # burl: the preprocessor outside S12's subset is refused by name (S9,
  # D7); inside it, it runs (S12). Each source below was measured again
  # on 1.2026.8 (2026-10-15), which agrees with T102-T138's 1.2026.3.
  # ---------------------------------------------------------------

  # T102 -- mirrors CONFORMANCE.md "names the preprocessor directive it will not run"
  @parser
  Scenario: An include of a file is refused, a fence having no folder to read it from
    Given the diagram:
      """
      @startuml
      !include nosuch.puml
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "an !include of a local file where no files can be read (nosuch.puml)"

  # T127 -- D7: burl bundles only C4 (S12)
  @parser @differs
  Scenario: A stdlib include the oracle runs and burl does not bundle is refused by name
    Given the diagram:
      """
      @startuml
      !include <tupadr3/common>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "an !include of a library file the shard does not bundle (<tupadr3/common>)"

  # T136
  @parser
  Scenario: An include_many of a file is refused as an include is
    Given the diagram:
      """
      @startuml
      !include_many nosuch.puml
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "an !include of a local file where no files can be read (nosuch.puml)"

  # T103 -- D7
  @parser @differs
  Scenario: A define is refused by name
    Given the diagram:
      """
      @startuml
      !define WHO Bob
      Alice -> WHO : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "!define"

  # T130 -- D7
  @parser @differs
  Scenario: An indented define is refused by name
    Given the diagram:
      """
      @startuml
         !define WHO Bob
      Alice -> WHO : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "!define"

  # T142
  @parser
  Scenario: A directive in capitals is refused by the word as written
    Given the diagram:
      """
      @startuml
      !DEFINE WHO Bob
      Alice -> WHO : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "!DEFINE"

  # T126 -- D7
  @parser @differs
  Scenario: A theme the oracle ships is refused by name
    Given the diagram:
      """
      @startuml
      !theme plain
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "!theme"

  # T105 -- D7. A pragma is area 07's now: the oracle hands it to the
  # diagram, and burl records it as a Pragma element (teoz a no-op,
  # because burl draws that engine) rather than refusing it
  @parser
  Scenario: A pragma is recorded rather than refused
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then element 1 is a Pragma
    And it is renderable

  # T116 -- D7
  @parser @differs
  Scenario: An assume is refused by name
    Given the diagram:
      """
      @startuml
      !assume transparent dark
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "!assume"

  # T107 -- S12: an !if never closed runs to the end, as the oracle's does
  @parser
  Scenario: An if is run
    Given the diagram:
      """
      @startuml
      !if 1
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is labelled "hi"

  # T108 -- S12
  @parser
  Scenario: A procedure is run
    Given the diagram:
      """
      @startuml
      !procedure $greet($x)
      Alice -> $x : hi
      !endprocedure
      $greet("Bob")
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 2 participants
    And message 1 is labelled "hi"

  # T109 -- S12
  @parser
  Scenario: A variable assignment is run
    Given the diagram:
      """
      @startuml
      !$who = "Bob"
      Alice -> $who : hi
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 2 participants

  # T110 -- D7, read since plan 318 SEQEXIT (01 S27)
  @parser
  Scenario: An exit is read as the oracle reads it
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      !exit
      Bob -> Alice : back
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And it is renderable

  # T120 -- D7
  @parser @differs
  Scenario: A startsub and its endsub are both refused by name
    Given the diagram:
      """
      @startuml
      !startsub PART
      Alice -> Bob : hi
      !endsub
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "!startsub"
    And line 4 is unsupported as "!endsub"

  # T112 -- S12: the log goes to stderr, not the expansion
  @parser
  Scenario: A log is run
    Given the diagram:
      """
      @startuml
      !log hello from the preprocessor
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 1 messages

  # T135 -- S12
  @parser
  Scenario: An unquoted procedure is run
    Given the diagram:
      """
      @startuml
      !unquoted procedure SAY($x)
      Alice -> Bob : $x
      !endprocedure
      SAY(hi)
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is labelled "hi"

  # T138 -- S12: the oracle passes a lone !endfunction over
  @parser
  Scenario: An endfunction with no function is passed over
    Given the diagram:
      """
      @startuml
      !endfunction
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 1 messages

  # T106
  @parser
  Scenario: An unknown directive is refused by name
    Given the diagram:
      """
      @startuml
      !nosuchdirective
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "!nosuchdirective"

  # T134
  @parser
  Scenario: A local variable outside a function is refused by name
    Given the diagram:
      """
      @startuml
      !local $x = 1
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "a preprocessor !local outside a function (Cannot use local variable here)"

  # ---------------------------------------------------------------
  # burl: disagreements that are not deliberate (N1-N14). Each
  # asserts what the parser does TODAY, so it runs; the spec's
  # "Disagreements that are not deliberate" table says what to decide.
  # ---------------------------------------------------------------

  # T8 -- N1, fixed in area 02 (participants.cr, participant_decl): refused, naming the hyphenated id
  @parser
  Scenario: The parser refuses participant Foo-Bar, naming Foo-Bar
    Given the diagram:
      """
      @startuml
      participant Foo-Bar
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "Foo-Bar"
    And participant "Foo" does not exist

  # T8 -- N1, fixed in area 02 (participants.cr, participant_decl)
  @parser
  Scenario: The parser calls a diagram declaring participant Foo-Bar not renderable
    Given the diagram:
      """
      @startuml
      participant Foo-Bar
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T12 -- N2, fixed in area 02 (participants.cr, HYPHENATED): both sides of the arrow are read
  @parser
  Scenario: The parser refuses a target-side hyphenated name under its own name
    Given the diagram:
      """
      @startuml
      Alice -> Foo-Bar : x
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "Foo-Bar"

  # T84 -- N3: R8, the parse is total. Fixed by area 06 (autonumber.cr).
  @parser
  Scenario: The parser refuses an autonumber step too large for an Int32
    Given the diagram:
      """
      @startuml
      autonumber 1 99999999999
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And line 2 is unsupported as "autonumber"

  # T63 -- N4, fixed in area 05 (groups_notes.cr, grouping): refused as
  # OutOfScope with the oracle's "Cannot create group"
  @parser
  Scenario: The parser refuses end with no open group
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      end
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "end"
    And it is not renderable

  # T76 -- N4, fixed in area 02 (participants.cr, box_command)
  @parser
  Scenario: The parser refuses end box with no box
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      end box
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "end box"
    And it is not renderable

  # T74 -- N4, fixed in area 04 (lifelines.cr, refuse_activation_errors)
  @parser
  Scenario: The parser refuses an activation straight after a delay
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      ...
      activate Bob
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "activate"
    And it is not renderable

  # T75 -- N4, fixed in area 04 (lifelines.cr, refuse_activation_errors)
  @parser
  Scenario: The parser refuses a create whose next message goes elsewhere
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create Carol
      Alice -> Bob : not carol
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "create"
    And it is not renderable

  # T66 -- N4, fixed in area 04 (lifelines.cr, refuse_activation_errors)
  @parser
  Scenario: The parser refuses a return with nothing to return to
    Given the diagram:
      """
      @startuml
      return x
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "return"
    And it is not renderable

  # T81 -- N5. Fixed by area 06 (autonumber.cr, 06-autonumber.md D7).
  @parser
  Scenario: The parser refuses autonumber followed by a word
    Given the diagram:
      """
      @startuml
      autonumber abc
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "autonumber"

  # T86 -- N5, fixed in area 02 (participants.cr, participant_decl)
  @parser
  Scenario: The parser refuses an order that is not a number
    Given the diagram:
      """
      @startuml
      participant Alice order abc
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"
    And it is not renderable

  # T79 -- N5, fixed in area 04 (lifelines.cr, `no_such_colour?`; 04 T61)
  @parser
  Scenario: The parser refuses an activation colour the oracle does not know
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      activate Bob #notacolour
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "#notacolour"
    And it is not renderable

  # T82 -- N5. Fixed by area 06 (autonumber.cr, 06-autonumber.md D9).
  @parser
  Scenario: The parser refuses an autonumber format the oracle cannot read
    Given the diagram:
      """
      @startuml
      autonumber 1 1 "0.0.0"
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "autonumber"

  # T91 -- N6, fixed by lane 01 (its D13): an empty block is refused on
  # its opening line, as the oracle rejects it.
  @parser
  Scenario: The parser refuses an empty title block
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      title
      end title
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "title"
    And it is not renderable

  # T16 -- N7, fixed by lane 01 (its D4; Q7 ruled the oracle's way): the
  # oracle never draws an empty diagram, so burl refuses it by name.
  @parser
  Scenario: The parser refuses an empty diagram
    Given the diagram:
      """
      @startuml
      @enduml
      """
    When it is parsed
    Then line 1 is unsupported as "empty diagram"
    And it is not renderable

  # T43 -- N7, fixed by lane 01 (its D4).
  @parser
  Scenario: The parser refuses a diagram with only a skinparam as empty
    Given the diagram:
      """
      @startuml
      skinparam ArrowColor red
      @enduml
      """
    When it is parsed
    Then there are 0 participants
    And it is refused naming "empty diagram"
    And it is not renderable

  # T41 -- N8, fixed by area 03 (D8): the oracle reclassifies the source
  @parser
  Scenario: The parser refuses a headless one-dash arrow
    Given the diagram:
      """
      @startuml
      Alice -> Bob : ok
      Alice - Bob : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 1 messages
    And line 3 is unsupported as "-"

  # T60 -- N9, fixed by area 03 (D19): the omitted edge is the left one
  @parser
  Scenario: The parser reads a message from the left edge written without a bracket
    Given the diagram:
      """
      @startuml
      -> Bob : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 starts at the left edge

  # T59 -- N9, fixed by area 03 (D19): the omitted edge is the right one
  @parser
  Scenario: The parser reads a message with no target as one to the right edge
    Given the diagram:
      """
      @startuml
      Alice ->
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 ends at the right edge

  # T73 -- N9: both refuse; burl gives the wrong reason
  @parser
  Scenario: The parser refuses a bare deactivate
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      deactivate
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "deactivate"

  # T29 -- N11, fixed by lane 01 (its D3): \startuml and \enduml are
  # directives.
  @parser
  Scenario: The parser reads the backslash frame
    Given the diagram:
      """
      \startuml
      Alice -> Bob : hi
      \enduml
      """
    When it is parsed
    Then there are 1 messages
    And it is renderable

  # T132 -- N12
  # DEFECT: not fixed in area 09 -- refusing it means recognising a builtin call inside label text, which areas 03, 05 and 01 read, and deciding whether every %name( in text is a refusal
  @parser @defect
  Scenario: The parser keeps a builtin function call in a label verbatim
    Given the diagram:
      """
      @startuml
      Alice -> Bob : %upper("hi")
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "%upper("hi")"
