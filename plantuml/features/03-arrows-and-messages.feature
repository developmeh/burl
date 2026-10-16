# Area 03 of the formal specification: arrows and messages.
#
# Spec:   ../formal-spec/03-arrows-and-messages.md
# Oracle: PlantUML 1.2026.3 / 208af3a (every transcript Tn cited below)
# Java:   plantuml/plantuml @ 87fe16c0
#
# Those transcripts read 1.2026.3's classic SVG (its `<g class="message">`
# groups), so the scenarios that cite them run `as classic svg`: they
# evidence the parse, and the teoz picture the shard targets (1.2026.8) is
# held by F1, F2 and 08 (plan 318, the version switch, 2026-10-15).
#
# Numbering: "message <n>" counts messages only, 1-based, in source
# order. No scenario here numbers elements.
#
# Layout of this file: one @oracle scenario per probed form (T1-T159),
# in transcript order, then the @parser scenarios, the scenarios of the
# "Where burl differs" rows D1-D25 (@parser where the row was fixed,
# @differs where it is deliberate, @defect where it is open), the
# @renderer scenarios, one @unmeasured hypothesis, one measured one, and
# its @parser sibling.
#
# One step used here was added to ../features/README.md for this area:
# "message <n> has a <top|bottom> half head". "deactivates the target"
# is the README's `--` flag step, which acts on the SENDER (spec S4).

Feature: Arrows and messages
  A message line names two endpoints and an arrow between them. The
  arrow's dashes set the line style, its dressings set the heads, the
  terminators and the direction, and what follows the second endpoint
  sets activation, colour and the label.

  # T1
  @oracle
  Scenario: A one-dash arrow with > is a solid message with a filled head at the target
    Given the diagram:
      """
      @startuml
      A -> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 1 of 03-arrows-and-messages.md

  # T2
  @oracle
  Scenario: Two dashes make the line dotted
    Given the diagram:
      """
      @startuml
      A --> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 2 of 03-arrows-and-messages.md

  # T3
  @oracle
  Scenario: Three dashes are still dotted, not a third style
    Given the diagram:
      """
      @startuml
      A ---> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 3 of 03-arrows-and-messages.md

  # T4
  @oracle
  Scenario: A leading < makes the right-hand name the sender
    Given the diagram:
      """
      @startuml
      A <- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 4 of 03-arrows-and-messages.md

  # T5
  @oracle
  Scenario: A dotted leftward arrow keeps both the style and the reversal
    Given the diagram:
      """
      @startuml
      A <-- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 5 of 03-arrows-and-messages.md

  # T6
  @oracle
  Scenario: <-> draws a filled head at both ends
    Given the diagram:
      """
      @startuml
      A <-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 6 of 03-arrows-and-messages.md

  # T7
  @oracle
  Scenario: <--> is a dotted line with a filled head at both ends
    Given the diagram:
      """
      @startuml
      A <--> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 7 of 03-arrows-and-messages.md

  # T8
  @oracle
  Scenario: >> draws the open async head
    Given the diagram:
      """
      @startuml
      A ->> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 8 of 03-arrows-and-messages.md

  # T9
  @oracle
  Scenario: -->> is a dotted line with the open async head
    Given the diagram:
      """
      @startuml
      A -->> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 9 of 03-arrows-and-messages.md

  # T10
  @oracle
  Scenario: << on the left is the open async head, pointing left
    Given the diagram:
      """
      @startuml
      A <<- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 10 of 03-arrows-and-messages.md

  # T11
  @oracle
  Scenario: <<->> draws an open async head at both ends
    Given the diagram:
      """
      @startuml
      A <<->> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 11 of 03-arrows-and-messages.md

  # T12
  @oracle
  Scenario: -\ draws the top half of a filled head
    Given the diagram:
      """
      @startuml
      A -\ B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 12 of 03-arrows-and-messages.md

  # T13
  @oracle
  Scenario: -/ draws the bottom half of a filled head
    Given the diagram:
      """
      @startuml
      A -/ B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 13 of 03-arrows-and-messages.md

  # T14
  @oracle
  Scenario: \- points left and draws the bottom half of the head
    Given the diagram:
      """
      @startuml
      A \- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 14 of 03-arrows-and-messages.md

  # T15
  @oracle
  Scenario: /- points left and draws the top half of the head
    Given the diagram:
      """
      @startuml
      A /- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 15 of 03-arrows-and-messages.md

  # T16
  @oracle
  Scenario: -\\ draws one open barb above the line
    Given the diagram:
      """
      @startuml
      A -\\ B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 16 of 03-arrows-and-messages.md

  # T17
  @oracle
  Scenario: -// draws one open barb below the line
    Given the diagram:
      """
      @startuml
      A -// B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 17 of 03-arrows-and-messages.md

  # T18
  @oracle
  Scenario: \\- points left with one open barb below the line
    Given the diagram:
      """
      @startuml
      A \\- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 18 of 03-arrows-and-messages.md

  # T19
  @oracle
  Scenario: //- points left with one open barb above the line
    Given the diagram:
      """
      @startuml
      A //- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 19 of 03-arrows-and-messages.md

  # T20
  @oracle
  Scenario: /-\ keeps a full head on the left and halves only the right one
    Given the diagram:
      """
      @startuml
      A /-\ B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 20 of 03-arrows-and-messages.md

  # T21
  @oracle
  Scenario: \-/ keeps a full head on the left and halves only the right one
    Given the diagram:
      """
      @startuml
      A \-/ B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 21 of 03-arrows-and-messages.md

  # T22
  @oracle
  Scenario: ->x replaces the target head with a cross
    Given the diagram:
      """
      @startuml
      A ->x B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 22 of 03-arrows-and-messages.md

  # T23
  @oracle
  Scenario: ->o adds a circle behind a head that is still drawn
    Given the diagram:
      """
      @startuml
      A ->o B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 23 of 03-arrows-and-messages.md

  # T24
  @oracle
  Scenario: x-> puts a cross at the source and keeps the target head
    Given the diagram:
      """
      @startuml
      A x-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 24 of 03-arrows-and-messages.md

  # T25
  @oracle
  Scenario: o-> puts a circle at the source
    Given the diagram:
      """
      @startuml
      A o-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 25 of 03-arrows-and-messages.md

  # T26
  @oracle
  Scenario: o->o puts a circle at both ends and keeps the head
    Given the diagram:
      """
      @startuml
      A o->o B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 26 of 03-arrows-and-messages.md

  # T27
  @oracle
  Scenario: x->x draws a cross at both ends and no head
    Given the diagram:
      """
      @startuml
      A x->x B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 27 of 03-arrows-and-messages.md

  # T28
  @oracle
  Scenario: -x alone is a legal arrow ending in a cross
    Given the diagram:
      """
      @startuml
      A -x B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 28 of 03-arrows-and-messages.md

  # T29
  @oracle
  Scenario: x- alone is legal and still draws a head at the target
    Given the diagram:
      """
      @startuml
      A x- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 29 of 03-arrows-and-messages.md

  # T30
  @oracle
  Scenario: -o with no head is not a sequence arrow, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A -o B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 30 of 03-arrows-and-messages.md

  # T31
  @oracle
  Scenario: o- with no head is not a sequence arrow, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A o- B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 31 of 03-arrows-and-messages.md

  # T32
  @oracle
  Scenario: A bare dash is not a sequence arrow, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A - B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 32 of 03-arrows-and-messages.md

  # T33
  @oracle
  Scenario: A bare double dash is not a sequence arrow, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A -- B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 33 of 03-arrows-and-messages.md

  # T34
  @oracle
  Scenario: <-x points at the left name and crosses the right end
    Given the diagram:
      """
      @startuml
      A <-x B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 34 of 03-arrows-and-messages.md

  # T35
  @oracle
  Scenario: x<- crosses the left end in place of the head
    Given the diagram:
      """
      @startuml
      A x<- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 35 of 03-arrows-and-messages.md

  # T36
  @oracle
  Scenario: o<->o draws circles and heads at both ends
    Given the diagram:
      """
      @startuml
      A o<->o B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 36 of 03-arrows-and-messages.md

  # T37
  @oracle
  Scenario: <->x keeps the left head and crosses the right end
    Given the diagram:
      """
      @startuml
      A <->x B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 37 of 03-arrows-and-messages.md

  # T38
  @oracle
  Scenario: x<->x crosses both ends
    Given the diagram:
      """
      @startuml
      A x<->x B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 38 of 03-arrows-and-messages.md

  # T39
  @oracle
  Scenario: ->xB with no space names a participant xB and draws a plain head
    Given the diagram:
      """
      @startuml
      A ->xB
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: A, xB
    And the oracle's output matches transcript 39 of 03-arrows-and-messages.md

  # T40
  @oracle
  Scenario: Ax-> with no space names a participant Ax
    Given the diagram:
      """
      @startuml
      Ax-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: Ax, B
    And the oracle's output matches transcript 40 of 03-arrows-and-messages.md

  # T41
  @oracle
  Scenario: An uppercase X is a cross, because the grammar is case-insensitive
    Given the diagram:
      """
      @startuml
      A X-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 41 of 03-arrows-and-messages.md

  # T42
  @oracle
  Scenario: -[#red]> is solid and red
    Given the diagram:
      """
      @startuml
      A -[#red]> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 42 of 03-arrows-and-messages.md

  # T43
  @oracle
  Scenario: -[#red]-> is dotted, because the dashes around the bracket are counted together
    Given the diagram:
      """
      @startuml
      A -[#red]-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 43 of 03-arrows-and-messages.md

  # T44
  @oracle
  Scenario: -[bold]-> is dotted, and bold changes nothing
    Given the diagram:
      """
      @startuml
      A -[bold]-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 44 of 03-arrows-and-messages.md

  # T45
  @oracle
  Scenario: -[bold]> is solid
    Given the diagram:
      """
      @startuml
      A -[bold]> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 45 of 03-arrows-and-messages.md

  # T46
  @oracle
  Scenario: -[dashed]> is dotted with only one dash
    Given the diagram:
      """
      @startuml
      A -[dashed]> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 46 of 03-arrows-and-messages.md

  # T47
  @oracle
  Scenario: -[dotted]> is dotted with only one dash
    Given the diagram:
      """
      @startuml
      A -[dotted]> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 47 of 03-arrows-and-messages.md

  # T48
  @oracle
  Scenario: -[hidden]> draws no message but keeps its row
    Given the diagram:
      """
      @startuml
      A -[hidden]> B
      A -> B : visible
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 48 of 03-arrows-and-messages.md

  # T49
  @oracle
  Scenario: -[#red,dashed]> is red and dotted
    Given the diagram:
      """
      @startuml
      A -[#red,dashed]> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 49 of 03-arrows-and-messages.md

  # T50
  @oracle
  Scenario: -[plain]> is not a sequence arrow, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A -[plain]> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 50 of 03-arrows-and-messages.md

  # T51
  @oracle
  Scenario: -[thickness=3]> is not a sequence arrow, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A -[thickness=3]> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 51 of 03-arrows-and-messages.md

  # T52
  @oracle
  Scenario: A colour without # inside brackets is a syntax error
    Given the diagram:
      """
      @startuml
      A -[red]> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 52 of 03-arrows-and-messages.md

  # T53
  @oracle
  Scenario: The bracket may come before the only dash
    Given the diagram:
      """
      @startuml
      A [#red]-> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 53 of 03-arrows-and-messages.md

  # T54
  @oracle
  Scenario: Two bracketed decorations in one arrow are a syntax error
    Given the diagram:
      """
      @startuml
      A -[#red]-[#blue]> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 54 of 03-arrows-and-messages.md

  # T55
  @oracle
  Scenario: A bracket, a dash and >> make a red dotted async message
    Given the diagram:
      """
      @startuml
      A -[#red]->> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 55 of 03-arrows-and-messages.md

  # T56
  @oracle
  Scenario: <-[#red]- is a red dotted leftward message
    Given the diagram:
      """
      @startuml
      A <-[#red]- B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 56 of 03-arrows-and-messages.md

  # T57
  @oracle
  Scenario: An underscore beside the head is accepted and ignored
    Given the diagram:
      """
      @startuml
      A -_> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 57 of 03-arrows-and-messages.md

  # T58
  @oracle
  Scenario: ->(10) slants the message line down by 10 pixels
    Given the diagram:
      """
      @startuml
      A ->(10) B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 58 of 03-arrows-and-messages.md

  # T59
  @oracle
  Scenario: An empty label after the colon draws no text
    Given the diagram:
      """
      @startuml
      A -> B :
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 59 of 03-arrows-and-messages.md

  # T60
  @oracle
  Scenario: A message needs no label at all
    Given the diagram:
      """
      @startuml
      A -> B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 60 of 03-arrows-and-messages.md

  # T61
  @oracle
  Scenario: No whitespace is needed anywhere in A->B:text
    Given the diagram:
      """
      @startuml
      A->B:text
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 61 of 03-arrows-and-messages.md

  # T62
  @oracle
  Scenario: The label is everything after the first colon, colons and arrows included
    Given the diagram:
      """
      @startuml
      A -> B : a: b -> c
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 62 of 03-arrows-and-messages.md

  # T63
  @oracle
  Scenario: \n in a label breaks it into two lines
    Given the diagram:
      """
      @startuml
      A -> B : line1\nline2
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 63 of 03-arrows-and-messages.md

  # T64
  @oracle
  Scenario: Spaces after the colon are not part of the label
    Given the diagram:
      """
      @startuml
      A -> B :    padded
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 64 of 03-arrows-and-messages.md

  # T65
  @oracle
  Scenario: A message to its own sender is a self-message drawn as a loop to the right
    Given the diagram:
      """
      @startuml
      A -> A : self
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 65 of 03-arrows-and-messages.md

  # T66
  @oracle
  Scenario: A reversed self-message loops to the left
    Given the diagram:
      """
      @startuml
      A <- A : self left
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 66 of 03-arrows-and-messages.md

  # T67
  @oracle
  Scenario: ++ after the target activates the target
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 67 of 03-arrows-and-messages.md

  # T68
  @oracle
  Scenario: -- after the target deactivates the sender
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> A -- : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 68 of 03-arrows-and-messages.md

  # T69
  @oracle
  Scenario: ** after the target creates the target at that message
    Given the diagram:
      """
      @startuml
      A -> B ** : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 69 of 03-arrows-and-messages.md

  # T70
  @oracle
  Scenario: !! after the target destroys the target at that message
    Given the diagram:
      """
      @startuml
      A -> B !! : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 70 of 03-arrows-and-messages.md

  # T71
  @oracle
  Scenario: ++ #red activates the target with a coloured bar
    Given the diagram:
      """
      @startuml
      A -> B ++ #red : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 71 of 03-arrows-and-messages.md

  # T72
  @oracle
  Scenario: ++#red needs no space before the colour
    Given the diagram:
      """
      @startuml
      A -> B ++#red : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 72 of 03-arrows-and-messages.md

  # T73
  @oracle
  Scenario: --++ deactivates the sender and activates the target
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> C --++ : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 73 of 03-arrows-and-messages.md

  # T74
  @oracle
  Scenario: ++-- activates the target and deactivates the sender
    Given the diagram:
      """
      @startuml
      A -> B ++-- : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 74 of 03-arrows-and-messages.md

  # T75
  @oracle
  Scenario: Two separate activation markers are not a sequence message
    Given the diagram:
      """
      @startuml
      A -> B ++ -- : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 75 of 03-arrows-and-messages.md

  # T76
  @oracle
  Scenario: ++ may touch the target name
    Given the diagram:
      """
      @startuml
      A -> B++ : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 76 of 03-arrows-and-messages.md

  # T77
  @oracle
  Scenario: A lifeline colour may stand alone after the target
    Given the diagram:
      """
      @startuml
      A -> B #red : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 77 of 03-arrows-and-messages.md

  # T78
  @oracle
  Scenario: An activation marker before the arrow is a syntax error
    Given the diagram:
      """
      @startuml
      A ++-> B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 78 of 03-arrows-and-messages.md

  # T79
  @oracle
  Scenario: ++ after the colon is label text
    Given the diagram:
      """
      @startuml
      A -> B : hi ++
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 79 of 03-arrows-and-messages.md

  # T80
  @oracle
  Scenario: An undeclared name becomes a participant at its first mention
    Given the diagram:
      """
      @startuml
      Zed -> Amy : x
      Bob -> Zed : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: Zed, Amy, Bob
    And the oracle's output matches transcript 80 of 03-arrows-and-messages.md

  # T81
  @oracle
  Scenario: [-> is a message from the left edge
    Given the diagram:
      """
      @startuml
      [-> A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 81 of 03-arrows-and-messages.md

  # T82
  @oracle
  Scenario: [--> is a dotted message from the left edge
    Given the diagram:
      """
      @startuml
      [--> A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 82 of 03-arrows-and-messages.md

  # T83
  @oracle
  Scenario: [<- is a message to the left edge
    Given the diagram:
      """
      @startuml
      [<- A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 83 of 03-arrows-and-messages.md

  # T84
  @oracle
  Scenario: [<-> is bidirectional between the left edge and the participant
    Given the diagram:
      """
      @startuml
      [<-> A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 84 of 03-arrows-and-messages.md

  # T85
  @oracle
  Scenario: ]-> is a message from the right edge, pointing left
    Given the diagram:
      """
      @startuml
      ]-> A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 85 of 03-arrows-and-messages.md

  # T86
  @oracle
  Scenario: ]<- is a message to the right edge
    Given the diagram:
      """
      @startuml
      ]<- A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 86 of 03-arrows-and-messages.md

  # T87
  @oracle
  Scenario: ->] is a message to the right edge
    Given the diagram:
      """
      @startuml
      A ->] : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 87 of 03-arrows-and-messages.md

  # T88
  @oracle
  Scenario: <-] is a message from the right edge
    Given the diagram:
      """
      @startuml
      A <-] : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 88 of 03-arrows-and-messages.md

  # T89
  @oracle
  Scenario: ->[ is a message to the left edge
    Given the diagram:
      """
      @startuml
      A ->[ : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 89 of 03-arrows-and-messages.md

  # T90
  @oracle
  Scenario: <-[ is a message from the left edge
    Given the diagram:
      """
      @startuml
      A <-[ : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 90 of 03-arrows-and-messages.md

  # T91
  @oracle
  Scenario: ?-> is a short message from the left
    Given the diagram:
      """
      @startuml
      ?-> A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 91 of 03-arrows-and-messages.md

  # T92
  @oracle
  Scenario: ->? is a short message to the right
    Given the diagram:
      """
      @startuml
      A ->? : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 92 of 03-arrows-and-messages.md

  # T93
  @oracle
  Scenario: An arrow with no left endpoint is a message from the left edge
    Given the diagram:
      """
      @startuml
      -> A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 93 of 03-arrows-and-messages.md

  # T94
  @oracle
  Scenario: An arrow with no right endpoint is a message to the right edge
    Given the diagram:
      """
      @startuml
      A -> : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 94 of 03-arrows-and-messages.md

  # T95
  @oracle
  Scenario: [o-> and [x-> decorate the edge end
    Given the diagram:
      """
      @startuml
      [o-> A : x
      [x-> A : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 95 of 03-arrows-and-messages.md

  # T96
  @oracle
  Scenario: [->o keeps the head and [->x replaces it
    Given the diagram:
      """
      @startuml
      [->o A : x
      [->x A : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 96 of 03-arrows-and-messages.md

  # T97
  @oracle
  Scenario: o->], ->o] and ->x] decorate a message to the right edge
    Given the diagram:
      """
      @startuml
      A o->] : x
      A ->o] : y
      A ->x] : z
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 97 of 03-arrows-and-messages.md

  # T98
  @oracle
  Scenario: [->>, [-\ and [-/ carry the async and half heads to the edge
    Given the diagram:
      """
      @startuml
      [->> A : x
      [-\ A : y
      [-/ A : z
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 98 of 03-arrows-and-messages.md

  # T99
  @oracle
  Scenario: An edge message takes a bracketed decoration
    Given the diagram:
      """
      @startuml
      [-[#red]-> A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 99 of 03-arrows-and-messages.md

  # T100
  @oracle
  Scenario: An edge message accepts any run of + - * ! as its activation
    Given the diagram:
      """
      @startuml
      [-> A ++ : x
      [-> A +-*! : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 100 of 03-arrows-and-messages.md

  # T101
  @oracle
  Scenario: [- with no head is a syntax error
    Given the diagram:
      """
      @startuml
      [- A : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 101 of 03-arrows-and-messages.md

  # T102
  @oracle
  Scenario: & C after the target is accepted and adds C as a column
    Given the diagram:
      """
      @startuml
      A -> B & C : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: A, B, C
    And the oracle's output matches transcript 102 of 03-arrows-and-messages.md

  # T103
  @oracle
  Scenario: & before a message draws it in parallel with the previous one
    Given the diagram:
      """
      @startuml
      A -> B : x
      & A -> C : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 103 of 03-arrows-and-messages.md

  # T104
  @oracle
  Scenario: Anchors and an anchor link are accepted under teoz
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      {s} A -> B : x
      {e} B -> A : y
      {s} <-> {e} : dur
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 104 of 03-arrows-and-messages.md

  # T105
  @oracle
  Scenario: A stereotype after the target is accepted
    Given the diagram:
      """
      @startuml
      A -> B <<stereo>> : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 105 of 03-arrows-and-messages.md

  # T106
  @oracle
  Scenario: A URL after the target is accepted
    Given the diagram:
      """
      @startuml
      A -> B [[http://example.com]] : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 106 of 03-arrows-and-messages.md

  # T107
  @oracle
  Scenario: Quoted names are endpoints
    Given the diagram:
      """
      @startuml
      "Long A" -> "Long B" : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: Long A, Long B
    And the oracle's output matches transcript 107 of 03-arrows-and-messages.md

  # T108
  @oracle
  Scenario: A quoted name with as is an endpoint with an alias
    Given the diagram:
      """
      @startuml
      "Long A" as LA -> B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: Long A, B
    And the oracle's output matches transcript 108 of 03-arrows-and-messages.md

  # T109
  @oracle
  Scenario: A $ in a name is not a sequence message, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A$ -> B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 109 of 03-arrows-and-messages.md

  # T110
  @oracle
  Scenario: Several spaces and a tab around the arrow are allowed
    Given the diagram:
      """
      @startuml
      A  ->	 B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 110 of 03-arrows-and-messages.md

  # T111
  @oracle
  Scenario: => is not an arrow, and the diagram becomes a class diagram
    Given the diagram:
      """
      @startuml
      A => B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 111 of 03-arrows-and-messages.md

  # T112
  @oracle
  Scenario: > on the left of the dashes is a syntax error
    Given the diagram:
      """
      @startuml
      A >- B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 112 of 03-arrows-and-messages.md

  # T113
  @oracle
  Scenario: < on the right of the dashes is a syntax error
    Given the diagram:
      """
      @startuml
      A -< B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 113 of 03-arrows-and-messages.md

  # T114
  @oracle
  Scenario: Three < are a syntax error
    Given the diagram:
      """
      @startuml
      A <<<- B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 114 of 03-arrows-and-messages.md

  # T115
  @oracle
  Scenario: Three > are a syntax error
    Given the diagram:
      """
      @startuml
      A ->>> B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 115 of 03-arrows-and-messages.md

  # T116
  @oracle
  Scenario: Two different half heads at one end are a syntax error
    Given the diagram:
      """
      @startuml
      A -\/ B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 116 of 03-arrows-and-messages.md

  # T117
  @oracle
  Scenario: ->>o adds a circle behind the async head
    Given the diagram:
      """
      @startuml
      A ->>o B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 117 of 03-arrows-and-messages.md

  # T118
  @oracle
  Scenario: (10)< slants a leftward message
    Given the diagram:
      """
      @startuml
      A (10)<- B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 118 of 03-arrows-and-messages.md

  # T119
  @oracle
  Scenario: <<-- is a dotted async message pointing left
    Given the diagram:
      """
      @startuml
      A <<-- B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 119 of 03-arrows-and-messages.md

  # T120
  @oracle
  Scenario: -[#red]x is a red message ending in a cross
    Given the diagram:
      """
      @startuml
      A -[#red]x B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 120 of 03-arrows-and-messages.md

  # T121
  @oracle
  Scenario: A->xB:y names a participant xB
    Given the diagram:
      """
      @startuml
      A->xB:y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: A, xB
    And the oracle's output matches transcript 121 of 03-arrows-and-messages.md

  # T122
  @oracle
  Scenario: -[#red]- with no head is not a sequence arrow
    Given the diagram:
      """
      @startuml
      A -[#red]- B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 122 of 03-arrows-and-messages.md

  # T123
  @oracle
  Scenario: x-[#red]-> is a dotted red message with a cross at the source
    Given the diagram:
      """
      @startuml
      A x-[#red]-> B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 123 of 03-arrows-and-messages.md

  # T124
  @oracle
  Scenario: ** creates the target once, and later messages reach it normally
    Given the diagram:
      """
      @startuml
      A -> B ** : x
      A -> B : again
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 124 of 03-arrows-and-messages.md

  # T125
  @oracle
  Scenario: -[#red,bold]> is solid and red
    Given the diagram:
      """
      @startuml
      A -[#red,bold]> B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 125 of 03-arrows-and-messages.md

  # T126
  @oracle
  Scenario: Two colours separated by ; are not a sequence arrow
    Given the diagram:
      """
      @startuml
      A -[#red;#blue]> B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 126 of 03-arrows-and-messages.md

  # T127
  @oracle
  Scenario: Dots and @ are allowed in bare names
    Given the diagram:
      """
      @startuml
      A.b -> c@d : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 127 of 03-arrows-and-messages.md

  # T128
  @oracle
  Scenario: -- with nothing active is accepted
    Given the diagram:
      """
      @startuml
      A -> B -- : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 128 of 03-arrows-and-messages.md

  # T129
  @oracle
  Scenario: Messages to a destroyed participant are still drawn
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> B !! : y
      A -> B : z
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 129 of 03-arrows-and-messages.md

  # T130
  @oracle
  Scenario: --\\ is a dotted async half head
    Given the diagram:
      """
      @startuml
      A --\\ B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 130 of 03-arrows-and-messages.md

  # T131
  @oracle
  Scenario: -->o is dotted with a circle and a head
    Given the diagram:
      """
      @startuml
      A -->o B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 131 of 03-arrows-and-messages.md

  # T132
  @oracle
  Scenario: [x<- crosses the left edge end
    Given the diagram:
      """
      @startuml
      [x<- A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 132 of 03-arrows-and-messages.md

  # T133
  @oracle
  Scenario: <-x] crosses the right edge end and points at the participant
    Given the diagram:
      """
      @startuml
      A <-x] : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 133 of 03-arrows-and-messages.md

  # T134
  @oracle
  Scenario: ?<- is a short message to the left
    Given the diagram:
      """
      @startuml
      ?<- A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 134 of 03-arrows-and-messages.md

  # T135
  @oracle
  Scenario: <-? is a short message from the right
    Given the diagram:
      """
      @startuml
      A <-? : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 135 of 03-arrows-and-messages.md

  # T136
  @oracle
  Scenario: [<-- is a dotted message to the left edge
    Given the diagram:
      """
      @startuml
      [<-- A : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 136 of 03-arrows-and-messages.md

  # T137
  @oracle
  Scenario: -->] is a dotted message to the right edge
    Given the diagram:
      """
      @startuml
      A -->] : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 137 of 03-arrows-and-messages.md

  # T138
  @oracle
  Scenario: ]] is a syntax error
    Given the diagram:
      """
      @startuml
      A ->]] : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 138 of 03-arrows-and-messages.md

  # T139
  @oracle
  Scenario: A space between the head and ] is a syntax error
    Given the diagram:
      """
      @startuml
      A -\ ] : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 139 of 03-arrows-and-messages.md

  # T140
  @oracle
  Scenario: \-] from the right edge draws the bottom half of the head
    Given the diagram:
      """
      @startuml
      A \-] : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 140 of 03-arrows-and-messages.md

  # T141
  @oracle
  Scenario: A reversed arrow still creates its participants in written order
    Given the diagram:
      """
      @startuml
      Zed <- Amy : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: Zed, Amy
    And the oracle's output matches transcript 141 of 03-arrows-and-messages.md

  # T142
  @oracle
  Scenario: **++ is not a sequence message
    Given the diagram:
      """
      @startuml
      A -> B **++ : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 142 of 03-arrows-and-messages.md

  # T143
  @oracle
  Scenario: !!++ is not a sequence message
    Given the diagram:
      """
      @startuml
      A -> B !!++ : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 143 of 03-arrows-and-messages.md

  # T144
  @oracle
  Scenario: ++!! is not a sequence message
    Given the diagram:
      """
      @startuml
      A -> B ++!! : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 144 of 03-arrows-and-messages.md

  # T145
  @oracle
  Scenario: A->B with no label needs no whitespace
    Given the diagram:
      """
      @startuml
      A->B
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 145 of 03-arrows-and-messages.md

  # T146
  @oracle
  Scenario: ++ and -- work on a self-message
    Given the diagram:
      """
      @startuml
      A -> A ++ : x
      A -> A -- : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 146 of 03-arrows-and-messages.md

  # T147
  @oracle
  Scenario: Each -- closes the bar of the message's own sender
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> C ++ : y
      C --> B -- : r1
      B --> A -- : r2
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 147 of 03-arrows-and-messages.md

  # T148
  @oracle
  Scenario: A declared participant is reached by a message
    Given the diagram:
      """
      @startuml
      participant A
      A -> B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 148 of 03-arrows-and-messages.md

  # T149
  @oracle
  Scenario: Four dashes and >> are a dotted async message
    Given the diagram:
      """
      @startuml
      A ---->> B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 149 of 03-arrows-and-messages.md

  # T150
  @oracle
  Scenario: ++ #00FF00 tints the activation bar
    Given the diagram:
      """
      @startuml
      A -> B ++ #00FF00 : x
      B --> A -- : y
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 150 of 03-arrows-and-messages.md

  # T151
  @oracle
  Scenario: -- does not deactivate an active target
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      A -> B -- : y
      A -> B : z
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 151 of 03-arrows-and-messages.md

  # T152
  @oracle
  Scenario: ++ opens the bar at the message that carries it
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> B ++ : y
      A -> B : z
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 152 of 03-arrows-and-messages.md

  # T153
  @oracle
  Scenario: A space between the arrow and ] is a syntax error
    Given the diagram:
      """
      @startuml
      A -> ] : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 153 of 03-arrows-and-messages.md

  # T154
  @oracle
  Scenario: A space between [ and the arrow is a syntax error
    Given the diagram:
      """
      @startuml
      [ -> A : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 154 of 03-arrows-and-messages.md

  # T155
  @oracle
  Scenario: Trailing spaces are not part of the label
    Given the diagram:
      """
      @startuml
      A -> B : trailing   
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 155 of 03-arrows-and-messages.md

  # T156
  @oracle
  Scenario: A message may mention a participant before it is declared
    Given the diagram:
      """
      @startuml
      A -> "B" : x
      participant "B"
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 156 of 03-arrows-and-messages.md

  # T157
  @oracle
  Scenario: An anchor link naming anchors no message set is a syntax error
    Given the diagram:
      """
      @startuml
      {s} <-> {e} : dur
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output matches transcript 157 of 03-arrows-and-messages.md

  # T158
  @oracle
  Scenario: Inclinations on both ends add up
    Given the diagram:
      """
      @startuml
      A (5)<->(5) B : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 158 of 03-arrows-and-messages.md

  # T159
  @oracle
  Scenario: Under teoz a multicast adds a column and the ASCII picture draws no arrow to it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B & C : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: A, B, C
    And the oracle's output matches transcript 159 of 03-arrows-and-messages.md

  # ------------------------------------------------------------------
  # The parser, where it agrees with the oracle. Messages are numbered
  # 1-based among messages only; elements are not used in this file.
  # ------------------------------------------------------------------

  # CONFORMANCE.md: reads a single dash as solid and a doubled dash as dotted
  # T1
  @parser
  Scenario: A one-dash arrow parses as a solid rightward message with a normal head
    Given the diagram:
      """
      @startuml
      A -> B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 1 messages
    And message 1 goes from "A" to "B"
    And message 1 is solid
    And message 1 points right
    And message 1 has a normal head

  # CONFORMANCE.md: reads a single dash as solid and a doubled dash as dotted
  # T2
  @parser
  Scenario: A two-dash arrow parses as dotted
    Given the diagram:
      """
      @startuml
      A --> B
      @enduml
      """
    When it is parsed
    Then message 1 is dotted

  # T3
  @parser
  Scenario: A three-dash arrow parses as dotted
    Given the diagram:
      """
      @startuml
      A ---> B
      @enduml
      """
    When it is parsed
    Then message 1 is dotted

  # CONFORMANCE.md: counts the dashes across a bracketed decoration, so -[bold]-> is dotted
  # T43
  @parser
  Scenario: The dashes either side of a bracket are counted together
    Given the diagram:
      """
      @startuml
      A -[#red]-> B
      @enduml
      """
    When it is parsed
    Then message 1 is dotted

  # CONFORMANCE.md: counts the dashes across a bracketed decoration, so -[bold]-> is dotted
  # T42
  @parser
  Scenario: One dash beside a bracket is solid
    Given the diagram:
      """
      @startuml
      A -[#red]> B
      @enduml
      """
    When it is parsed
    Then message 1 is solid

  # CONFORMANCE.md: reads a doubled head as the thin async arrowhead
  # T8
  @parser
  Scenario: A doubled head parses as the thin head
    Given the diagram:
      """
      @startuml
      A ->> B
      @enduml
      """
    When it is parsed
    Then message 1 has a thin head

  # T149
  @parser
  Scenario: Four dashes and a doubled head are dotted and thin
    Given the diagram:
      """
      @startuml
      A ---->> B : x
      @enduml
      """
    When it is parsed
    Then message 1 is dotted
    And message 1 has a thin head

  # CONFORMANCE.md: reads direction off < and > and off the half-head slashes
  # T6
  @parser
  Scenario: A head at both ends parses as bidirectional
    Given the diagram:
      """
      @startuml
      A <-> B
      @enduml
      """
    When it is parsed
    Then message 1 points both ways

  # CONFORMANCE.md: reads direction off < and > and off the half-head slashes
  # T12
  @parser
  Scenario: -\ parses as a rightward top half head
    Given the diagram:
      """
      @startuml
      A -\ B
      @enduml
      """
    When it is parsed
    Then message 1 points right
    And message 1 has a top half head

  # T13
  @parser
  Scenario: -/ parses as a rightward bottom half head
    Given the diagram:
      """
      @startuml
      A -/ B
      @enduml
      """
    When it is parsed
    Then message 1 points right
    And message 1 has a bottom half head

  # CONFORMANCE.md: treats x and o as decorations rather than as a direction
  # T22
  @parser
  Scenario: ->x parses as a cross at the target
    Given the diagram:
      """
      @startuml
      A ->x B
      @enduml
      """
    When it is parsed
    Then message 1 points right
    And message 1 has a cross at the target

  # T24
  @parser
  Scenario: x-> parses as a cross at the source and a normal head at the target
    Given the diagram:
      """
      @startuml
      A x-> B
      @enduml
      """
    When it is parsed
    Then message 1 points right
    And message 1 has a cross at the source
    And message 1 has a normal head

  # T25
  @parser
  Scenario: o-> parses as a circle at the source
    Given the diagram:
      """
      @startuml
      A o-> B
      @enduml
      """
    When it is parsed
    Then message 1 has a circle at the source
    And message 1 has a normal head

  # T27
  @parser
  Scenario: x->x parses as a cross at both ends
    Given the diagram:
      """
      @startuml
      A x->x B
      @enduml
      """
    When it is parsed
    Then message 1 has a cross at the source
    And message 1 has a cross at the target

  # T28
  @parser
  Scenario: A lone x after the dash parses as a cross at the target
    Given the diagram:
      """
      @startuml
      A -x B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 has a cross at the target

  # T40
  @parser
  Scenario: An x touching the source name is part of that name
    Given the diagram:
      """
      @startuml
      Ax-> B
      @enduml
      """
    When it is parsed
    Then participant "Ax" exists
    And message 1 goes from "Ax" to "B"
    And message 1 has a normal head

  # CONFORMANCE.md: needs no space around the arrow
  # T61
  @parser
  Scenario: A message needs no whitespace anywhere
    Given the diagram:
      """
      @startuml
      A->B:text
      @enduml
      """
    When it is parsed
    Then message 1 goes from "A" to "B"
    And message 1 is labelled "text"

  # T110
  @parser
  Scenario: Several spaces and a tab around the arrow are allowed
    Given the diagram:
      """
      @startuml
      A  ->	 B : x
      @enduml
      """
    When it is parsed
    Then message 1 goes from "A" to "B"
    And message 1 is labelled "x"

  # CONFORMANCE.md: takes everything after the first colon as the label, arrows included
  # T62
  @parser
  Scenario: The label is everything after the first colon
    Given the diagram:
      """
      @startuml
      A -> B : a: b -> c
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And message 1 is labelled "a: b -> c"

  # T79
  @parser
  Scenario: An activation marker after the colon is label text
    Given the diagram:
      """
      @startuml
      A -> B : hi ++
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "hi ++"

  # T64
  @parser
  Scenario: Spaces after the colon are not part of the label
    Given the diagram:
      """
      @startuml
      A -> B :    padded
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "padded"

  # CONFORMANCE.md: accepts a message with no label and one with an empty label
  # T59
  @parser
  Scenario: An empty label parses as no label
    Given the diagram:
      """
      @startuml
      A -> B :
      @enduml
      """
    When it is parsed
    Then message 1 has no label

  # CONFORMANCE.md: accepts a message with no label and one with an empty label
  # T60
  @parser
  Scenario: A message with no colon has no label
    Given the diagram:
      """
      @startuml
      A -> B
      @enduml
      """
    When it is parsed
    Then message 1 has no label

  # CONFORMANCE.md: reads a self-message as one participant on both ends
  # T65
  @parser
  Scenario: A message to its own sender is a self-message
    Given the diagram:
      """
      @startuml
      A -> A : self
      @enduml
      """
    When it is parsed
    Then there are 1 participants
    And message 1 is a self-message

  # CONFORMANCE.md: creates a participant for every name a message mentions
  # T80
  @parser
  Scenario: Undeclared names become participants in first-mention order
    Given the diagram:
      """
      @startuml
      Zed -> Amy : x
      Bob -> Zed : y
      @enduml
      """
    When it is parsed
    Then there are 3 participants
    And the participants are ordered Zed, Amy, Bob
    And participant "Bob" was not declared
    And participant "Bob" is a participant

  # T107
  @parser
  Scenario: Quoted names are message endpoints
    Given the diagram:
      """
      @startuml
      "Long A" -> "Long B" : x
      @enduml
      """
    When it is parsed
    Then message 1 goes from "Long A" to "Long B"

  # T127
  @parser
  Scenario: Dots and @ are allowed in a bare name
    Given the diagram:
      """
      @startuml
      A.b -> c@d : x
      @enduml
      """
    When it is parsed
    Then message 1 goes from "A.b" to "c@d"

  # CONFORMANCE.md: reads [ and ] as the diagram's edges rather than as participants
  # T81
  @parser
  Scenario: [-> starts at the left edge
    Given the diagram:
      """
      @startuml
      [-> A : x
      @enduml
      """
    When it is parsed
    Then there are 1 participants
    And message 1 starts at the left edge

  # T87
  @parser
  Scenario: ->] ends at the right edge
    Given the diagram:
      """
      @startuml
      A ->] : x
      @enduml
      """
    When it is parsed
    Then there are 1 participants
    And message 1 ends at the right edge

  # T89
  @parser
  Scenario: ->[ ends at the left edge
    Given the diagram:
      """
      @startuml
      A ->[ : x
      @enduml
      """
    When it is parsed
    Then message 1 ends at the left edge

  # T85
  @parser
  Scenario: ]-> starts at the right edge
    Given the diagram:
      """
      @startuml
      ]-> A : x
      @enduml
      """
    When it is parsed
    Then message 1 starts at the right edge

  # T82
  @parser
  Scenario: An edge message may be dotted
    Given the diagram:
      """
      @startuml
      [--> A : x
      @enduml
      """
    When it is parsed
    Then message 1 is dotted
    And message 1 starts at the left edge

  # CONFORMANCE.md: reads the ++ and -- activation shorthands off the end of a message
  # T67
  @parser
  Scenario: ++ after the target is read as an activation
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      @enduml
      """
    When it is parsed
    Then message 1 activates the target
    And message 1 is labelled "x"

  # T68 -- the flag is read; whose bar it closes is in the @renderer scenario below
  @parser
  Scenario: -- after the target is read as a deactivation of the source
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> A -- : y
      @enduml
      """
    When it is parsed
    Then message 2 deactivates the target

  # T69
  @parser
  Scenario: ** after the target is read as a creation
    Given the diagram:
      """
      @startuml
      A -> B ** : x
      @enduml
      """
    When it is parsed
    Then message 1 creates the target

  # T70
  @parser
  Scenario: !! after the target is read as a destruction
    Given the diagram:
      """
      @startuml
      A -> B !! : x
      @enduml
      """
    When it is parsed
    Then message 1 destroys the target

  # T71
  @parser
  Scenario: ++ followed by a colour is still an activation
    Given the diagram:
      """
      @startuml
      A -> B ++ #red : x
      @enduml
      """
    When it is parsed
    Then message 1 activates the target
    And message 1 is labelled "x"

  # T73
  @parser
  Scenario: --++ is read as both a deactivation and an activation
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> C --++ : y
      @enduml
      """
    When it is parsed
    Then message 2 activates the target
    And message 2 deactivates the target

  # T78
  @parser
  Scenario: An activation marker before the arrow is refused
    Given the diagram:
      """
      @startuml
      A ++-> B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T112
  @parser
  Scenario: > on the left of the dashes is refused
    Given the diagram:
      """
      @startuml
      A >- B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T113
  @parser
  Scenario: < on the right of the dashes is refused
    Given the diagram:
      """
      @startuml
      A -< B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T114
  @parser
  Scenario: Three < are refused
    Given the diagram:
      """
      @startuml
      A <<<- B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T115
  @parser
  Scenario: Three > are refused
    Given the diagram:
      """
      @startuml
      A ->>> B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T116
  @parser
  Scenario: Two different half heads at one end are refused
    Given the diagram:
      """
      @startuml
      A -\/ B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T54
  @parser
  Scenario: Two bracketed decorations in one arrow are refused
    Given the diagram:
      """
      @startuml
      A -[#red]-[#blue]> B
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # CONFORMANCE.md: is nil for a lexeme with no dash in it at all
  # T111
  @parser
  Scenario: => is not an arrow
    Given the diagram:
      """
      @startuml
      A => B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T138
  @parser
  Scenario: Two edge glyphs are refused
    Given the diagram:
      """
      @startuml
      A ->]] : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # ------------------------------------------------------------------
  # Where burl differs. One or more scenarios per D-row of the spec; the
  # comment names the oracle's answer and the row's status. A fixed row
  # is @parser and asserts the oracle's answer; a deliberate one stays
  # @differs under a "deliberate:" comment; an open defect is @defect.
  # ------------------------------------------------------------------

  # D1, fixed. Oracle: a circle AND a filled head at B (T23). The circle
  # itself is `Arrow#right_circle?`, which no README step reads; the
  # crystal example "D1: o adds a circle ..." asserts it.
  @parser
  Scenario: ->o keeps the filled head beside the circle
    Given the diagram:
      """
      @startuml
      A ->o B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 points right
    And message 1 has a normal head

  # D2, fixed. Oracle: the bottom half, pointing at A (T14).
  @parser
  Scenario: \- is a bottom half head at the left end
    Given the diagram:
      """
      @startuml
      A \- B
      @enduml
      """
    When it is parsed
    Then message 1 points left
    And message 1 has a bottom half head

  # D2, fixed. Oracle: the top half, pointing at A (T15).
  @parser
  Scenario: /- is a top half head at the left end
    Given the diagram:
      """
      @startuml
      A /- B
      @enduml
      """
    When it is parsed
    Then message 1 points left
    And message 1 has a top half head

  # D3, fixed. Oracle: a full head at A and a top half head at B (T20).
  # The head step reads the written right end of a two-way arrow.
  @parser
  Scenario: /-\ halves only the right head
    Given the diagram:
      """
      @startuml
      A /-\ B
      @enduml
      """
    When it is parsed
    Then message 1 points both ways
    And message 1 has a top half head

  # D4, fixed. Oracle: one open (async) barb above the line (T16). That
  # is `Head::ThinHalfTop`, which no README step names; the crystal
  # example "D4: a doubled slash is one open (async) barb" asserts it.
  # Here: it points right and is not read as the filled half.
  @parser
  Scenario: -\\ is not the filled top half head
    Given the diagram:
      """
      @startuml
      A -\\ B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 points right

  # D5, fixed. Oracle: a cross at A and a filled head at B (T29).
  @parser
  Scenario: x- is a cross at the source and a normal head at the target
    Given the diagram:
      """
      @startuml
      A x- B
      @enduml
      """
    When it is parsed
    Then message 1 has a cross at the source
    And message 1 has a normal head

  # D6, fixed. Oracle: the target is participant xB, with a filled head (T39).
  @parser
  Scenario: An x touching the target name is part of that name
    Given the diagram:
      """
      @startuml
      A ->xB
      @enduml
      """
    When it is parsed
    Then participant "xB" exists
    And message 1 goes from "A" to "xB"
    And message 1 has a normal head

  # D7, fixed. Oracle: an uppercase X is a cross (T41).
  @parser
  Scenario: An uppercase X is a cross
    Given the diagram:
      """
      @startuml
      A X-> B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 has a cross at the source
    And message 1 has a normal head

  # D8, fixed. Oracle: "Illegal sequence arrow"; the source becomes a class diagram (T33).
  @parser
  Scenario: An arrow with no head is refused
    Given the diagram:
      """
      @startuml
      A -- B
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages
    And line 2 is unsupported as "--"

  # D8, fixed. Oracle: -o is not a sequence arrow (T30).
  @parser
  Scenario: -o alone is refused
    Given the diagram:
      """
      @startuml
      A -o B
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # D8, fixed. Oracle: syntax error on line 2 (T101).
  @parser
  Scenario: An edge message with no head is refused
    Given the diagram:
      """
      @startuml
      [- A : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # D9, fixed. Oracle: dotted (T46).
  @parser
  Scenario: -[dashed]> is dotted
    Given the diagram:
      """
      @startuml
      A -[dashed]> B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is dotted

  # D9, fixed. Oracle: the message is not drawn at all, and keeps its
  # row (T48). `Arrow#hidden?` records it; no README step reads it, and
  # the crystal example "D9: [hidden] is recorded on the arrow" does.
  @parser
  Scenario: -[hidden]> is still a message in the flow
    Given the diagram:
      """
      @startuml
      A -[hidden]> B
      A -> B : visible
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 2 messages

  # D10, fixed. Oracle: syntax error on line 2 (T52).
  @parser
  Scenario: A bracketed colour with no # is refused
    Given the diagram:
      """
      @startuml
      A -[red]> B
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # D10, fixed. Oracle: the source becomes a class diagram (T50).
  @parser
  Scenario: -[plain]> is refused
    Given the diagram:
      """
      @startuml
      A -[plain]> B
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # D10, fixed. Oracle: the source becomes a description diagram (T126).
  @parser
  Scenario: Two colours separated by ; are refused
    Given the diagram:
      """
      @startuml
      A -[#red;#blue]> B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # D11, fixed. Oracle: legal, red and solid (T53).
  @parser
  Scenario: A bracket before the only dash is a solid coloured arrow
    Given the diagram:
      """
      @startuml
      A [#red]-> B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is solid
    And message 1 has a normal head

  # D12, fixed. Oracle: legal, drawn like -> (T57).
  @parser
  Scenario: An underscore beside the head changes nothing
    Given the diagram:
      """
      @startuml
      A -_> B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is solid
    And message 1 has a normal head

  # D12, fixed. Oracle: legal, the line slants 10 pixels (T58). The slant is
  # recorded (Arrow#inclination) and not drawn.
  @parser
  Scenario: An inclination is accepted
    Given the diagram:
      """
      @startuml
      A ->(10) B
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 points right
    And message 1 has a normal head

  # D13. Oracle: the message goes from B to A (data-entity-1 is B, T4).
  # deliberate: from/to record the endpoints as written and the reversal
  # is in the direction; Message#sender/#receiver give the oracle's reading.
  @differs
  Scenario: burl records a leftward arrow from its written left name
    Given the diagram:
      """
      @startuml
      A <- B
      @enduml
      """
    When it is parsed
    Then message 1 goes from "A" to "B"
    And message 1 points left

  # D13. Oracle: a message from A to the right edge (T86).
  # deliberate: as above -- the edge is recorded where it is written, and
  # Message#sender is "A".
  @differs
  Scenario: burl records ]<- as starting at the right edge
    Given the diagram:
      """
      @startuml
      ]<- A : x
      @enduml
      """
    When it is parsed
    Then message 1 starts at the right edge
    And message 1 points left

  # D14, fixed. Oracle: B is activated (T76).
  @parser
  Scenario: ++ touching the target is an activation
    Given the diagram:
      """
      @startuml
      A -> B++ : x
      @enduml
      """
    When it is parsed
    Then there are 2 participants
    And participant "B" exists
    And message 1 goes from "A" to "B"
    And message 1 activates the target

  # D15, fixed. Oracle: legal (T77). The colour is Message#life_color.
  @parser
  Scenario: A lifeline colour needs no activation
    Given the diagram:
      """
      @startuml
      A -> B #red : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is labelled "x"

  # D16, fixed. Oracle: not a sequence message; the source becomes an activity diagram (T75).
  @parser
  Scenario: Two activation markers are refused
    Given the diagram:
      """
      @startuml
      A -> B ++ -- : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # D16, fixed. Oracle: not a sequence message (T142).
  @parser
  Scenario: **++ is refused
    Given the diagram:
      """
      @startuml
      A -> B **++ : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # D18, fixed. Oracle: a short message from the left, and no participant "?" (T91).
  # The shortness is Message#short?.
  @parser
  Scenario: ? is the edge, not a participant
    Given the diagram:
      """
      @startuml
      ?-> A : x
      @enduml
      """
    When it is parsed
    Then there are 1 participants
    And participant "?" does not exist
    And message 1 starts at the left edge

  # D18, fixed. Oracle: a short message to the right (T92).
  @parser
  Scenario: ? on the right is the right edge
    Given the diagram:
      """
      @startuml
      A ->? : x
      @enduml
      """
    When it is parsed
    Then there are 1 participants
    And message 1 ends at the right edge

  # D19, fixed. Oracle: a message from the left edge (T93).
  @parser
  Scenario: An arrow with no left endpoint starts at the left edge
    Given the diagram:
      """
      @startuml
      -> A : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 starts at the left edge
    And message 1 is labelled "x"

  # D19, fixed. Oracle: a message to the right edge (T94).
  @parser
  Scenario: An arrow with no right endpoint ends at the right edge
    Given the diagram:
      """
      @startuml
      A -> : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 ends at the right edge

  # D20, fixed. Oracle: legal; only the first character is read (T100).
  @parser
  Scenario: A free run of activation characters on an edge message reads its first
    Given the diagram:
      """
      @startuml
      [-> A +-*! : y
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 activates the target
    And message 1 is labelled "y"

  # D21, fixed. Oracle: legal multicast (T102); C is a column. The extra
  # receivers are Message#multicast.
  @parser
  Scenario: A multicast adds its extra receivers as participants
    Given the diagram:
      """
      @startuml
      A -> B & C : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 3 participants
    And message 1 goes from "A" to "B"

  # D21, fixed. Oracle: legal parallel message (T103). Message#parallel?.
  @parser
  Scenario: A parallel message is read
    Given the diagram:
      """
      @startuml
      A -> B : x
      & A -> C : y
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 2 messages
    And message 2 goes from "A" to "C"

  # D21, fixed. Oracle: legal (T105). Message#stereotype.
  @parser
  Scenario: A stereotype on a message is read
    Given the diagram:
      """
      @startuml
      A -> B <<stereo>> : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is labelled "x"

  # D21, fixed. Oracle: legal (T106). Message#url.
  @parser
  Scenario: A URL on a message is read
    Given the diagram:
      """
      @startuml
      A -> B [[http://example.com]] : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 is labelled "x"

  # D21, fixed. Oracle: legal, the code is LA (T108).
  @parser
  Scenario: An aliased endpoint names its code
    Given the diagram:
      """
      @startuml
      "Long A" as LA -> B : x
      @enduml
      """
    When it is parsed
    Then it is renderable
    And message 1 goes from "LA" to "B"
    And participant "LA" is displayed as "Long A"

  # DEFECT: D21's anchors. Oracle: legal, and under puma drawn as if the
  # anchor were absent (probe p028). burl refuses them: an anchor means
  # something only to the teoz anchor link (G7), which burl refuses too
  # (D25, and !pragma teoz is preprocessor), so reading one alone would
  # accept half a feature. Asserts today's refusal.
  @defect
  Scenario: burl refuses an anchor on a message
    Given the diagram:
      """
      @startuml
      {s} A -> B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And line 2 is unsupported as "{s}"

  # D22, fixed. Oracle: syntax error on line 2 (T153).
  @parser
  Scenario: A space between the arrow and ] is refused
    Given the diagram:
      """
      @startuml
      A -> ] : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # D22, fixed. Oracle: syntax error on line 2 (T154).
  @parser
  Scenario: A space between [ and the arrow is refused
    Given the diagram:
      """
      @startuml
      [ -> A : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # D22, fixed. Oracle: syntax error on line 2 (T139).
  @parser
  Scenario: A space between a half head and ] is refused
    Given the diagram:
      """
      @startuml
      A -\ ] : x
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # D23, fixed. Oracle: not a sequence message; the source becomes a class diagram (T109).
  @parser
  Scenario: A $ in a bare name is refused
    Given the diagram:
      """
      @startuml
      A$ -> B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And participant "A$" does not exist
    And there are 0 participants

  # D24. Oracle: two lines, "line1" and "line2" (T63).
  # deliberate: a label is kept unparsed, creole and escapes included; G9
  # (\n, \r, \l, \t, \\) is the renderer's to apply.
  @differs
  Scenario: burl keeps \n in a label verbatim
    Given the diagram:
      """
      @startuml
      A -> B : line1\nline2
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "line1\nline2"

  # D25, fixed. Oracle: an anchor link under teoz (T104); this line alone is a
  # syntax error on line 2 (T157). Either way it is not a message.
  @parser
  Scenario: An anchor link is refused by name
    Given the diagram:
      """
      @startuml
      {s} <-> {e} : dur
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 participants
    And line 2 is unsupported as "{s} <-> {e}"

  # D26, fixed. Oracle: an unknown colour name is refused; the source
  # becomes a class diagram (probe p023, scratchpad/fix/03).
  @parser
  Scenario: An unknown colour name in the bracket is refused
    Given the diagram:
      """
      @startuml
      A -[#zzz]> B
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And line 2 is unsupported as "#zzz"

  # ------------------------------------------------------------------
  # The renderer: what the folds must produce, from the oracle's drawing.
  # ------------------------------------------------------------------

  # T4, D13: the columns follow written order even though B sends.
  @renderer
  Scenario: A leftward arrow keeps its participants in written order
    Given the diagram:
      """
      @startuml
      A <- B
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: A, B

  # T141
  @renderer
  Scenario: A reversed arrow between new names draws them in written order
    Given the diagram:
      """
      @startuml
      Zed <- Amy : x
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Zed, Amy

  # T68, D17
  @renderer
  Scenario: -- closes the bar of the message's sender
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> A -- : y
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2

  # T151, D17
  @renderer
  Scenario: -- on a message to an active target leaves the target active
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      A -> B -- : y
      A -> B : z
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 1 at message 3

  # T152
  @renderer
  Scenario: ++ opens the bar at the message that carries it
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> B ++ : y
      A -> B : z
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 0 at message 1
    And participant "B" has activation depth 1 at message 2

  # T74
  @renderer
  Scenario: ++-- activates the target and leaves it open
    Given the diagram:
      """
      @startuml
      A -> B ++-- : x
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 1 at message 1

  # T69
  @renderer
  Scenario: ** creates the target at its message
    Given the diagram:
      """
      @startuml
      A -> B ** : x
      @enduml
      """
    When it is laid out
    Then participant "B" is created at message 1

  # T70
  @renderer
  Scenario: !! destroys the target at its message
    Given the diagram:
      """
      @startuml
      A -> B !! : x
      @enduml
      """
    When it is laid out
    Then participant "B" is destroyed at message 1

  # T129
  @renderer
  Scenario: A message after a destruction is still drawn
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> B !! : y
      A -> B : z
      @enduml
      """
    When it is laid out
    Then participant "B" is destroyed at message 2
    And message 3 is drawn below message 2

  # T48
  @renderer
  Scenario: A hidden message keeps its row
    Given the diagram:
      """
      @startuml
      A -[hidden]> B
      A -> B : visible
      @enduml
      """
    When it is laid out
    Then message 2 is drawn below message 1

  # ------------------------------------------------------------------
  # Hypotheses: UNMEASURED in the spec (S4 cites the code, no probe).
  # ------------------------------------------------------------------

  # S4: CommandArrow.java:446-450 -- under autoactivate a dotted message
  # with a normal head and no activation spec deactivates its sender.
  @unmeasured @renderer
  Scenario: Under autoactivate a dotted reply closes the sender's bar
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B : x
      B --> A : y
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2

  # G2: dressing2 is `_?>>?(?:[ox][%s]|\(\d+\))?` (CommandArrow.java:124),
  # so an inclination and a terminator cannot share the right end.
  # Measured 2026-09-26: exit 200 (probe scratchpad/fix/03/p058.puml).
  @oracle
  Scenario: An inclination and a cross on the same end are a syntax error
    Given the diagram:
      """
      @startuml
      A ->(10)x B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # G2, Open question 9: the parser agrees with the oracle's exit 200.
  @parser
  Scenario: The parser refuses an inclination and a cross on the same end
    Given the diagram:
      """
      @startuml
      A ->(10)x B : x
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # T160: D26 re-measured in a diagram the oracle reads as a sequence
  # diagram. The exit 0 a probe with no participant line sees is the
  # class-diagram fallback.
  @parser
  Scenario: An unknown colour in the bracket is refused in a sequence diagram
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      A -[#yllow]> B : m
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#yllow"
    And it is not renderable

  # T160 (control)
  @parser
  Scenario: A colour the oracle knows in the bracket is kept
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      A -[#yellow]> B : m
      @enduml
      """
    When it is parsed
    Then there are 1 messages
    And it is renderable
