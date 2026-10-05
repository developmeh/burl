# 06. Autonumber -- the claims of ../formal-spec/06-autonumber.md.
#
# Numbering: "element <n>" counts every element PlantUML.parse produces,
# 1-based, @startuml excluded; "message <n>" counts only Message
# elements, 1-based. A `return` is an element and not a message, so it is
# addressed as "the return at element <n>".
#
# Transcripts (Tn) are in 06-autonumber.md, run under PlantUML 1.2026.3.
# utxt prints a number rendered as <b>digits</b> in mathematical bold
# digits (𝟏 𝟐 𝟑); anything else in plain ASCII.
#
# Each parser scenario that once asserted burl behind the oracle names
# its row (D1..D15) in the spec's "Where burl differs"; the fixed rows
# now assert the oracle's answer and are tagged @parser. None of the
# rows is a deliberate departure. A @defect scenario is a row this area
# could not close, with the reason above it.

Feature: Autonumber

  # ---------------------------------------------------------------- parser

  # CONFORMANCE.md: `reads a bare autonumber, a start, and a start with an increment`
  @parser
  Scenario: A bare autonumber is read as an Autonumber element
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      @enduml
      """
    When it is parsed
    Then element 1 is a Autonumber
    And the autonumber at element 1 is a start

  # CONFORMANCE.md: `reads a bare autonumber, a start, and a start with an increment`; T2
  @parser
  Scenario: autonumber N starts at N
    Given the diagram:
      """
      @startuml
      autonumber 10
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 10

  # CONFORMANCE.md: `reads a bare autonumber, a start, and a start with an increment`; T3
  @parser
  Scenario: autonumber N M steps by M
    Given the diagram:
      """
      @startuml
      autonumber 10 5
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 10
    And the autonumber at element 1 steps by 5

  # CONFORMANCE.md: `keeps an autonumber format string verbatim rather than interpreting it`; T4
  @parser
  Scenario: A format with no start value is kept verbatim
    Given the diagram:
      """
      @startuml
      autonumber "(0)"
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber format is "(0)"

  # T4
  @parser
  Scenario: autonumber N M "F" reads all three parts
    Given the diagram:
      """
      @startuml
      autonumber 10 5 "<b>[000]"
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 10
    And the autonumber at element 1 steps by 5
    And the autonumber format is "<b>[000]"

  # CONFORMANCE.md: `reads autonumber stop and resume`; T5
  @parser
  Scenario: autonumber stop is read as a stop
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      autonumber stop
      A -> B : two
      @enduml
      """
    When it is parsed
    Then the autonumber at element 3 stops

  # CONFORMANCE.md: `reads autonumber stop and resume`; T5
  @parser
  Scenario: autonumber resume is read as a resume
    Given the diagram:
      """
      @startuml
      autonumber
      autonumber stop
      autonumber resume
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 3 resumes

  # T32
  @parser
  Scenario: The stop and resume keywords are case-insensitive
    Given the diagram:
      """
      @startuml
      AUTONUMBER 3
      A -> B : one
      Autonumber Stop
      A -> B : two
      AutoNumber Resume
      A -> B : three
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 3
    And the autonumber at element 3 stops
    And the autonumber at element 5 resumes

  # T33 -- line 2 ends in three spaces
  @parser
  Scenario: Trailing spaces after autonumber N are ignored
    Given the diagram:
      """
      @startuml
      autonumber 3   
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 3

  # T15
  @parser
  Scenario: A leading zero in the start value is dropped
    Given the diagram:
      """
      @startuml
      autonumber 010
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 10

  # T14
  @parser
  Scenario: A step of zero is read
    Given the diagram:
      """
      @startuml
      autonumber 4 0
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 steps by 0

  # ------------------------------------------- parser, the rows it now agrees on

  # D1; T6. CONFORMANCE.md: `autonumber resume M` -- was "Not read"; in fact it was misread as a restart.
  @parser
  Scenario: autonumber resume M is read as a resume stepping by M
    Given the diagram:
      """
      @startuml
      autonumber 10 10
      A -> B : one
      autonumber stop
      A -> B : stopped
      autonumber resume 3
      A -> B : two
      A -> B : three
      @enduml
      """
    When it is parsed
    Then the autonumber at element 5 resumes
    And the autonumber at element 5 steps by 3

  # D2; T7
  @parser
  Scenario: autonumber resume "F" is read as a resume with a format
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      autonumber stop
      autonumber resume "<u>(0)"
      A -> B : two
      @enduml
      """
    When it is parsed
    Then the autonumber at element 4 is a resume
    And the autonumber format is "<u>(0)"

  # D3; T7
  @parser
  Scenario: autonumber resume M "F" is read as a resume with a step and a format
    Given the diagram:
      """
      @startuml
      autonumber 3
      A -> B : one
      autonumber stop
      autonumber resume 5 "<i>#"
      A -> B : two
      @enduml
      """
    When it is parsed
    Then the autonumber at element 4 resumes
    And the autonumber at element 4 steps by 5
    And the autonumber format is "<i>#"

  # D4; T8
  @parser
  Scenario: autonumber inc A is read as an inc
    Given the diagram:
      """
      @startuml
      autonumber 1.1
      A -> B : one
      autonumber inc A
      A -> B : two
      @enduml
      """
    When it is parsed
    Then the autonumber at element 3 is a inc

  # D4; T10
  @parser
  Scenario: autonumber inc with no letter is read as an inc
    Given the diagram:
      """
      @startuml
      autonumber 7
      A -> B : one
      autonumber inc
      A -> B : two
      @enduml
      """
    When it is parsed
    Then the autonumber at element 3 is a inc

  # D5; T8
  @parser
  Scenario: The dotted start 1.1.1 is read as one start value
    Given the diagram:
      """
      @startuml
      autonumber 1.1.1
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 1.1.1

  # D5; T11
  @parser
  Scenario: The dotted start 1-2 is read as one start value
    Given the diagram:
      """
      @startuml
      autonumber 1-2
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 1-2

  # D5; T14
  @parser
  Scenario: Leading zeros in a dotted start are dropped by the parser
    Given the diagram:
      """
      @startuml
      autonumber 01.02
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 1.2

  # D6; T34
  @parser
  Scenario: autonumber10 is read as a start at 10
    Given the diagram:
      """
      @startuml
      autonumber10
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 10

  # D7; T35b
  @parser
  Scenario: autonumber 1 1 1 is refused, as the oracle rejects it
    Given the diagram:
      """
      @startuml
      autonumber 1 1 1
      A -> B : one
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And line 2 is unsupported as "autonumber"

  # D7; T35d
  @parser
  Scenario: autonumber resume5 is refused, as the oracle rejects it
    Given the diagram:
      """
      @startuml
      autonumber
      autonumber stop
      autonumber resume5
      A -> B : one
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "autonumber resume"

  # D7; T35c
  @parser
  Scenario: autonumber stop now is refused, as the oracle rejects it
    Given the diagram:
      """
      @startuml
      autonumber stop now
      A -> B : one
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "autonumber stop"

  # D7; T35i
  @parser
  Scenario: autonumber inc with two letters is refused, as the oracle rejects it
    Given the diagram:
      """
      @startuml
      autonumber 1.1
      autonumber inc AB
      A -> B : one
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "autonumber inc"

  # D8; T4
  @parser
  Scenario: Typographic quotes delimit a format
    Given the diagram:
      """
      @startuml
      autonumber 1 “[0]”
      A -> B : one
      @enduml
      """
    When it is parsed
    Then the autonumber at element 1 starts at 1
    And the autonumber format is "[0]"

  # D9; T36
  @parser
  Scenario: An invalid DecimalFormat pattern is refused, as the oracle refuses it
    Given the diagram:
      """
      @startuml
      autonumber 1 "0.0.0"
      A -> B : one
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And line 2 is unsupported as "autonumber"

  # D9; T36c
  @parser
  Scenario: An invalid DecimalFormat pattern on a resume is refused
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      autonumber stop
      autonumber resume "0 #"
      A -> B : two
      @enduml
      """
    When it is parsed
    Then line 5 is unsupported as "autonumber resume"

  # D10; T38
  @parser
  Scenario: autonumber inc before any start is refused, where the oracle crashes
    Given the diagram:
      """
      @startuml
      autonumber inc
      A -> B : one
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "autonumber inc"

  # D10; T37
  @parser
  Scenario: autonumber resume before any start is refused when a message follows, where the oracle crashes
    Given the diagram:
      """
      @startuml
      autonumber resume
      A -> B : one
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "autonumber resume"

  # D10; T39
  @parser
  Scenario: autonumber inc past the last component is refused, where the oracle crashes
    Given the diagram:
      """
      @startuml
      autonumber 1.1
      A -> B : one
      autonumber inc C
      A -> B : two
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "autonumber inc"

  # D11; T40
  @parser
  Scenario: autonumber -1 is refused, as the oracle stops reading a sequence diagram
    Given the diagram:
      """
      @startuml
      autonumber -1
      A -> B : one
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "autonumber"

  # D13; T22
  # DEFECT: not this area's to fix -- `newpage` is refused by area 01/05's
  # dispatch, and the numbering across pages is the fold's (renderer).
  # Flips when newpage is read.
  @parser @defect
  Scenario: A numbered diagram with newpage is not renderable in burl
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      newpage
      A -> B : two
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # ------------------------------------------------------ renderer: the fold

  # T1
  @renderer
  Scenario: A bare autonumber numbers messages 1, 2, 3, self-messages included
    Given the diagram:
      """
      @startuml
      autonumber
      Alice -> Bob : hello
      Bob -> Alice : hi
      Alice -> Alice : self
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "1"
    And message 2 is numbered "2"
    And message 3 is numbered "3"

  # T1
  @renderer
  Scenario: The default format is <b>0</b>
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<b>1</b>"

  # T2
  @renderer
  Scenario: autonumber N numbers from N by 1
    Given the diagram:
      """
      @startuml
      autonumber 10
      A -> B : one
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "10"
    And message 2 is numbered "11"

  # T3
  @renderer
  Scenario: autonumber N M numbers from N by M
    Given the diagram:
      """
      @startuml
      autonumber 10 5
      A -> B : one
      A -> B : two
      A -> B : three
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "10"
    And message 2 is numbered "15"
    And message 3 is numbered "20"

  # T5
  @renderer
  Scenario: A message before the first autonumber is not numbered
    Given the diagram:
      """
      @startuml
      A -> B : before
      autonumber
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is not numbered
    And message 2 is numbered "1"

  # T5
  @renderer
  Scenario: A message after autonumber stop is not numbered
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      autonumber stop
      A -> B : stopped
      @enduml
      """
    When it is laid out
    Then message 2 is not numbered

  # T5
  @renderer
  Scenario: autonumber resume continues from where the numbering stopped
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      A -> B : two
      autonumber stop
      A -> B : stopped
      autonumber resume
      A -> B : resumed
      @enduml
      """
    When it is laid out
    Then message 4 is numbered "3"

  # T5
  @renderer
  Scenario: A second autonumber restarts at 1
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      A -> B : two
      autonumber
      A -> B : restarted
      @enduml
      """
    When it is laid out
    Then message 3 is numbered "1"

  # T45
  @renderer
  Scenario: A second autonumber resets the format to the default
    Given the diagram:
      """
      @startuml
      autonumber 1 "(0)"
      A -> B : one
      autonumber
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "(1)"
    And message 2's number markup is "<b>1</b>"

  # T6; CONFORMANCE.md: `autonumber resume M changes the increment on resume`
  @renderer
  Scenario: autonumber resume M keeps the value and changes the step to M
    Given the diagram:
      """
      @startuml
      autonumber 10 10
      A -> B : one
      autonumber stop
      A -> B : stopped
      autonumber resume 3
      A -> B : two
      A -> B : three
      @enduml
      """
    When it is laid out
    Then message 3 is numbered "20"
    And message 4 is numbered "23"

  # T5
  @renderer
  Scenario: autonumber resume keeps the format the numbering had
    Given the diagram:
      """
      @startuml
      autonumber 1 "(0)"
      A -> B : one
      autonumber stop
      autonumber resume
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 2's number markup is "(2)"

  # T7
  @renderer
  Scenario: autonumber resume "F" replaces the format and keeps the value
    Given the diagram:
      """
      @startuml
      autonumber 1 "<b>[000]"
      A -> B : one
      autonumber stop
      A -> B : stopped
      autonumber resume "<u>(0)"
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 3's number markup is "<u>(2)"

  # T7
  @renderer
  Scenario: autonumber resume M "F" replaces both the step and the format
    Given the diagram:
      """
      @startuml
      autonumber 3
      A -> B : one
      autonumber stop
      autonumber resume 5 "<i>#"
      A -> B : two
      A -> B : three
      @enduml
      """
    When it is laid out
    Then message 2's number markup is "<i>4"
    And message 3's number markup is "<i>9"

  # T8
  @renderer
  Scenario: A dotted start steps its last component
    Given the diagram:
      """
      @startuml
      autonumber 1.1.1
      A -> B : one
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "1.1.1"
    And message 2 is numbered "1.1.2"

  # T8
  @renderer
  Scenario: autonumber inc B bumps the second component and resets the ones after it
    Given the diagram:
      """
      @startuml
      autonumber 1.1.1
      A -> B : one
      A -> B : two
      autonumber inc B
      A -> B : three
      @enduml
      """
    When it is laid out
    Then message 3 is numbered "1.2.1"

  # T8
  @renderer
  Scenario: autonumber inc A bumps the first component and resets the rest to 1
    Given the diagram:
      """
      @startuml
      autonumber 1.2.1
      A -> B : one
      autonumber inc A
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 2 is numbered "2.1.1"

  # T8
  @renderer
  Scenario: autonumber inc with no letter bumps the second-to-last component
    Given the diagram:
      """
      @startuml
      autonumber 2.1.1
      A -> B : one
      autonumber inc
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 2 is numbered "2.2.1"

  # T9
  @renderer
  Scenario: autonumber inc on a two-part number bumps the first part
    Given the diagram:
      """
      @startuml
      autonumber 1.5
      A -> B : one
      autonumber inc
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 2 is numbered "2.1"

  # T10
  @renderer
  Scenario: autonumber inc on a plain number adds 1 to it
    Given the diagram:
      """
      @startuml
      autonumber 7
      A -> B : one
      autonumber inc
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 2 is numbered "9"

  # T11
  @renderer
  Scenario: A dotted number keeps separators other than the dot
    Given the diagram:
      """
      @startuml
      autonumber 1-2
      A -> B : one
      autonumber inc A
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "1-2"
    And message 2 is numbered "2-1"

  # T12
  @renderer
  Scenario: A dotted number ignores its format and is always bold
    Given the diagram:
      """
      @startuml
      autonumber 1.1 5 "<u>[000]"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<b>1.1</b>"

  # T12
  @renderer
  Scenario: The step of a dotted number goes to its last component
    Given the diagram:
      """
      @startuml
      autonumber 1.1 5
      A -> B : one
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 2 is numbered "1.6"

  # T14
  @renderer
  Scenario: autonumber inc takes effect while the numbering is stopped
    Given the diagram:
      """
      @startuml
      autonumber 1 2
      A -> B : one
      autonumber stop
      autonumber inc
      A -> B : off
      autonumber resume
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 2 is not numbered
    And message 3 is numbered "4"

  # T14
  @renderer
  Scenario: A restart resets the step to 1
    Given the diagram:
      """
      @startuml
      autonumber 1 2
      A -> B : one
      autonumber
      A -> B : two
      A -> B : three
      @enduml
      """
    When it is laid out
    Then message 3 is numbered "2"

  # T14
  @renderer
  Scenario: A step of zero numbers every message the same
    Given the diagram:
      """
      @startuml
      autonumber 4 0
      A -> B : one
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "4"
    And message 2 is numbered "4"

  # T14
  @renderer
  Scenario: Leading zeros in a dotted start are dropped
    Given the diagram:
      """
      @startuml
      autonumber 01.02
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "1.2"

  # T16
  @renderer
  Scenario: A return takes the next number
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : call
      return done
      A -> B : again
      @enduml
      """
    When it is laid out
    Then the return at element 3 is numbered "2"
    And message 2 is numbered "3"

  # T17
  @renderer
  Scenario: A return with no label is numbered all the same
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      return
      @enduml
      """
    When it is laid out
    Then the return at element 3 is numbered "2"

  # T18
  @renderer
  Scenario: Exo arrows in both directions are numbered
    Given the diagram:
      """
      @startuml
      autonumber
      [-> A : in
      A ->] : out
      A -> B : plain
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "1"
    And message 2 is numbered "2"
    And message 3 is numbered "3"

  # T19
  @renderer
  Scenario: Groups, notes, dividers and spacers neither scope nor consume numbers
    Given the diagram:
      """
      @startuml
      autonumber
      A -> A : self one
      A -> B : one
      alt yes
        A -> B : in alt
      else no
        B -> A : in else
      end
      loop
        A -> B : in loop
      end
      note over A : a note
      == div ==
      ...
      |||
      A -> B : after
      @enduml
      """
    When it is laid out
    Then message 3 is numbered "3"
    And message 4 is numbered "4"
    And message 5 is numbered "5"
    And message 6 is numbered "6"

  # T21
  @renderer
  Scenario: Activation, creation and destruction consume no numbers
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      activate B
      B -> C : two
      deactivate B
      A -> B ++ : three
      B --> A -- : four
      create D
      A -> D : five
      destroy D
      A -> B : six
      @enduml
      """
    When it is laid out
    Then message 6 is numbered "6"

  # T22
  @renderer
  Scenario: The numbering carries across newpage
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B : one
      A -> B : two
      newpage
      A -> B : three
      @enduml
      """
    When it is laid out
    Then message 3 is numbered "3"

  # ---------------------------------------------- renderer: the format patterns

  # T24 row `0`
  @renderer
  Scenario: The pattern 0 draws the number in regular weight
    Given the diagram:
      """
      @startuml
      autonumber 5 "0"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "5"

  # T24 row `000`
  @renderer
  Scenario: Each 0 in the pattern is a zero-padded digit
    Given the diagram:
      """
      @startuml
      autonumber 5 "000"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "005"

  # T24 row `##`
  @renderer
  Scenario: A # in the pattern is an unpadded digit
    Given the diagram:
      """
      @startuml
      autonumber 5 "##"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "5"

  # T24 row `<b>[000]`; T7
  @renderer
  Scenario: Brackets and creole tags are literal to the pattern
    Given the diagram:
      """
      @startuml
      autonumber 1 "<b>[000]"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<b>[001]"
    And message 1 is numbered "[001]"

  # T24 row `<font color=red>0`
  @renderer
  Scenario: A font colour tag in the pattern colours the number
    Given the diagram:
      """
      @startuml
      autonumber 5 "<font color=red>0"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<font color=red>5"
    And message 1 is numbered "5"

  # T24 row `Msg 0:`
  @renderer
  Scenario: Letters in the pattern are literal
    Given the diagram:
      """
      @startuml
      autonumber 5 "Msg 0:"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "Msg 5:"

  # T24 row `Step `
  @renderer
  Scenario: A pattern with no digit character appends the number
    Given the diagram:
      """
      @startuml
      autonumber 5 "Step "
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "Step 5"

  # T28
  @renderer
  Scenario: A grouping pattern groups from a thousand
    Given the diagram:
      """
      @startuml
      autonumber 999 "#,##0"
      A -> B : one
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "999"
    And message 2 is numbered "1,000"

  # T24 row `0%`
  @renderer
  Scenario: A percent sign in the pattern multiplies by a hundred
    Given the diagram:
      """
      @startuml
      autonumber 5 "0%"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "500%"

  # T24 row `0.00`
  @renderer
  Scenario: A decimal point in the pattern prints fraction digits
    Given the diagram:
      """
      @startuml
      autonumber 5 "0.00"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "5.00"

  # T24 row `''0`
  @renderer
  Scenario: Two single quotes in the pattern print one
    Given the diagram:
      """
      @startuml
      autonumber 5 "''0"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "'5"

  # T25, T26
  @renderer
  Scenario: A hex colour in the pattern is eaten by the number
    Given the diagram:
      """
      @startuml
      autonumber 1 "<font color=#FF0000>0"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<font color=00001FF>"

  # T26
  @renderer
  Scenario: A quoted hex colour in the pattern survives
    Given the diagram:
      """
      @startuml
      autonumber 1 "<font color='#FF0000'>0"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<font color=#FF0000>1"

  # T25, T27
  @renderer
  Scenario: A digit inside a size tag joins the number and the number vanishes
    Given the diagram:
      """
      @startuml
      autonumber 1 "<size:20>0"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<size:201>"
    And message 1 is numbered ""

  # T25, T41
  @renderer
  Scenario: A dot after the closing tag joins the number inside the tag
    Given the diagram:
      """
      @startuml
      autonumber 1 "<b>0</b>."
      A -> B : y
      @enduml
      """
    When it is laid out
    Then message 1's number markup is "<b>1.</b>"

  # T44, D15
  @renderer
  Scenario: Grouping and decimal separators are en-US whatever the host locale
    Given the diagram:
      """
      @startuml
      autonumber 1234 "#,##0.00"
      A -> B : one
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "1,234.00"

  # T46 (a)
  @renderer
  Scenario: The number wraps past 2147483647 as a 32-bit integer, the minus outside the bold
    Given the diagram:
      """
      @startuml
      autonumber 2147483647
      A -> B : one
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "2147483647"
    And message 2 is numbered "-2147483648"
    And message 2's number markup is "-<b>2147483648</b>"

  # T46 (b)
  @renderer
  Scenario: A wrapped negative number takes the pattern's negative subpattern
    Given the diagram:
      """
      @startuml
      autonumber 2147483647 "0;(0)"
      A -> B : one
      A -> B : two
      @enduml
      """
    When it is laid out
    Then message 1 is numbered "2147483647"
    And message 2 is numbered "(2147483648)"

  # ------------------------------------------------------------------ oracle

  # T6
  @oracle
  Scenario: The oracle resumes with the new step from the current value
    Given the diagram:
      """
      @startuml
      autonumber 10 10
      A -> B : one
      autonumber stop
      A -> B : stopped
      autonumber resume 3
      A -> B : two
      A -> B : three
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "𝟐𝟎 two"
    And the oracle's output contains "𝟐𝟑 three"

  # T8
  @oracle
  Scenario: The oracle prints a dotted number in plain digits in utxt
    Given the diagram:
      """
      @startuml
      autonumber 1.1.1
      A -> B : one
      autonumber inc B
      A -> B : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "1.1.1 one"
    And the oracle's output contains "1.2.1 two"

  # T23
  @oracle
  Scenario: The oracle numbers the same under teoz
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      autonumber 10 10 "<b>[00]"
      A -> B : one
      return r
      A -> A : self
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "[20] r"
    And the oracle's output contains "[30] self"

  # T43
  @oracle
  Scenario: A teoz & pair takes two numbers
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      autonumber
      A -> B : one
      & A -> C : two
      A -> B : three
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "𝟐 two"
    And the oracle's output contains "𝟑 three"

  # T43
  @oracle
  Scenario: A multicast message takes one number
    Given the diagram:
      """
      @startuml
      autonumber
      A -> B & C : multi
      A -> B : after
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "𝟏 multi"
    And the oracle's output contains "𝟐 after"

  # T29
  @oracle
  Scenario: %autonumber% in a label is the message's own number without its bold tags
    Given the diagram:
      """
      @startuml
      autonumber 7
      A -> B : two [%autonumber%]
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "𝟕 two [7]"

  # T30
  @oracle
  Scenario: %autonumber% in a note is the last number handed out
    Given the diagram:
      """
      @startuml
      autonumber 1 "<b>[00]"
      A -> B : one
      note right : after [%autonumber%]
      A -> B : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "after [[01]]"

  # T34
  @oracle
  Scenario: The oracle needs no space between autonumber and its start value
    Given the diagram:
      """
      @startuml
      autonumber10
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "𝟏𝟎 one"

  # T4
  @oracle
  Scenario: The oracle accepts typographic quotes around a format
    Given the diagram:
      """
      @startuml
      autonumber 1 “[0]”
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "[1] one"

  # T35a
  @oracle
  Scenario: The oracle rejects a format with no space before it
    Given the diagram:
      """
      @startuml
      autonumber"0"
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # T35b
  @oracle
  Scenario: The oracle rejects a third number
    Given the diagram:
      """
      @startuml
      autonumber 1 1 1
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # T35d
  @oracle
  Scenario: The oracle rejects resume with no space before its increment
    Given the diagram:
      """
      @startuml
      autonumber
      autonumber stop
      autonumber resume5
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 4

  # T35f
  @oracle
  Scenario: The oracle rejects a start value ending in a separator
    Given the diagram:
      """
      @startuml
      autonumber 1.
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # T35i
  @oracle
  Scenario: The oracle rejects inc with more than one letter
    Given the diagram:
      """
      @startuml
      autonumber 1.1
      autonumber inc AB
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 3

  # T36
  @oracle
  Scenario: The oracle refuses an invalid pattern by name
    Given the diagram:
      """
      @startuml
      autonumber 1 "0.0.0"
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Error in pattern"

  # T37
  @oracle
  Scenario: The oracle crashes on a message after resume with no prior start
    Given the diagram:
      """
      @startuml
      autonumber resume
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # T38
  @oracle
  Scenario: The oracle crashes on inc with no prior start
    Given the diagram:
      """
      @startuml
      autonumber inc
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # T39
  @oracle
  Scenario: The oracle crashes on inc past the last component
    Given the diagram:
      """
      @startuml
      autonumber 1.1
      A -> B : one
      autonumber inc C
      A -> B : two
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # T40
  @oracle
  Scenario: autonumber -1 stops the diagram being a sequence diagram
    Given the diagram:
      """
      @startuml
      autonumber -1
      A -> B : one
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "│autonumber│"
