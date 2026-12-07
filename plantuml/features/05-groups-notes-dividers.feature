# Area 05 of ../formal-spec/: groups, references, notes, dividers,
# delays, gaps and pages.
#
# Transcript numbers (T<n>) are those of
# ../formal-spec/05-groups-notes-dividers.md, measured under PlantUML
# 1.2026.3. Element numbers count every element PlantUML.parse emits
# (messages, notes, groups, dividers, declarations, unsupported lines);
# message numbers count only messages. Both are 1-based. Line numbers
# count the source from @startuml as line 1, which is how the oracle
# numbers them too.
#
# A scenario tagged @differs asserts what burl does today where it
# departs from the oracle; the spec's "Where burl differs" table names
# the departure (D<n>) and says whether it is deliberate.

Feature: Groups, notes, dividers, delays, gaps and references

  # ---------------------------------------------------------------- groups

  # CONFORMANCE: "Seven opening keywords" -- `reads every group-opening keyword`
  @parser
  Scenario: alt opens a group labelled by the rest of the line
    # T1
    Given the diagram:
      """
      @startuml
      alt A1
      A -> B : m1
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a alt labelled "A1"

  @parser
  Scenario: opt opens a group
    # T1
    Given the diagram:
      """
      @startuml
      opt O1
      A -> B : m2
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a opt labelled "O1"

  @parser
  Scenario: loop opens a group
    # T1
    Given the diagram:
      """
      @startuml
      loop L1
      A -> B : m3
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a loop labelled "L1"

  @parser
  Scenario: par opens a group
    # T1
    Given the diagram:
      """
      @startuml
      par P1
      A -> B : m4
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a par labelled "P1"

  @parser
  Scenario: par2 is a keyword of its own, not par followed by a 2
    # T1, T2
    Given the diagram:
      """
      @startuml
      par2 P2
      A -> B : m5
      else
      A -> C : m6
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a par2 labelled "P2"

  @parser
  Scenario: break opens a group
    # T1
    Given the diagram:
      """
      @startuml
      break B1
      A -> B : m6
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a break labelled "B1"

  @parser
  Scenario: critical opens a group
    # T1
    Given the diagram:
      """
      @startuml
      critical C1
      A -> B : m7
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a critical labelled "C1"

  @parser
  Scenario: group opens a group
    # T1
    Given the diagram:
      """
      @startuml
      group G1
      A -> B : m8
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a group labelled "G1"

  @oracle
  Scenario: the default engine draws no frame for par2 and puts its branches side by side
    # T2
    Given the diagram:
      """
      @startuml
      par2 P2
      A -> B : m5
      else
      A -> C : m6
      end
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 2 of 05-groups-notes-dividers.md

  # CONFORMANCE: "A group's label is free text" -- `reads every group-opening keyword`
  @parser
  Scenario: a group label is free text, not a count
    # T8
    Given the diagram:
      """
      @startuml
      loop 1000 times
      A -> B : m1
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a loop labelled "1000 times"

  @parser
  Scenario: group keywords are case-insensitive
    # T10
    Given the diagram:
      """
      @startuml
      ALT upper
      A -> B : m1
      ELSE Other
      A -> B : m2
      End
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a alt labelled "upper"

  @parser
  Scenario: a bare group keyword has no label
    # T7
    Given the diagram:
      """
      @startuml
      loop
      A -> B : m2
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 has no label

  @oracle
  Scenario: a bare group is drawn with the header group
    # T7
    Given the diagram:
      """
      @startuml
      group
      A -> B : m1
      end
      loop
      A -> B : m2
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "GROUP"

  @oracle
  Scenario: a keyword run into its label is a syntax error
    # T11
    Given the diagram:
      """
      @startuml
      loop1000
      A -> B : m1
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 2

  @parser
  Scenario: a keyword run into its label is unsupported
    # T11
    Given the diagram:
      """
      @startuml
      loop1000
      A -> B : m1
      end
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "loop1000"

  # CONFORMANCE: "group Label [second] draws a second label" -- `reads a group's bracketed second label`
  @parser
  Scenario: group splits a trailing bracket off as its second label
    # T5
    Given the diagram:
      """
      @startuml
      group My Title [second label]
      A -> B : m1
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 has second label "second label"

  @oracle
  Scenario: only group splits a bracket off; on alt the bracket stays in the label
    # T6
    Given the diagram:
      """
      @startuml
      group [only bracket]
      A -> B : m1
      end
      alt label [bracket on alt]
      A -> B : m2
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "label [bracket on alt]"

  @parser
  Scenario: a trailing bracket on alt stays in the label
    # T6; D5
    Given the diagram:
      """
      @startuml
      alt label [bracket on alt]
      A -> B : m2
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a alt labelled "label [bracket on alt]"

  @oracle
  Scenario: colours after a group keyword are not part of its label
    # T9
    Given the diagram:
      """
      @startuml
      alt #pink coloured
      A -> B : m1
      end
      alt#gold #lightblue two colours
      A -> B : m2
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 9 of 05-groups-notes-dividers.md

  @parser
  Scenario: a colour after the keyword is not part of the label
    # T9; D4
    Given the diagram:
      """
      @startuml
      alt #pink coloured
      A -> B : m1
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a alt labelled "coloured"

  # CONFORMANCE: "else separates branches, and may repeat" -- `reads every group-opening keyword`
  @parser
  Scenario: else carries its label
    # T4
    Given the diagram:
      """
      @startuml
      alt first
      A -> B : m1
      else second
      A -> B : m2
      else
      A -> B : m3
      end
      @enduml
      """
    When it is parsed
    Then the else at element 3 is labelled "second"

  @parser
  Scenario: else may have no label
    # T4
    Given the diagram:
      """
      @startuml
      alt first
      A -> B : m1
      else second
      A -> B : m2
      else
      A -> B : m3
      end
      @enduml
      """
    When it is parsed
    Then the else at element 5 has no label

  @oracle
  Scenario: also is a branch separator, the same as else
    # T4
    Given the diagram:
      """
      @startuml
      alt first
      A -> B : m1
      else second
      A -> B : m2
      else
      A -> B : m3
      also fourth
      A -> B : m4
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "[fourth]"

  @parser
  Scenario: also is else
    # T4; D1
    Given the diagram:
      """
      @startuml
      alt first
      A -> B : m1
      also fourth
      A -> B : m4
      end
      @enduml
      """
    When it is parsed
    Then element 3 is a GroupElse
    And the else at element 3 is labelled "fourth"
    And it is renderable

  # CONFORMANCE: "and is not a keyword" -- `refuses and as a par separator, because the reference implementation does`
  @oracle
  Scenario: and between par branches is a syntax error
    # T25
    Given the diagram:
      """
      @startuml
      par
      A -> B : m1
      and
      A -> C : m2
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 4

  @parser
  Scenario: and between par branches is refused by name
    # T25
    Given the diagram:
      """
      @startuml
      par
      A -> B : m1
      and
      A -> C : m2
      end
      @enduml
      """
    When it is parsed
    Then it is refused naming "and"

  # CONFORMANCE: "end group, end note, end box, end title are all accepted" -- `accepts end group as well as a bare end`
  @parser
  Scenario: end group closes a group
    # T12
    Given the diagram:
      """
      @startuml
      alt one
      A -> B : m1
      end group
      @enduml
      """
    When it is parsed
    Then element 3 is a GroupEnd

  @oracle
  Scenario: end followed by any words still closes the group
    # T12
    Given the diagram:
      """
      @startuml
      alt one
      A -> B : m1
      end group
      loop two
      A -> B : m2
      end alt
      opt three
      A -> B : m3
      end whatever words
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  @parser
  Scenario: end followed by arbitrary words closes a group
    # T12; D6
    Given the diagram:
      """
      @startuml
      opt three
      A -> B : m3
      end whatever words
      @enduml
      """
    When it is parsed
    Then element 3 is a GroupEnd
    And it is renderable

  @oracle
  Scenario: end note with a group open closes the group
    # T94
    Given the diagram:
      """
      @startuml
      alt open
      A -> B : m1
      end note
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 94 of 05-groups-notes-dividers.md

  @parser
  Scenario: end note closes an open group
    # T94; D6
    Given the diagram:
      """
      @startuml
      alt open
      A -> B : m1
      end note
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then element 3 is a GroupEnd
    And it is renderable

  @oracle
  Scenario: partition opens a group
    # T26
    Given the diagram:
      """
      @startuml
      partition Part1
      A -> B : m1
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "PARTITION"

  @parser
  Scenario: partition opens a group
    # T26; D2
    Given the diagram:
      """
      @startuml
      partition Part1
      A -> B : m1
      end
      @enduml
      """
    When it is parsed
    Then the group at element 1 is a partition labelled "Part1"
    And it is renderable

  @oracle
  Scenario: an ampersand group starts level with the group before it under teoz
    # T27
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      group g1
      A -> B : m1
      end
      & group g2
      C -> D : m2
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output matches transcript 27 of 05-groups-notes-dividers.md

  @oracle
  Scenario: an empty group is drawn
    # T17
    Given the diagram:
      """
      @startuml
      A -> B : m1
      alt empty
      end
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "ALT"

  @oracle
  Scenario: a diagram with groups and no participants is refused
    # T28
    Given the diagram:
      """
      @startuml
      opt
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # --------------------------------------------------------- the group fold

  # CONFORMANCE: "Groups nest" -- not yet
  @renderer
  Scenario: a group encloses every message between its start and its end
    # T13
    Given the diagram:
      """
      @startuml
      alt outer
      A -> B : m1
      loop inner
      B -> C : m2
      end
      A -> B : m3
      else other
      opt deep
      C -> A : m4
      end
      end
      @enduml
      """
    When it is laid out
    Then the group at element 1 encloses messages 1 to 4

  @renderer
  Scenario: a group opened inside another is nested in it
    # T13
    Given the diagram:
      """
      @startuml
      alt outer
      A -> B : m1
      loop inner
      B -> C : m2
      end
      A -> B : m3
      else other
      opt deep
      C -> A : m4
      end
      end
      @enduml
      """
    When it is laid out
    Then the group at element 3 is nested in the group at element 1

  @renderer
  Scenario: the first end after a nested start closes the nested group
    # T13
    Given the diagram:
      """
      @startuml
      alt outer
      A -> B : m1
      loop inner
      B -> C : m2
      end
      A -> B : m3
      else other
      opt deep
      C -> A : m4
      end
      end
      @enduml
      """
    When it is laid out
    Then the group at element 3 encloses messages 2 to 2

  @renderer
  Scenario: else belongs to the innermost group open at that point
    # T13
    Given the diagram:
      """
      @startuml
      alt outer
      A -> B : m1
      loop inner
      B -> C : m2
      end
      A -> B : m3
      else other
      opt deep
      C -> A : m4
      end
      end
      @enduml
      """
    When it is laid out
    Then the else at element 7 belongs to the group at element 1

  @renderer
  Scenario: else is legal in a loop, not only in alt
    # T14
    Given the diagram:
      """
      @startuml
      loop every item
      A -> B : m1
      else on failure
      A -> B : m2
      end
      @enduml
      """
    When it is laid out
    Then the else at element 3 belongs to the group at element 1

  # CONFORMANCE: "An unclosed group is not an error to the oracle" -- not yet
  @oracle
  Scenario: an unclosed group is not an error
    # T18
    Given the diagram:
      """
      @startuml
      alt never closed
      A -> B : m1
      loop also open
      B -> A : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  @oracle
  Scenario: the default engine of 1.2026.3 draws no frame for an unclosed group
    # T18
    Given the diagram:
      """
      @startuml
      alt never closed
      A -> B : m1
      loop also open
      B -> A : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output does not contain "ALT"

  @oracle
  Scenario: teoz draws an unclosed group to the end of the diagram
    # T20
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      alt never closed
      A -> B : m1
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "[never closed]"

  @parser
  Scenario: an unclosed group does not stop a diagram being renderable
    # T18
    Given the diagram:
      """
      @startuml
      alt never closed
      A -> B : m1
      loop also open
      B -> A : m2
      @enduml
      """
    When it is parsed
    Then it is renderable

  @renderer
  Scenario: a group left open at the end is not closed
    # T18, T20
    Given the diagram:
      """
      @startuml
      alt never closed
      A -> B : m1
      loop also open
      B -> A : m2
      @enduml
      """
    When it is laid out
    Then the group at element 1 is not closed

  @renderer
  Scenario: a group left open at the end encloses everything after its start
    # T20; the spec adopts teoz's behaviour (fold step 6)
    Given the diagram:
      """
      @startuml
      alt never closed
      A -> B : m1
      loop also open
      B -> A : m2
      @enduml
      """
    When it is laid out
    Then the group at element 1 encloses messages 1 to 2

  @oracle
  Scenario: a stray end is an error
    # T21
    Given the diagram:
      """
      @startuml
      A -> B : m1
      end
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports "Cannot create group" on line 3

  @parser
  Scenario: burl refuses a stray end
    # T21; D7
    Given the diagram:
      """
      @startuml
      A -> B : m1
      end
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "end"
    And it is not renderable

  @oracle
  Scenario: a stray else is an error
    # T22
    Given the diagram:
      """
      @startuml
      A -> B : m1
      else stray
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports "Cannot create group" on line 3

  @parser
  Scenario: burl refuses a stray else
    # T22; D7
    Given the diagram:
      """
      @startuml
      A -> B : m1
      else stray
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "else"
    And it is not renderable

  @oracle
  Scenario: else after its group has closed is an error
    # T23
    Given the diagram:
      """
      @startuml
      alt x
      A -> B : m1
      end
      else stray
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports "Cannot create group" on line 5

  @oracle
  Scenario: a stray end ref is a grouping end, and an error
    # T24
    Given the diagram:
      """
      @startuml
      A -> B : m1
      end ref
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports "Cannot create group" on line 3

  # ------------------------------------------------------------ references

  @oracle
  Scenario: ref over draws a reference frame
    # T29
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B : see other
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "REF"

  # CONFORMANCE: "`ref over` is read in both the forms the oracle accepts".
  # D11 refused it until Paul's ruling of 2026-10-04, "Read and draw it":
  # the oracle draws a labelled frame and resolves no other diagram.
  @parser
  Scenario: a one-line ref is read over the participants it names
    # T29; D11
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B : see other
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then element 2 is a Ref
    And the ref at element 2 is over A, B
    And the ref at element 2 reads:
      """
      see other
      """
    And there are 2 messages
    And it is renderable

  @parser
  Scenario: a block ref loses only the indentation its lines share
    # S13: `removeEmptyColumns`, the rule T99 measured on a note; T30 is the even-indent case
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B
        line one
          line two
      end ref
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then the ref at element 2 reads:
      """
      line one
        line two
      """
    And it is renderable

  @parser
  Scenario: a ref names each participant once, in the order first written
    # T35; S11
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      participant D
      ref over A, D : spans all four
      ref over B, B, C : duplicate
      @enduml
      """
    When it is parsed
    Then the ref at element 5 is over A, D
    And the ref at element 6 is over B, C

  @parser
  Scenario: burl creates a participant a ref names
    # T33; S10
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, C : C is new
      @enduml
      """
    When it is parsed
    Then the participants are ordered A, B, C

  @parser
  Scenario: a ref's glued colour is read
    # T32; G11
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref#pink over A, B : tinted
      @enduml
      """
    When it is parsed
    Then the ref at element 2 has colour "#pink"

  @renderer
  Scenario: an arrow note after a ref attaches to the ref
    # T97; S14, S20
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B : a ref
      note right : on the ref
      @enduml
      """
    When it is laid out
    Then the note at element 3 is attached to element 2

  @oracle
  Scenario: a multi-line ref ends at end ref
    # T30
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B
        line one
        line two
      end ref
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "line two"

  @oracle
  Scenario: a bare end also closes a multi-line ref
    # T34
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B
        bare end closes it
      end
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "m2"

  @parser
  Scenario: burl closes a multi-line ref on a bare end and keeps what follows
    # T34; D12
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B
        bare end closes it
      end
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then there are 2 messages
    And element 2 is a Ref
    And the ref at element 2 reads:
      """
      bare end closes it
      """
    And it is renderable

  @oracle
  Scenario: a ref spans every column between the ones it names
    # T35
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      participant D
      ref over A, D : spans all four
      ref over B, B, C : duplicate
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 35 of 05-groups-notes-dividers.md

  @oracle
  Scenario: a ref creates a participant it names
    # T33
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, C : C is new
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: A, B, C

  @oracle
  Scenario: ref without over is a syntax error
    # T37
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref A, B : no over
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  @oracle
  Scenario: an unclosed multi-line ref is a syntax error on its first line
    # T38
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ref over A, B
        never closed
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  # ----------------------------------------------------------------- notes

  # CONFORMANCE: "Six placements" -- `reads every note placement`
  @parser
  Scenario: note left of names the participant it sits beside
    # T40
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A : on the left
      note right of B : on the right
      note over A : over A
      @enduml
      """
    When it is parsed
    Then the note at element 2 is placed left "A"

  @parser
  Scenario: note right of names the participant it sits beside
    # T40
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A : on the left
      note right of B : on the right
      note over A : over A
      @enduml
      """
    When it is parsed
    Then the note at element 3 is placed right "B"

  @parser
  Scenario: note over one participant
    # T40
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A : on the left
      note right of B : on the right
      note over A : over A
      @enduml
      """
    When it is parsed
    Then the note at element 4 is placed over "A"

  @parser
  Scenario: note over two participants names both ends
    # T41
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> C : m1
      note over A, C : spans A to C
      note over C, A : reversed
      @enduml
      """
    When it is parsed
    Then the note at element 5 is placed over "A" and "C"

  # CONFORMANCE: "note over X, Y spans the columns between X and Y as well" -- not yet
  @renderer
  Scenario: note over two participants spans the columns between them
    # T41
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> C : m1
      note over A, C : spans A to C
      note over C, A : reversed
      @enduml
      """
    When it is laid out
    Then the note at element 5 spans columns "A" to "C"

  @renderer
  Scenario: note over two participants written in reverse spans the same columns
    # T41
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> C : m1
      note over A, C : spans A to C
      note over C, A : reversed
      @enduml
      """
    When it is laid out
    Then the note at element 6 spans columns "A" to "C"

  @oracle
  Scenario: note over three participants is a syntax error
    # T49
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A, B, C : three
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  @parser
  Scenario: burl refuses note over three participants
    # T49; D14
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A, B, C : three
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "note"
    And participant "C" does not exist

  @oracle
  Scenario: note over with no participant is a syntax error
    # T93
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over : no participant
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  @parser
  Scenario: burl refuses note over with no participant
    # T93; D24
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over : no participant
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "note"

  # CONFORMANCE: "A note with no : runs until end note" -- `reads a multi-line note terminated by end note`
  @parser
  Scenario: a note with no colon runs until end note
    # T42
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note right of B
        line one
        line two
      end note
      @enduml
      """
    When it is parsed
    Then the note at element 2 reads:
      """
      line one
      line two
      """

  @parser
  Scenario: endnote without a space closes a note
    # T53
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
        closed without a space
      endnote
      hnote over B
        hexagon closed by end note
      end note
      rnote over A
        rectangle closed by end rnote
      end rnote
      @enduml
      """
    When it is parsed
    Then the note at element 2 reads:
      """
      closed without a space
      """

  @parser
  Scenario: an hnote may be closed by end note
    # T53
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
        closed without a space
      endnote
      hnote over B
        hexagon closed by end note
      end note
      rnote over A
        rectangle closed by end rnote
      end rnote
      @enduml
      """
    When it is parsed
    Then the note at element 3 reads:
      """
      hexagon closed by end note
      """

  @oracle
  Scenario: an unclosed note is a syntax error on its first line
    # T63
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A
        never closed
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  @parser
  Scenario: an unclosed note leaves the diagram unrenderable
    # T63
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A
        never closed
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # CONFORMANCE: "hnote is a hexagon and rnote is a rectangle" -- `reads hnote and rnote as note shapes`
  @parser
  Scenario: hnote is a hexagon
    # T43
    Given the diagram:
      """
      @startuml
      A -> B : m1
      hnote over A : hexagon
      rnote over B : rectangle
      @enduml
      """
    When it is parsed
    Then the note at element 2 is a hexagon

  @parser
  Scenario: rnote is a rectangle
    # T43
    Given the diagram:
      """
      @startuml
      A -> B : m1
      hnote over A : hexagon
      rnote over B : rectangle
      @enduml
      """
    When it is parsed
    Then the note at element 3 is a rectangle

  @oracle
  Scenario: only svg separates the three note shapes
    # T43
    Given the diagram:
      """
      @startuml
      A -> B : m1
      hnote over A : hexagon
      rnote over B : rectangle
      @enduml
      """
    When it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 43 of 05-groups-notes-dividers.md

  # CONFORMANCE: "A note may carry a background colour before its :" -- `reads a note's background colour without acting on it`
  @parser
  Scenario: a note records its background colour
    # T44
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A #pink : coloured
      note over B #99FF99 : hex coloured
      @enduml
      """
    When it is parsed
    Then the note at element 2 has colour "#pink"

  # CONFORMANCE: "A note may name a participant that does not exist yet" -- `reads every note placement`
  @parser
  Scenario: a note creates a participant it names
    # T48
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of X : X is new
      @enduml
      """
    When it is parsed
    Then participant "X" exists

  @oracle
  Scenario: a note's new participant goes at the right
    # T48
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of X : X is new
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: A, B, X

  @parser
  Scenario: a note may come before any message
    # T47
    Given the diagram:
      """
      @startuml
      note over A : before any message
      A -> B : m1
      @enduml
      """
    When it is parsed
    Then element 1 is a Note

  @parser
  Scenario: note left with no participant is placed against the previous message
    # T45
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left : left of arrow
      B -> A : m2
      note right : right of arrow
      @enduml
      """
    When it is parsed
    Then the note at element 2 is placed left with no participant

  @renderer
  Scenario: an arrow note attaches to the message before it
    # T45
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left : left of arrow
      B -> A : m2
      note right : right of arrow
      @enduml
      """
    When it is laid out
    Then the note at element 4 is attached to element 3

  @renderer
  Scenario: an arrow note looks back past a divider to the message
    # T95
    Given the diagram:
      """
      @startuml
      A -> B : m1
      == divider ==
      note right : after a divider
      @enduml
      """
    When it is laid out
    Then the note at element 3 is attached to element 1

  @renderer
  Scenario: an arrow note after end attaches to the end of the group
    # T59
    Given the diagram:
      """
      @startuml
      alt x
      A -> B : m1
      end
      note left : on the end of a group
      note over A : after the group
      @enduml
      """
    When it is laid out
    Then the note at element 4 is attached to element 3

  @oracle
  Scenario: an arrow note after else is accepted and not drawn
    # T102
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      alt x
      A -> B : m1
      else y
      note right : NOTEONELSE
      A -> B : m2
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output does not contain "NOTEONELSE"

  # deliberate: the oracle attaches the note to the else and draws
  # nothing (S20, T102); burl refuses it by name rather than keep a line
  # that would vanish (Paul, 2026-10-04: "Refuse it by name").
  @parser @differs
  Scenario: burl refuses an arrow note after else, which the oracle drops
    # T102; D32
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      alt x
      A -> B : m1
      else y
      note right : NOTEONELSE
      A -> B : m2
      end
      @enduml
      """
    When it is parsed
    Then line 7 is unsupported as "note"
    And it is not renderable

  @renderer
  Scenario: an arrow note with nothing before it attaches to nothing
    # T46
    Given the diagram:
      """
      @startuml
      note left : nothing to attach to
      A -> B : m1
      @enduml
      """
    When it is laid out
    Then the note at element 1 is attached to nothing

  @oracle
  Scenario: an arrow note with nothing before it is dropped without an error
    # T46
    Given the diagram:
      """
      @startuml
      note left : nothing to attach to
      A -> B : m1
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output does not contain "nothing to attach to"

  @oracle
  Scenario: notes attach to found and lost messages
    # T55
    Given the diagram:
      """
      @startuml
      [-> A : found
      note left : on a found message
      A ->] : lost
      note right : on a lost message
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "on a lost message"

  @oracle
  Scenario: several arrow notes on one message are all drawn
    # T67
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left : first on m1
      note left : second on m1
      note right : third on m1
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle's output contains "first on m1"

  @oracle
  Scenario: note top and note bottom are accepted
    # T60
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note top : top of arrow
      note bottom : bottom of arrow
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  @parser
  Scenario: note top is an arrow note
    # T60; D22
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note top : top of arrow
      @enduml
      """
    When it is parsed
    Then element 2 is a Note
    And it is renderable

  @oracle
  Scenario: note across spans every participant
    # T50
    Given the diagram:
      """
      @startuml
      A -> B : m1
      B -> C : m2
      note across : across everything
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "across everything"

  @parser
  Scenario: note across is a note
    # T50; D15
    Given the diagram:
      """
      @startuml
      A -> B : m1
      B -> C : m2
      note across : across everything
      @enduml
      """
    When it is parsed
    Then element 3 is a Note
    And it is renderable

  @oracle
  Scenario: the misspelling accross is refused by name
    # T51
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note accross : misspelt
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports "Use 'across' instead of 'accross'" on line 3

  @oracle
  Scenario: two spaces after of in a one-line note make the oracle read a class diagram
    # T52
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of  A : two spaces after of
      @enduml
      """
    When it is syntax-checked by the oracle
    Then the oracle's output contains "CLASS"

  # Paul ruled 2026-10-05 (open question 4): refuse by name. The oracle
  # has no sequence command for the line and draws a class diagram (T52);
  # only the one-line form takes exactly one character after `of`.
  @parser
  Scenario: burl refuses two spaces after of in a one-line note
    # T52; D16
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of  A : two spaces after of
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "note"

  @parser
  Scenario: burl reads two spaces after of in a block note's opener
    # T115; D16: the block form is `of[%s]+`
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of  A
      body
      end note
      @enduml
      """
    When it is parsed
    Then the note at element 2 is placed left "A"

  @oracle
  Scenario: of is optional in a participant note
    # T92
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left A : no of
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 92 of 05-groups-notes-dividers.md

  @oracle
  Scenario: a note cannot be placed on the diagram's edge
    # T54
    Given the diagram:
      """
      @startuml
      [-> A : m1
      note left of [ : on the edge
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  @parser
  Scenario: burl refuses a note on the diagram's edge
    # T54; D17
    Given the diagram:
      """
      @startuml
      [-> A : m1
      note left of [ : on the edge
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "note"

  @oracle
  Scenario: a leading slash merges a note onto the previous note's row
    # T56
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A : first
      / note right of B : merged
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 56 of 05-groups-notes-dividers.md

  @parser
  Scenario: a leading slash merges a note onto the previous note's row
    # T56; D18
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note left of A : first
      / note right of B : merged
      @enduml
      """
    When it is parsed
    Then the note at element 3 is placed right "B"
    And it is renderable

  @oracle
  Scenario: a note stereotype does not become part of a participant name
    # T57
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A <<warn>> : stereotyped
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: A, B

  @parser
  Scenario: a note stereotype is not part of the participant name
    # T57; D19
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A <<warn>> : stereotyped
      @enduml
      """
    When it is parsed
    Then there are 2 participants
    And the note at element 2 is placed over "A"

  @oracle
  Scenario: a one-line note with empty text is drawn, and the diagram continues
    # T58
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A :
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "m2"

  @parser
  Scenario: a one-line note with empty text is a note, and the diagram continues
    # T58; D20
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A :
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then there are 2 messages
    And element 2 is a Note
    And it is renderable

  @oracle
  Scenario: a block note with no body lines draws nothing
    # T96
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
      end note
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 96 of 05-groups-notes-dividers.md

  # deliberate: the parser records every note line it is given; that a
  # note with no lines is not drawn (S27, D21) is the renderer's to honour.
  @parser @differs
  Scenario: burl keeps a block note with no body lines as an empty note
    # T96; D21
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
      end note
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then element 2 is a Note

  @oracle
  Scenario: a newline escape in a one-line note breaks the line
    # T65
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note right of A : first\nsecond
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 65 of 05-groups-notes-dividers.md

  @oracle
  Scenario: two spaces between end and note do not close a note
    # T98
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
        body
      end  note
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  @parser
  Scenario: end with two spaces before note does not close a note
    # T98; D30
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
        body
      end  note
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "note"
    And it is not renderable

  @oracle
  Scenario: a block note loses only the indentation its lines share
    # T99
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
          four
        two
      end note
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 99 of 05-groups-notes-dividers.md

  @parser
  Scenario: a block note keeps the indentation its lines do not share
    # T99; D31
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
          four
        two
      end note
      @enduml
      """
    When it is parsed
    Then the note at element 2 reads:
      """
        four
      two
      """

  # -------------------------------------------------------------- dividers

  # CONFORMANCE: "== text == is a divider across every lifeline" -- `reads a == divider and its text`
  @parser
  Scenario: a divider reads the text between its equals signs
    # T68
    Given the diagram:
      """
      @startuml
      A -> B : m1
      == spaced ==
      A -> B : m2
      ==tight==
      A -> B : m3
      @enduml
      """
    When it is parsed
    Then the divider at element 2 reads "spaced"

  @parser
  Scenario: a divider needs no spaces inside its equals signs
    # T68
    Given the diagram:
      """
      @startuml
      A -> B : m1
      == spaced ==
      A -> B : m2
      ==tight==
      A -> B : m3
      @enduml
      """
    When it is parsed
    Then the divider at element 4 reads "tight"

  @parser
  Scenario: four equals signs are a divider with no text
    # T69
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ====
      A -> B : m2
      == a == b ==
      A -> B : m3
      ===x===
      @enduml
      """
    When it is parsed
    Then the divider at element 2 has no text

  @parser
  Scenario: a divider's text may contain equals signs
    # T69
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ====
      A -> B : m2
      == a == b ==
      A -> B : m3
      ===x===
      @enduml
      """
    When it is parsed
    Then the divider at element 4 reads "a == b"

  @oracle
  Scenario: extra equals signs belong to the divider's text
    # T69
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ====
      A -> B : m2
      == a == b ==
      A -> B : m3
      ===x===
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "=x="

  @parser
  Scenario: burl keeps extra equals signs in a divider's text
    # T69; D26
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ===x===
      @enduml
      """
    When it is parsed
    Then the divider at element 2 reads "=x="

  @oracle
  Scenario: an opening == with no closing == is a syntax error
    # T70
    Given the diagram:
      """
      @startuml
      A -> B : m1
      == unbalanced
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 3

  @parser
  Scenario: an opening == with no closing == is unsupported
    # T70
    Given the diagram:
      """
      @startuml
      A -> B : m1
      == unbalanced
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "=="

  @oracle
  Scenario: a diagram holding only a divider is refused
    # T72
    Given the diagram:
      """
      @startuml
      == only a divider ==
      @enduml
      """
    When it is run through the oracle
    Then the oracle reports a syntax error on line 2

  @parser
  Scenario: burl refuses a diagram holding only a divider as empty
    # T72; D10, fixed by lane 01 (its D4): no participants, no sequence diagram
    Given the diagram:
      """
      @startuml
      == only a divider ==
      @enduml
      """
    When it is parsed
    Then it is refused naming "empty diagram"
    And it is not renderable

  @oracle
  Scenario: a divider inside a group is drawn across the whole diagram
    # T15
    Given the diagram:
      """
      @startuml
      alt x
      A -> B : m1
      == inside ==
      ...
      A -> B : m2
      end
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 15 of 05-groups-notes-dividers.md

  # ---------------------------------------------------------------- delays

  # CONFORMANCE: "... is a delay, and ...text... a labelled one" -- `reads ... as a delay, with or without text`
  @parser
  Scenario: three dots are a delay
    # T74
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ...
      A -> B : m2
      ...five minutes later...
      A -> B : m3
      @enduml
      """
    When it is parsed
    Then the spacer at element 2 is a delay

  @parser
  Scenario: a delay may carry text between two sets of three dots
    # T74
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ...
      A -> B : m2
      ...five minutes later...
      A -> B : m3
      @enduml
      """
    When it is parsed
    Then the delay at element 4 reads "five minutes later"

  @parser
  Scenario: a delay's text may contain three dots
    # T79
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ...a...b...
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then the delay at element 2 reads "a...b"

  @oracle
  Scenario: the Unicode ellipsis is a delay
    # T75
    Given the diagram:
      """
      @startuml
      A -> B : m1
      …
      A -> B : m2
      …unicode label…
      A -> B : m3
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output contains "unicode label"

  @parser
  Scenario: burl reads the Unicode ellipsis as a delay
    # T75; D27
    Given the diagram:
      """
      @startuml
      A -> B : m1
      …
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then the spacer at element 2 is a delay
    And it is renderable

  @oracle
  Scenario: four dots make the oracle read a description diagram
    # T76
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ....
      A -> B : m2
      @enduml
      """
    When it is syntax-checked by the oracle
    Then the oracle's output contains "DESCRIPTION"

  @parser
  Scenario: four dots are unsupported
    # T76
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ....
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "...."

  # ------------------------------------------------------------------ gaps

  # CONFORMANCE: "||| is vertical space, and ||42|| is 42 pixels of it" -- `reads both vertical-gap forms, bare and with a pixel count`
  @parser
  Scenario: three pipes are a gap
    # T81
    Given the diagram:
      """
      @startuml
      A -> B : m1
      |||
      A -> B : m2
      ||45||
      A -> B : m3
      @enduml
      """
    When it is parsed
    Then the spacer at element 2 is a gap

  @parser
  Scenario: a number between the pipes is the gap in pixels
    # T81
    Given the diagram:
      """
      @startuml
      A -> B : m1
      |||
      A -> B : m2
      ||45||
      A -> B : m3
      @enduml
      """
    When it is parsed
    Then the spacer at element 4 is a gap of 45 pixels

  @oracle
  Scenario: a gap may close with a single pipe, or with any number of them
    # T82
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ||45|
      A -> B : m2
      ||||||
      A -> B : m3
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  @parser
  Scenario: burl reads a gap closed by a single pipe
    # T82; D28
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ||45|
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then the spacer at element 2 is a gap of 45 pixels
    And it is renderable

  @oracle
  Scenario: two pipes alone are refused
    # T83
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ||
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # ----------------------------------------------------------------- pages

  @oracle
  Scenario: newpage starts a new page
    # T85
    Given the diagram:
      """
      @startuml
      A -> B : m1
      newpage
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 85 of 05-groups-notes-dividers.md

  @parser
  Scenario: burl reads newpage as a page break between messages
    # T85; D29, read since Paul's 2026-10-04 ruling "Read it now"
    Given the diagram:
      """
      @startuml
      A -> B : m1
      newpage
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then element 2 is a Newpage
    And there are 2 messages
    And it is renderable

  @oracle
  Scenario: ignore newpage makes every later newpage a no-op
    # T87
    Given the diagram:
      """
      @startuml
      A -> B : m1
      ignore newpage
      newpage
      A -> B : m2
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 87 of 05-groups-notes-dividers.md

  @oracle
  Scenario: autonewpage is accepted and does nothing
    # T88
    Given the diagram:
      """
      @startuml
      autonewpage 1
      A -> B : m1
      A -> B : m2
      A -> B : m3
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 88 of 05-groups-notes-dividers.md

  @parser
  Scenario: burl reads autonewpage as a setting that draws nothing
    # T88; D29, read since plan 318 SEQPAGE (01 S19)
    Given the diagram:
      """
      @startuml
      autonewpage 1
      A -> B : m1
      @enduml
      """
    When it is parsed
    Then element 1 is a PageSetting
    And it is renderable

  # ------------------------------------------------------------------
  # The note keyword glued to its position word (G25, D33), and the
  # colour every note, group line and ref carries (G26, D34).
  # ------------------------------------------------------------------

  @parser
  Scenario: a note glued to its position word is read as a note
    # T106; D33
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      noteleft of A : n
      @enduml
      """
    When it is parsed
    Then the note at element 3 is placed left "A"
    And it is renderable

  @parser
  Scenario: glued note, hnote and rnote forms are notes
    # T106; D33
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      noteright of A : r
      noteover A : o
      hnoteleft of A : h
      rnoteleft of A : q
      @enduml
      """
    When it is parsed
    Then the note at element 3 is placed right "A"
    And the note at element 4 is placed over "A"
    And the note at element 5 is a hexagon
    And the note at element 6 is a rectangle
    And it is renderable

  @parser
  Scenario: a glued arrow note is placed against the message
    # T107; D33
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      noteleft : n
      @enduml
      """
    When it is parsed
    Then the note at element 3 is placed left with no participant
    And it is renderable

  @parser
  Scenario: glued across and over-two notes are notes
    # T107; D33
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      noteacross : a
      noteover A, B : n
      @enduml
      """
    When it is parsed
    Then element 3 is a Note
    And the note at element 4 is placed over "A" and "B"
    And it is renderable

  @parser
  Scenario: a glued block note is a note
    # T107; D33
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      noteleft of A
      n
      end note
      @enduml
      """
    When it is parsed
    Then the note at element 3 is placed left "A"
    And the note at element 3 reads:
      """
      n
      """
    And it is renderable

  @parser
  Scenario: the position word still needs a space after it
    # T108; D33
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      noteleftof A : n
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "noteleftof"

  @parser
  Scenario: a line beginning note that no note form matches is not a note
    # T108; D33
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      notebook -> A : x
      @enduml
      """
    When it is parsed
    Then message 2 goes from "notebook" to "A"
    And it is renderable

  @parser
  Scenario: a note with a colour the oracle does not know is refused
    # T109; D34
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      note left of A #yllow : y
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#yllow"
    And it is not renderable

  @parser
  Scenario: a note with malformed hex is refused
    # T109; D34
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      note left of A #12345Z : y
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#12345Z"

  @parser
  Scenario: an arrow note and a note over two check their colour
    # T109; D34
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      A -> B : m
      note left #yllow : y
      note over A, B #red-yllow : z
      @enduml
      """
    When it is parsed
    Then line 5 is unsupported as "#yllow"
    And line 6 is unsupported as "#red-yllow"

  @parser
  Scenario: a block note with a bad colour is refused with its body
    # T109, T113; D34. Both report the closer's line.
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      note left of A #yllow
      y
      end note
      A -> A : again
      @enduml
      """
    When it is parsed
    Then line 6 is unsupported as "#yllow"
    And element 4 is a Message
    And there are 2 messages

  @parser
  Scenario: a note block with no body lines is not checked for its colour
    # T113; D34. The oracle never makes such a note, so it never looks the colour up.
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      note left of A #yllow
      end note
      A -> A : again
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 2 messages

  @parser
  Scenario: a block ref with a bad colour is refused on its closer, an empty body included
    # T113; D34
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      ref#yllow over A
      end ref
      A -> A : again
      @enduml
      """
    When it is parsed
    Then line 5 is unsupported as "#yllow"
    And there are 2 messages

  @parser
  Scenario: a link on a note is recorded, on every note form
    # T114; D35
    Given the diagram:
      """
      @startuml
      A -> B : m
      note over A [[http://x.example/p]] : text
      note over A #pink [[http://x.example/q label]] : text
      hnote over A, B [[http://x.example/r]]
      text
      end note
      note left [[http://x.example/s]] : text
      @enduml
      """
    When it is parsed
    Then it is renderable
    And the note at element 2 has link "[[http://x.example/p]]"
    And the note at element 3 has link "[[http://x.example/q label]]"
    And the note at element 3 has colour "#pink"
    And the note at element 4 has link "[[http://x.example/r]]"
    And the note at element 4 reads:
      """
      text
      """
    And the note at element 5 has link "[[http://x.example/s]]"

  @parser
  Scenario: a note colour the oracle knows is kept, in any case or as hex
    # T109; D34 (controls)
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      note left of A #yellow : y
      note left of A #YELLOW : y
      note left of A #123456 : y
      @enduml
      """
    When it is parsed
    Then the note at element 3 has colour "#yellow"
    And the note at element 4 has colour "#YELLOW"
    And the note at element 5 has colour "#123456"
    And it is renderable

  @parser
  Scenario: a group opener with a colour the oracle does not know is refused alone
    # T110; D34. The end still closes it, so it is the only refusal.
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      alt #yllow x
      A -> B : m
      end
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#yllow"
    And element 5 is a GroupEnd
    And it is not renderable

  @parser
  Scenario: a colour glued to a group keyword is checked
    # T110; D34
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      alt#12345Z x
      A -> B : m
      end
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#12345Z"

  @parser
  Scenario: else and end check their colour
    # T110; D34
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      alt x
      A -> B : m
      else #yllow y
      A -> B : m
      end #yllow
      @enduml
      """
    When it is parsed
    Then line 6 is unsupported as "#yllow"
    And line 8 is unsupported as "#yllow"

  @parser
  Scenario: only the group's two colour slots are checked
    # T110; D34 (controls)
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      alt #yellow x
      A -> B : m
      end
      alt #red #yllow y
      A -> B : m
      end
      @enduml
      """
    When it is parsed
    Then the group at element 3 is a alt labelled "x"
    And the group at element 6 is a alt labelled "#yllow y"
    And it is renderable

  @parser
  Scenario: a ref with a colour the oracle does not know is refused
    # T111; D34
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      ref#yllow over A : r
      A -> B : m
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#yllow"
    And it is not renderable

  # Three notes with text "" that the oracle draws differently (D21):
  # the body-line count is what tells them apart.
  @parser
  Scenario: an empty one-line note has one body line
    # T112; D21
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A :
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then the note at element 2 reads:
      """
      """
    And the note at element 2 has 1 body line

  @parser
  Scenario: a block note with one blank line has one body line
    # T112; D21
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A

      end note
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then the note at element 2 reads:
      """
      """
    And the note at element 2 has 1 body line

  @parser
  Scenario: a block note with no body lines has none
    # T96, T112; D21
    Given the diagram:
      """
      @startuml
      A -> B : m1
      note over A
      end note
      A -> B : m2
      @enduml
      """
    When it is parsed
    Then the note at element 2 reads:
      """
      """
    And the note at element 2 has 0 body lines
