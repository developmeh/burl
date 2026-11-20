# Participants: declarations, ids and aliases, kinds, stereotypes, colours,
# order, box, create, multi-line names, the hyphen rule, hide unlinked.
#
# Spec: ../formal-spec/02-participants.md. "Transcript N" below is that
# document's transcript N, run under PlantUML 1.2026.3.
# Numbering: elements count every body line the parser keeps (the
# @startuml/@enduml frame is not an element; box/end box make none);
# messages count only messages. "line n" is 1-based with @startuml as 1.
# A "# DEFECT Dn" scenario pins what burl does today where the spec's
# "Where burl differs" row Dn says it is wrong; it flips when fixed.

Feature: Participants

  # Transcript 1. CONFORMANCE.md: `reads every participant kind keyword`
  @parser
  Scenario: Each of the eight kind keywords declares a participant of that kind
    Given the diagram:
      """
      @startuml
      participant P1
      actor A1
      boundary B1
      control C1
      entity E1
      database D1
      collections K1
      queue Q1
      P1 -> Q1
      @enduml
      """
    When it is parsed
    Then there are 8 participants
    And participant "P1" is a participant
    And participant "A1" is a actor
    And participant "B1" is a boundary
    And participant "C1" is a control
    And participant "E1" is a entity
    And participant "D1" is a database
    And participant "K1" is a collections
    And participant "Q1" is a queue

  # Transcript 1
  @oracle
  Scenario: The oracle draws the eight kinds in declaration order
    Given the diagram:
      """
      @startuml
      participant P1
      actor A1
      boundary B1
      control C1
      entity E1
      database D1
      collections K1
      queue Q1
      P1 -> Q1
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: P1, A1, B1, C1, E1, D1, K1, Q1

  # Transcript 2
  @parser
  Scenario: Kind keywords are case-insensitive
    Given the diagram:
      """
      @startuml
      PARTICIPANT Foo
      Actor Bar
      Foo -> Bar
      @enduml
      """
    When it is parsed
    Then participant "Foo" is a participant
    And participant "Bar" is a actor

  # Transcript 2
  @oracle
  Scenario: The oracle accepts kind keywords in any case
    Given the diagram:
      """
      @startuml
      PARTICIPANT Foo
      Actor Bar
      Foo -> Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Foo, Bar

  # Transcript 3. CONFORMANCE.md: `takes the id from the unquoted half of an alias, whichever side it is on`
  @parser
  Scenario: A quoted name before as is the display and the unquoted code after it is the id
    Given the diagram:
      """
      @startuml
      participant "Long Name" as L
      L -> Bob
      @enduml
      """
    When it is parsed
    Then there are 2 participants
    And participant "L" is displayed as "Long Name"
    And participant "L" was declared

  # Transcript 4. CONFORMANCE.md: `takes the id from the unquoted half of an alias, whichever side it is on`
  @parser
  Scenario: An unquoted code before as is the id and the quoted name after it is the display
    Given the diagram:
      """
      @startuml
      participant L as "Long Name"
      L -> Bob
      @enduml
      """
    When it is parsed
    Then there are 2 participants
    And participant "L" is displayed as "Long Name"

  # Transcript 5
  @parser
  Scenario: When both halves of as are unquoted the right-hand one is the id
    Given the diagram:
      """
      @startuml
      participant Foo as Bar
      Bar -> X
      Foo -> X
      @enduml
      """
    When it is parsed
    Then participant "Bar" is displayed as "Foo"
    And participant "Foo" was not declared
    And the participants are ordered Bar, X, Foo

  # Transcript 5
  @oracle
  Scenario: When both halves of as are unquoted the oracle takes the right-hand one as the id
    Given the diagram:
      """
      @startuml
      participant Foo as Bar
      Bar -> X
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Foo, X, Foo

  # Transcript 6. CONFORMANCE.md: `refuses a declaration that quotes both halves of as, as the reference implementation does`
  @parser
  Scenario: A declaration that quotes both halves of as is refused
    Given the diagram:
      """
      @startuml
      participant "Foo" as "Bar"
      Foo -> X
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"
    And it is not renderable

  # Transcript 6
  @oracle
  Scenario: The oracle rejects a declaration that quotes both halves of as
    Given the diagram:
      """
      @startuml
      participant "Foo" as "Bar"
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 7
  @parser
  Scenario: A quoted name with no alias is itself the id
    Given the diagram:
      """
      @startuml
      participant "Foo Bar"
      "Foo Bar" -> X
      @enduml
      """
    When it is parsed
    Then there are 2 participants
    And participant "Foo Bar" was declared
    And message 1 goes from "Foo Bar" to "X"

  # Transcript 8
  @oracle
  Scenario: The oracle rejects a space in an unquoted id
    Given the diagram:
      """
      @startuml
      participant Foo Bar
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 8. D7, fixed
  @parser
  Scenario: burl refuses a space in an unquoted id
    Given the diagram:
      """
      @startuml
      participant Foo Bar
      Foo -> X
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"
    And it is not renderable
    And participant "Foo" was not declared

  # Transcript 9
  @parser
  Scenario: Letters, digits, dot, at-sign and underscore may form an unquoted id
    Given the diagram:
      """
      @startuml
      participant a.b@c_d9
      participant Ünï
      a.b@c_d9 -> Ünï
      @enduml
      """
    When it is parsed
    Then participant "a.b@c_d9" was declared
    And participant "Ünï" was declared
    And message 1 goes from "a.b@c_d9" to "Ünï"

  # Transcript 9
  @oracle
  Scenario: The oracle accepts Unicode letters, digits, dot, at-sign and underscore in an unquoted id
    Given the diagram:
      """
      @startuml
      participant a.b@c_d9
      participant Ünï
      a.b@c_d9 -> Ünï
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle draws, left to right: a.b@c_d9, Ünï

  # Transcript 10
  @oracle
  Scenario: The oracle rejects a dollar sign in an unquoted id
    Given the diagram:
      """
      @startuml
      participant Foo$Bar
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 10. D7, fixed
  @parser
  Scenario: burl refuses a dollar sign in an unquoted id
    Given the diagram:
      """
      @startuml
      participant Foo$Bar
      Foo -> X
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"
    And it is not renderable
    And participant "Foo$Bar" does not exist

  # Transcript 11
  @oracle
  Scenario: The oracle treats typographic double quotes as quotes
    Given the diagram:
      """
      @startuml
      participant “Foo Bar”
      "Foo Bar" -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Foo Bar, X

  # Transcript 11. D8, fixed
  @parser
  Scenario: Typographic double quotes quote a declared id
    Given the diagram:
      """
      @startuml
      participant “Foo Bar”
      "Foo Bar" -> X
      @enduml
      """
    When it is parsed
    Then participant "Foo Bar" was declared
    And there are 2 participants
    And the participants are ordered Foo Bar, X

  # Transcript 12
  @oracle
  Scenario: The oracle rejects an empty quoted id
    Given the diagram:
      """
      @startuml
      participant ""
      A -> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 12. D18, fixed
  @parser
  Scenario: burl refuses an empty quoted id
    Given the diagram:
      """
      @startuml
      participant ""
      A -> B
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"
    And it is not renderable
    And there are 2 participants

  # Transcript 13. CONFORMANCE.md: `reads an alias, a stereotype and a colour off one declaration`
  @parser
  Scenario: A stereotype is read off a declaration
    Given the diagram:
      """
      @startuml
      participant Foo <<Service>>
      participant Bar << (C,#ADD1B2) Svc >>
      Foo -> Bar
      @enduml
      """
    When it is parsed
    Then participant "Foo" has stereotype "Service"
    And participant "Bar" has stereotype " (C,#ADD1B2) Svc "

  # Transcript 13
  @oracle
  Scenario: The oracle draws a stereotype above the name and a spot as a circled letter
    Given the diagram:
      """
      @startuml
      participant Foo <<Service>>
      participant Bar << (C,#ADD1B2) Svc >>
      Foo -> Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "<<Service>>"
    And the oracle's output contains "C << Svc >>"

  # Transcript 14
  @oracle
  Scenario: Two stereotypes in a row are one stereotype to the oracle
    Given the diagram:
      """
      @startuml
      participant Foo <<A>> <<B>>
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "<<A>><<B>>"

  # Transcript 15
  @parser
  Scenario: A stereotype may follow the id with no space
    Given the diagram:
      """
      @startuml
      participant Foo<<S>>
      Foo -> X
      @enduml
      """
    When it is parsed
    Then participant "Foo" has stereotype "S"
    And there are 2 participants

  # Transcript 16a
  @oracle
  Scenario: The oracle rejects a line-colour form on a participant as no such colour
    Given the diagram:
      """
      @startuml
      participant Foo #red
      participant Bar #red-blue
      participant Baz #line:red
      participant Qux #back:blue;line:green
      Foo -> Qux
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports "No such color" on line 4

  # Transcript 16c
  @oracle
  Scenario: A colour may follow the id with no space
    Given the diagram:
      """
      @startuml
      participant Foo#red
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Foo, X

  # Transcript 16c. D6, fixed
  @parser
  Scenario: A colour that abuts the id ends the id
    Given the diagram:
      """
      @startuml
      participant Foo#red
      Foo -> X
      @enduml
      """
    When it is parsed
    Then participant "Foo" was declared
    And participant "Foo" has colour "#red"
    And participant "Foo#red" does not exist
    And there are 2 participants

  # Transcript 16d
  @oracle
  Scenario: The oracle rejects a colour of one character
    Given the diagram:
      """
      @startuml
      participant Foo #F
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 16f
  @oracle
  Scenario: The oracle rejects an unknown colour name
    Given the diagram:
      """
      @startuml
      participant Foo #ADD1B2
      participant Bar #nosuchcolour
      Foo -> Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports "No such color" on line 3

  # Transcript 16f. D6, fixed
  @parser
  Scenario: burl refuses an unknown colour name, naming the colour
    Given the diagram:
      """
      @startuml
      participant Foo #ADD1B2
      participant Bar #nosuchcolour
      Foo -> Bar
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "#nosuchcolour"
    And it is not renderable
    And participant "Foo" has colour "#ADD1B2"
    And participant "Bar" was not declared

  # Transcript 16e
  @parser
  Scenario: A named or hex colour is recorded as written
    Given the diagram:
      """
      @startuml
      participant Foo #red
      actor Bar #FF0000
      Foo -> Bar
      @enduml
      """
    When it is parsed
    Then participant "Foo" has colour "#red"
    And participant "Bar" has colour "#FF0000"
    And participant "Bar" is a actor

  # Transcript 17
  @oracle
  Scenario: The oracle has no double-hash colour form on a participant
    Given the diagram:
      """
      @startuml
      participant Foo ##red
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 18
  @oracle
  Scenario: The oracle rejects a colour written before order
    Given the diagram:
      """
      @startuml
      participant Foo #red order 1
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 18. D5, fixed
  @parser
  Scenario: burl refuses a colour written before order
    Given the diagram:
      """
      @startuml
      participant Foo #red order 1
      Foo -> X
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"
    And it is not renderable

  # Transcript 18
  @oracle
  Scenario: The oracle accepts order followed by a colour
    Given the diagram:
      """
      @startuml
      participant Foo order 1 #red
      X -> Foo
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: X, Foo

  # Transcript 19
  @oracle
  Scenario: The oracle rejects a stereotype written after order
    Given the diagram:
      """
      @startuml
      participant Foo order 10 <<S>>
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 19
  @parser
  Scenario: A stereotype followed by order sets both
    Given the diagram:
      """
      @startuml
      participant Foo <<S>> order 10
      Foo -> X
      @enduml
      """
    When it is parsed
    Then participant "Foo" has stereotype "S"
    And participant "Foo" has order 10
    And the participants are ordered X, Foo

  # Transcript 21
  @parser
  Scenario: One declaration may carry an alias, an order and a colour together
    Given the diagram:
      """
      @startuml
      participant "Long" as L order 5 #red
      participant Other
      L -> Other
      @enduml
      """
    When it is parsed
    Then participant "L" is displayed as "Long"
    And participant "L" has order 5
    And participant "L" has colour "#red"
    And the participants are ordered Other, L

  # Transcript 23. CONFORMANCE.md: `puts every unordered participant before every ordered one, whatever the source order`
  @parser
  Scenario: An order written on the first line still draws after every unordered participant
    Given the diagram:
      """
      @startuml
      participant Big order 99
      Zed -> Amy
      @enduml
      """
    When it is parsed
    Then the participants are ordered Zed, Amy, Big

  # Transcript 23
  @oracle
  Scenario: The oracle draws a participant of order 99 after two of order 0
    Given the diagram:
      """
      @startuml
      participant Big order 99
      Zed -> Amy
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Zed, Amy, Big

  # Transcript 24
  @oracle
  Scenario: The oracle draws a later participant of order 1 after earlier ones of order 0
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Later order 1
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Zed, Amy, Later

  # Transcript 25
  @oracle
  Scenario: The oracle draws an order 0 declared last in last place
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Zero order 0
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Zed, Amy, Zero

  # Transcript 26. CONFORMANCE.md: `does not let a low order number jump ahead of an unordered participant`
  @parser
  Scenario: Declared participants with an order draw after undeclared ones without
    Given the diagram:
      """
      @startuml
      participant Third order 30
      participant First order 10
      Zed -> Amy
      First -> Third
      @enduml
      """
    When it is parsed
    Then the participants are ordered Zed, Amy, First, Third

  # Transcript 26
  @oracle
  Scenario: The oracle draws declared ordered participants after undeclared unordered ones
    Given the diagram:
      """
      @startuml
      participant Third order 30
      participant First order 10
      Zed -> Amy
      First -> Third
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Zed, Amy, First, Third

  # Transcript 27. CONFORMANCE.md: `sorts the ordered participants among themselves, ascending`
  @parser
  Scenario: Ordered participants sort among themselves ascending
    Given the diagram:
      """
      @startuml
      participant Last order 30
      participant Middle order 20
      participant First order 10
      First -> Last
      @enduml
      """
    When it is parsed
    Then the participants are ordered First, Middle, Last

  # Transcript 27
  @oracle
  Scenario: The oracle sorts ordered participants ascending
    Given the diagram:
      """
      @startuml
      participant Last order 30
      participant Middle order 20
      participant First order 10
      First -> Last
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: First, Middle, Last

  # Transcript 28
  @oracle
  Scenario: The oracle draws a re-declared participant last
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Zed order 99
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Amy, Zed

  # Transcript 29
  @oracle
  Scenario: A negative order draws before every participant without an order
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Neg order -1
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Neg, Zed, Amy

  # Transcript 29. D2, fixed
  @parser
  Scenario: A negative order draws before every participant without an order
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Neg order -1
      @enduml
      """
    When it is parsed
    Then the participants are ordered Neg, Zed, Amy

  # Transcript 30
  @oracle
  Scenario: Order 0 is the same as no order
    Given the diagram:
      """
      @startuml
      participant Zero order 0
      Zed -> Amy
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Zero, Zed, Amy

  # Transcript 30. D2, fixed
  @parser
  Scenario: Order 0 is the same as no order
    Given the diagram:
      """
      @startuml
      participant Zero order 0
      Zed -> Amy
      @enduml
      """
    When it is parsed
    Then participant "Zero" has order 0
    And the participants are ordered Zero, Zed, Amy

  # Transcript 31
  @oracle
  Scenario: Participants with equal order keep their declaration order
    Given the diagram:
      """
      @startuml
      participant A order 5
      participant B order 5
      participant C order 1
      A -> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: C, A, B

  # Transcript 31
  @parser
  Scenario: Participants with equal order keep their declaration order
    Given the diagram:
      """
      @startuml
      participant A order 5
      participant B order 5
      participant C order 1
      A -> B
      @enduml
      """
    When it is parsed
    Then the participants are ordered C, A, B

  # Transcript 32
  @parser
  Scenario: The order keyword is case-insensitive
    Given the diagram:
      """
      @startuml
      participant A ORDER 5
      Zed -> Amy
      @enduml
      """
    When it is parsed
    Then participant "A" has order 5
    And the participants are ordered Zed, Amy, A

  # Transcript 33
  @oracle
  Scenario: The oracle rejects an order of eight digits
    Given the diagram:
      """
      @startuml
      participant Big order 12345678
      Zed -> Amy
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 33. D4, fixed
  @parser
  Scenario: burl refuses an order of eight digits
    Given the diagram:
      """
      @startuml
      participant Big order 12345678
      Zed -> Amy
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "participant"
    And it is not renderable
    And participant "Big" does not exist

  # Transcript 33
  @oracle
  Scenario: The oracle accepts an order of seven digits
    Given the diagram:
      """
      @startuml
      participant Big order 1234567
      Zed -> Amy
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Zed, Amy, Big

  # Transcript 34
  @oracle
  Scenario: An id may run straight into the order keyword
    Given the diagram:
      """
      @startuml
      participant Aorder 1
      Zed -> Amy
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Zed, Amy, A

  # Transcript 34. D9, fixed
  @parser
  Scenario: An id may run straight into the order keyword
    Given the diagram:
      """
      @startuml
      participant Aorder 1
      Zed -> Amy
      @enduml
      """
    When it is parsed
    Then participant "A" was declared
    And participant "A" has order 1
    And participant "Aorder" does not exist
    And the participants are ordered Zed, Amy, A

  # Transcript 35
  @oracle
  Scenario: Re-declaring a participant moves it to the end of its order group
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Zed
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Amy, Zed

  # Transcript 35. D3, fixed
  @parser
  Scenario: Re-declaring a participant moves it to the end of its order group
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Zed
      @enduml
      """
    When it is parsed
    Then the participants are ordered Amy, Zed
    And participant "Zed" was declared
    And element 2 is a ParticipantDecl

  # Transcript 36
  @oracle
  Scenario: Re-declaring a participant ignores the order it gives
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Zed order -5
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Amy, Zed

  # Transcript 36. D2, D3, fixed
  @parser
  Scenario: Re-declaring a participant ignores the order it gives
    Given the diagram:
      """
      @startuml
      Zed -> Amy
      participant Zed order -5
      @enduml
      """
    When it is parsed
    Then the participants are ordered Amy, Zed
    And participant "Zed" has no order

  # Transcript 37
  @oracle
  Scenario: Re-declaring a participant ignores the kind it gives
    Given the diagram:
      """
      @startuml
      Bob -> Alice
      actor Bob
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob
    And the oracle's output contains "│Bob│"

  # Transcript 37. D3, fixed
  @parser
  Scenario: Re-declaring a participant ignores the kind it gives
    Given the diagram:
      """
      @startuml
      Bob -> Alice
      actor Bob
      @enduml
      """
    When it is parsed
    Then participant "Bob" is a participant
    And the participants are ordered Alice, Bob

  # Transcript 38
  @oracle
  Scenario: Re-declaring a participant ignores the display it would default to
    Given the diagram:
      """
      @startuml
      participant "Foo" as L2
      participant L2
      L2 -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Foo, X

  # Transcript 38. D3, fixed
  @parser
  Scenario: Re-declaring a participant ignores the display it would default to
    Given the diagram:
      """
      @startuml
      participant "Foo" as L2
      participant L2
      L2 -> X
      @enduml
      """
    When it is parsed
    Then participant "L2" is displayed as "Foo"
    And the participants are ordered L2, X

  # Transcript 39. CONFORMANCE.md row "A participant's display name is not an addressable id"
  @parser
  Scenario: A display name is not an id, and naming it makes a new participant
    Given the diagram:
      """
      @startuml
      participant "Long Name" as L
      "Long Name" -> Bob
      @enduml
      """
    When it is parsed
    Then there are 3 participants
    And participant "Long Name" was not declared
    And message 1 goes from "Long Name" to "Bob"

  # Transcript 39
  @oracle
  Scenario: The oracle draws a second column for a message that names a display
    Given the diagram:
      """
      @startuml
      participant "Long Name" as L
      "Long Name" -> Bob
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Long Name, Long Name, Bob

  # Transcript 40
  @parser
  Scenario: A quoted endpoint names the participant whose id is its content
    Given the diagram:
      """
      @startuml
      participant "Foo" as Bar
      "Bar" -> X
      @enduml
      """
    When it is parsed
    Then there are 2 participants
    And message 1 goes from "Bar" to "X"

  # Transcript 40
  @oracle
  Scenario: The oracle resolves a quoted endpoint to the id it quotes
    Given the diagram:
      """
      @startuml
      participant "Foo" as Bar
      "Bar" -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Foo, X

  # Transcript 41
  @parser
  Scenario: The left half of an unquoted as is not addressable
    Given the diagram:
      """
      @startuml
      participant Foo as Bar
      Foo -> X
      @enduml
      """
    When it is parsed
    Then there are 3 participants
    And message 1 goes from "Foo" to "X"
    And participant "Foo" was not declared

  # Transcript 80
  @parser
  Scenario: Ids are case-sensitive
    Given the diagram:
      """
      @startuml
      participant Foo
      foo -> X
      @enduml
      """
    When it is parsed
    Then the participants are ordered Foo, foo, X

  # Transcript 80
  @oracle
  Scenario: The oracle treats ids that differ only in case as two participants
    Given the diagram:
      """
      @startuml
      participant Foo
      foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Foo, foo, X

  # Transcript 42
  @oracle
  Scenario: A message may declare an alias inline
    Given the diagram:
      """
      @startuml
      "Long" as L -> Bob
      L -> Bob
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Long, Bob

  # Transcript 42. D17, fixed by area 03 (its D21): the alias is the code
  @parser
  Scenario: An alias declared inline in a message names the participant
    Given the diagram:
      """
      @startuml
      "Long" as L -> Bob
      L -> Bob
      @enduml
      """
    When it is parsed
    Then it is renderable
    And there are 2 messages
    And there are 2 participants
    And participant "L" is displayed as "Long"

  # Transcript 3. CONFORMANCE.md: `creates a participant for every name a message mentions`
  @parser
  Scenario: A name first mentioned by a message is an undeclared participant
    Given the diagram:
      """
      @startuml
      participant "Long Name" as L
      L -> Bob
      @enduml
      """
    When it is parsed
    Then participant "Bob" was not declared
    And participant "Bob" is displayed as "Bob"

  # Transcript 43. CONFORMANCE.md: `records the box a participant was declared inside`
  @parser
  Scenario: A participant declared inside a box belongs to it and one declared before does not
    Given the diagram:
      """
      @startuml
      participant Out
      box "Internal" #LightBlue
      participant A
      participant B
      end box
      Out -> A
      A -> B
      @enduml
      """
    When it is parsed
    Then participant "A" is in box "Internal"
    And participant "B" is in box "Internal"
    And participant "Out" is in no box

  # Transcript 43
  @oracle
  Scenario: The oracle draws a labelled box around the participants declared inside it
    Given the diagram:
      """
      @startuml
      participant Out
      box "Internal" #LightBlue
      participant A
      participant B
      end box
      Out -> A
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Internal" around A, B

  # Transcript 44
  @oracle
  Scenario: A box needs no label
    Given the diagram:
      """
      @startuml
      box
      participant A
      end box
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws an unlabelled box around A

  # Transcript 44. D10a, fixed: an unlabelled box has the empty label
  @parser
  Scenario: A box needs no label
    Given the diagram:
      """
      @startuml
      box
      participant A
      end box
      A -> B
      @enduml
      """
    When it is parsed
    Then participant "A" is in box ""
    And participant "B" is in no box

  # Transcript 45
  @oracle
  Scenario: A box label may be unquoted and endbox closes the box
    Given the diagram:
      """
      @startuml
      box Plain Label #red
      participant A
      endbox
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Plain Label" around A

  # Transcript 45. D10c, fixed
  @parser
  Scenario: A box label may be unquoted and endbox closes the box
    Given the diagram:
      """
      @startuml
      box Plain Label #red
      participant A
      endbox
      A -> B
      @enduml
      """
    When it is parsed
    # The blank before `#red` is the label's, as CommandBoxStart's NAME2
    # reads it (plan 318 note 549, RND-3a).
    Then participant "A" is in box "Plain Label "
    And participant "B" is in no box
    And it is renderable

  # Transcript 46
  @oracle
  Scenario: A box may have a colour and no label
    Given the diagram:
      """
      @startuml
      box #red
      participant A
      end box
      box "Grad" #red-blue
      participant B
      end box
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws an unlabelled box around A
    And the oracle draws box "Grad" around B

  # Transcript 46. D10a, fixed
  @parser
  Scenario: A box may have a colour and no label
    Given the diagram:
      """
      @startuml
      box #red
      participant A
      end box
      box "Grad" #red-blue
      participant B
      end box
      A -> B
      @enduml
      """
    When it is parsed
    Then participant "A" is in box ""
    And participant "B" is in box "Grad"

  # Transcript 47. The classic renderer splits Outer around Inner
  @oracle
  Scenario: A participant declared after an inner box closes is still in the outer box
    Given the diagram:
      """
      @startuml
      box "Outer"
      participant A
      box "Inner"
      participant B
      end box
      participant C
      end box
      A -> B
      B -> C
      @enduml
      """
    When it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle draws box "Outer" around A
    And the oracle draws box "Inner" around B
    And the oracle draws box "Outer" around C

  # Transcript 47. D10b, fixed: C's box is Outer, Inner's parent
  @parser
  Scenario: A participant declared after an inner box closes is still in the outer box
    Given the diagram:
      """
      @startuml
      box "Outer"
      participant A
      box "Inner"
      participant B
      end box
      participant C
      end box
      A -> B
      B -> C
      @enduml
      """
    When it is parsed
    Then participant "A" is in box "Outer"
    And participant "B" is in box "Inner"
    And participant "C" is in box "Outer"

  # Transcript 48
  @oracle
  Scenario: Under teoz a nested box is drawn inside its parent
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      box "Outer"
      participant A
      box "Inner"
      participant B
      end box
      participant C
      end box
      A -> B
      B -> C
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Outer" around A, B, C
    And the oracle draws box "Inner" around B

  # Transcript 49
  @oracle
  Scenario: The oracle rejects end box with no box open
    Given the diagram:
      """
      @startuml
      end box
      A -> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports "Missing starting box" on line 2

  # Transcript 49. D10d, fixed
  @parser
  Scenario: burl refuses end box with no box open
    Given the diagram:
      """
      @startuml
      end box
      A -> B
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "end box"
    And it is not renderable
    And there are 2 participants

  # Transcript 50
  @oracle
  Scenario: An unclosed box runs to the end of the diagram
    Given the diagram:
      """
      @startuml
      box "Open"
      participant A
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle draws box "Open" around A, B

  # Transcript 50
  @parser
  Scenario: An unclosed box runs to the end of the diagram
    Given the diagram:
      """
      @startuml
      box "Open"
      participant A
      A -> B
      @enduml
      """
    When it is parsed
    Then participant "A" is in box "Open"
    And participant "B" is in box "Open"

  # Transcript 51
  @oracle
  Scenario: The oracle draws a participant re-declared inside a box inside that box
    Given the diagram:
      """
      @startuml
      Out -> A
      box "Late"
      participant A
      end box
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Late" around A
    And the oracle draws, left to right: Out, A, B

  # Transcript 51
  @parser
  Scenario: Re-declaring a participant inside a box moves it into the box
    Given the diagram:
      """
      @startuml
      Out -> A
      box "Late"
      participant A
      end box
      A -> B
      @enduml
      """
    When it is parsed
    Then participant "A" is in box "Late"
    And participant "Out" is in no box
    And participant "B" is in no box

  # Transcript 52
  @oracle
  Scenario: A participant a message creates inside a box belongs to it
    Given the diagram:
      """
      @startuml
      box "Implicit"
      A -> B
      end box
      B -> C
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Implicit" around A, B

  # Transcript 52
  @parser
  Scenario: A participant a message creates inside a box belongs to it
    Given the diagram:
      """
      @startuml
      box "Implicit"
      A -> B
      end box
      B -> C
      @enduml
      """
    When it is parsed
    Then participant "A" is in box "Implicit"
    And participant "B" is in box "Implicit"
    And participant "C" is in no box

  # Transcript 53
  @oracle
  Scenario: A box does not reorder the participants
    Given the diagram:
      """
      @startuml
      participant Z
      box "Mid"
      participant A
      end box
      participant Y
      Z -> A
      A -> Y
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Mid" around A
    And the oracle draws, left to right: Z, A, Y

  # Transcript 53
  @parser
  Scenario: A box does not reorder the participants
    Given the diagram:
      """
      @startuml
      participant Z
      box "Mid"
      participant A
      end box
      participant Y
      Z -> A
      A -> Y
      @enduml
      """
    When it is parsed
    Then the participants are ordered Z, A, Y

  # Transcript 54
  @oracle
  Scenario: Two boxes with the same label are two boxes
    Given the diagram:
      """
      @startuml
      box "Same"
      participant A
      end box
      participant M
      box "Same"
      participant B
      end box
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Same" around A
    And the oracle draws box "Same" around B

  # Transcript 55
  @oracle
  Scenario: The end box keywords are case-insensitive and may be spaced
    Given the diagram:
      """
      @startuml
      box "Case"
      participant A
      END  BOX
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Case" around A

  # Transcript 55
  @parser
  Scenario: The end box keywords are case-insensitive and may be spaced
    Given the diagram:
      """
      @startuml
      box "Case"
      participant A
      END  BOX
      A -> B
      @enduml
      """
    When it is parsed
    Then participant "A" is in box "Case"
    And participant "B" is in no box

  # Transcript 57
  @oracle
  Scenario: A participant declared before a box and mentioned inside it stays outside
    Given the diagram:
      """
      @startuml
      participant A
      box "Late"
      A -> B
      end box
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle draws box "Late" around B

  # Transcript 57
  @parser
  Scenario: A participant declared before a box and mentioned inside it stays outside
    Given the diagram:
      """
      @startuml
      participant A
      box "Late"
      A -> B
      end box
      @enduml
      """
    When it is parsed
    Then participant "A" is in no box
    And participant "B" is in box "Late"

  # Transcript 58
  @parser
  Scenario: create names the participant a later message creates
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create Carl
      Alice -> Carl : new
      @enduml
      """
    When it is parsed
    Then element 2 is a Lifeline
    And the lifeline at element 2 creates "Carl"
    And there are 3 participants

  # Transcript 58
  @renderer
  Scenario: A created participant is created at the message that reaches it, not where create is written
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create Carl
      Alice -> Carl : new
      @enduml
      """
    When it is laid out
    Then participant "Carl" is created at message 2

  # Transcript 59
  @oracle
  Scenario: create actor creates an actor
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create actor Carl
      Alice -> Carl : new
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Carl"
    And the oracle's output contains "┌┼┐"

  # Transcript 59. D11, fixed in area 04 (lifelines.cr, create_declaration)
  @parser
  Scenario: burl reads create actor as a declaration of an actor that also creates it
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create actor Carl
      Alice -> Carl : new
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 creates "Carl"
    And participant "Carl" is a actor
    And participant "Carl" was declared
    And there are 3 participants

  # Transcript 60. D11, fixed in area 04 (lifelines.cr, create_declaration)
  @parser
  Scenario: burl reads create with an alias as a declaration that also creates it
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create "Long Carl" as C
      Alice -> C : new
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 creates "C"
    And participant "C" was declared
    And participant "C" is displayed as "Long Carl"
    And there are 3 participants

  # Transcript 62
  @oracle
  Scenario: create with a stereotype declares the participant with that stereotype
    Given the diagram:
      """
      @startuml
      Alice -> Bob
      create Carl <<S>>
      Alice -> Carl
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "<<S>>"

  # Transcript 62. D11, fixed in area 04 (lifelines.cr, create_declaration)
  @parser
  Scenario: burl reads the stereotype after create as the declaration's stereotype
    Given the diagram:
      """
      @startuml
      Alice -> Bob
      create Carl <<S>>
      Alice -> Carl
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 creates "Carl"
    And participant "Carl" has stereotype "S"
    And participant "Carl <<S>>" does not exist

  # Transcript 63
  @renderer
  Scenario: create of an existing participant moves its head to the message that reaches it
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      create Bob
      Alice -> Bob : again
      @enduml
      """
    When it is laid out
    Then participant "Bob" is created at message 2

  # Transcript 64. Both heads stay in the top row, where transcript 63's create moved Bob's
  @oracle
  Scenario: create with a stereotype on an existing participant creates nothing
    Given the diagram:
      """
      @startuml
      Alice -> Bob
      create Bob <<S>>
      Alice -> Bob
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob

  # Transcript 64. D12, fixed in area 04 (lifelines.cr, create_declaration)
  @parser
  Scenario: burl reads create with a stereotype on an existing participant as a re-declaration
    Given the diagram:
      """
      @startuml
      Alice -> Bob
      create Bob <<S>>
      Alice -> Bob
      @enduml
      """
    When it is parsed
    Then element 2 is a ParticipantDecl
    And there are 2 participants

  # Transcript 65
  @oracle
  Scenario: A participant block in square brackets gives a multi-line display
    Given the diagram:
      """
      @startuml
      participant Foo [
        =Title
        ----
        second line
      ]
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "second line"
    And the oracle's output contains "=Title"

  # Transcript 65. D13, fixed: the block is one ParticipantDecl, its display the body lines joined by newlines
  @parser
  Scenario: A participant block in square brackets gives a multi-line display
    Given the diagram:
      """
      @startuml
      participant Foo [
        =Title
        ----
        second line
      ]
      Foo -> X
      @enduml
      """
    When it is parsed
    Then it is renderable
    And element 1 is a ParticipantDecl
    And there are 1 messages
    And participant "Foo" was declared
    And there are 2 participants

  # Transcript 66. D13, fixed
  @parser
  Scenario: Text before the closing bracket of a participant block is dropped
    Given the diagram:
      """
      @startuml
      participant Foo [
      first
      last]
      Foo -> X
      @enduml
      """
    When it is parsed
    Then participant "Foo" is displayed as "first"
    And it is renderable

  # Transcript 68. D13, fixed
  @parser
  Scenario: A participant block may carry an order
    Given the diagram:
      """
      @startuml
      participant Foo order 3 [
      body
      ]
      participant Early order 1
      Foo -> X
      @enduml
      """
    When it is parsed
    Then participant "Foo" has order 3
    And the participants are ordered X, Early, Foo

  # Transcript 66
  @oracle
  Scenario: Text before the closing bracket of a participant block is dropped
    Given the diagram:
      """
      @startuml
      participant Foo [
      first
      last]
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: first, X

  # Transcript 68
  @oracle
  Scenario: A participant block may carry an order
    Given the diagram:
      """
      @startuml
      participant Foo order 3 [
      body
      ]
      participant Early order 1
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: X, Early, body

  # Transcript 69
  @oracle
  Scenario: An actor block is not a sequence construct and the oracle draws a class diagram instead
    Given the diagram:
      """
      @startuml
      actor Foo [
        body
      ]
      Foo -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "├────┤--├─┤"

  # Transcript 69
  @oracle
  Scenario: The oracle settles on the class diagram type for an actor block
    Given the diagram:
      """
      @startuml
      actor Foo [
        body
      ]
      Foo -> X
      @enduml
      """
    When it is syntax-checked by the oracle
    Then the oracle's output contains "CLASS"

  # Transcript 69. D14
  # deliberate: CONFORMANCE.md's rule that burl keeps a sequence diagram a sequence diagram -- the oracle reclassifies the whole source as a class diagram on this line; burl refuses the opening line as a declaration the sequence grammar rejects, and each body line on its own
  @differs
  Scenario: burl keeps an actor block a sequence diagram and refuses its body
    Given the diagram:
      """
      @startuml
      actor Foo [
        body
      ]
      Foo -> X
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "body"
    And it is not renderable

  # Transcript 70
  @oracle
  Scenario: A backslash-n in a quoted display breaks the drawn name
    Given the diagram:
      """
      @startuml
      participant "Line1\nLine2" as L
      L -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Line1"
    And the oracle's output contains "Line2"

  # Transcript 70. D15
  # deliberate: a renderer obligation, not a parse difference -- the parser keeps a display verbatim, the two characters backslash and n, and the renderer must split the drawn name there
  @differs
  Scenario: burl keeps a backslash-n in a display verbatim
    Given the diagram:
      """
      @startuml
      participant "Line1\nLine2" as L
      L -> X
      @enduml
      """
    When it is parsed
    Then participant "L" is displayed as "Line1\nLine2"

  # Transcript 71
  @oracle
  Scenario: The oracle rejects a backslash-n in an unquoted id
    Given the diagram:
      """
      @startuml
      participant L as "Top\nBottom"
      participant Plain\nName
      L -> X
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 3

  # Transcript 71. D7, fixed
  @parser
  Scenario: burl refuses a backslash-n in an unquoted id
    Given the diagram:
      """
      @startuml
      participant L as "Top\nBottom"
      participant Plain\nName
      L -> X
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "participant"
    And it is not renderable
    And participant "L" was declared
    And participant "Plain" does not exist

  # Transcript 72
  @oracle
  Scenario: hide unlinked removes the participants no message touches
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> B
      hide unlinked
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: A, B

  # Transcript 72. D16, resolved 2026-10-04 (Paul: "Implement all now"):
  # burl used to refuse hide unlinked by name; it now drops the column, as the oracle does
  @renderer
  Scenario: burl drops the participant hide unlinked hides
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> B
      hide unlinked
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: A, B

  # Transcript 73
  @oracle
  Scenario: hide @unlinked works from before the declarations
    Given the diagram:
      """
      @startuml
      hide @unlinked
      participant A
      participant B
      participant C
      C -> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: B, C

  # Transcript 74
  @oracle
  Scenario: A participant only activate touches counts as linked
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      participant D
      A -> B
      activate C
      deactivate C
      hide unlinked
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: A, B, C

  # Transcript 75
  @oracle
  Scenario: show unlinked after hide unlinked shows every participant
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      hide unlinked
      show unlinked
      A -> B
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: A, B, C

  # ------------------------------------- renderer: the unlinked fold

  # Transcript 73
  @renderer
  Scenario: hide @unlinked before the declarations drops the participant nobody names
    Given the diagram:
      """
      @startuml
      hide @unlinked
      participant A
      participant B
      participant C
      C -> B
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: B, C

  # Transcript 74
  @renderer
  Scenario: a participant only activate and deactivate name is linked
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      participant D
      A -> B
      activate C
      deactivate C
      hide unlinked
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: A, B, C

  # Transcript 75
  @renderer
  Scenario: show unlinked after hide unlinked draws every participant
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      hide unlinked
      show unlinked
      A -> B
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: A, B, C

  # Transcript 89
  @renderer
  Scenario: hide unlinked after show unlinked hides, because the last line wins
    Given the diagram:
      """
      @startuml
      show unlinked
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob

  # Transcript 83
  @renderer
  Scenario: a participant only a note names is linked
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      note over Idle : n
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob, Idle

  # Transcript 86 (burl reads `ref` since 2026-10-04)
  @renderer
  Scenario: a participant only a ref names is linked
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      ref over Idle : r
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob, Idle

  # Transcript 94
  @renderer
  Scenario: a note with no participant links nobody
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      note left : n
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob

  # Transcript 84
  @renderer
  Scenario: a participant only destroy names is linked
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      destroy Idle
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob, Idle

  # Transcript 87
  @renderer
  Scenario: being inside a box does not link a participant
    Given the diagram:
      """
      @startuml
      hide unlinked
      box "B"
      participant Idle
      end box
      participant Alice
      participant Bob
      Alice -> Bob : hi
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob

  # Transcript 92
  @renderer
  Scenario: a multicast receiver is not linked
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob & Idle : hi
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob

  # Transcript 93
  @renderer
  Scenario: a participant only a found message reaches is linked
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      [-> Idle : found
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob, Idle

  # Transcript 88 -- Late's head is drawn in the body, at its creating message's row. Either link alone keeps it:
  # `create` must be followed by a message to the participant (04, T19), so the two cannot be told apart
  @renderer
  Scenario: a participant create names is kept, linked both by the create and by its creating message
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      Alice -> Bob : hi
      create Late
      Bob -> Late : new
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob, Late

  # ----------------------- hide unlinked that leaves no column (H1, 2026-10-05)

  # Transcript 95: the oracle's empty-diagram error, exit 200
  @parser
  Scenario: hide unlinked that hides the only participant is refused as an empty diagram
    Given the diagram:
      """
      @startuml
      participant A
      hide unlinked
      @enduml
      """
    When it is parsed
    Then it is refused naming "empty diagram"
    And it is not renderable

  # Transcript 96
  @parser
  Scenario: hide unlinked before the only declaration is refused as an empty diagram
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant A
      @enduml
      """
    When it is parsed
    Then it is refused naming "empty diagram"
    And it is not renderable

  # Transcript 97
  @parser
  Scenario: hide unlinked that hides two declared participants is refused as an empty diagram
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      hide unlinked
      @enduml
      """
    When it is parsed
    Then it is refused naming "empty diagram"
    And it is not renderable

  # Transcript 95
  @oracle
  Scenario: The oracle rejects a diagram whose only participant hide unlinked hides
    Given the diagram:
      """
      @startuml
      participant A
      hide unlinked
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 96
  @oracle
  Scenario: The oracle rejects it with hide unlinked before the declaration
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant A
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 3

  # Transcript 98: control
  @parser
  Scenario: A lone declaration with no hide is renderable
    Given the diagram:
      """
      @startuml
      participant A
      @enduml
      """
    When it is parsed
    Then it is renderable

  # Transcript 99: control
  @parser
  Scenario: hide unlinked with a self-message linking the participant is renderable
    Given the diagram:
      """
      @startuml
      participant A
      hide unlinked
      A -> A : s
      @enduml
      """
    When it is parsed
    Then it is renderable

  # Transcript 100: control
  @parser
  Scenario: hide unlinked with a note over the participant is renderable
    Given the diagram:
      """
      @startuml
      participant A
      hide unlinked
      note over A : n
      @enduml
      """
    When it is parsed
    Then it is renderable

  # Transcript 101: control
  @parser
  Scenario: hide unlinked with activate linking the participant is renderable
    Given the diagram:
      """
      @startuml
      participant A
      hide unlinked
      activate A
      @enduml
      """
    When it is parsed
    Then it is renderable

  # Transcript 102: control
  @parser
  Scenario: show unlinked after hide unlinked over a lone declaration is renderable
    Given the diagram:
      """
      @startuml
      participant A
      hide unlinked
      show unlinked
      @enduml
      """
    When it is parsed
    Then it is renderable

  # Transcript 76. On 1.2026.8 CONFORMANCE.md saw a Graphviz reclassification instead
  @oracle
  Scenario: The oracle rejects a hyphen in an unquoted message endpoint as a sequence syntax error
    Given the diagram:
      """
      @startuml
      Foo-Bar -> Baz : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # Transcript 76. CONFORMANCE.md: `refuses an unquoted participant name containing a hyphen`
  @parser
  Scenario: burl refuses a hyphen in an unquoted message endpoint
    Given the diagram:
      """
      @startuml
      Foo-Bar -> Baz : x
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "Foo-Bar"
    And it is not renderable

  # Transcript 77. Exit 200, not 0: see transcript 82
  @oracle
  Scenario: The oracle rejects a hyphen in an unquoted declared id with a welcome-headed error
    Given the diagram:
      """
      @startuml
      participant Foo-Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2
    And the oracle's output contains "Welcome to PlantUML!"

  # Transcript 77. D1, fixed
  @parser
  Scenario: burl refuses a hyphen in an unquoted declared id, naming the id
    Given the diagram:
      """
      @startuml
      participant Foo-Bar
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "Foo-Bar"
    And it is not renderable
    And participant "Foo" does not exist
    And participant "Foo-Bar" does not exist

  # Transcript 78
  @oracle
  Scenario: Declaring a hyphenated name quoted does not make the bare form legal
    Given the diagram:
      """
      @startuml
      participant "Foo-Bar"
      Foo-Bar -> Baz
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 3

  # Transcript 78. CONFORMANCE.md: `accepts the same name once it is quoted`
  @parser
  Scenario: Declaring a hyphenated name quoted does not make the bare form legal
    Given the diagram:
      """
      @startuml
      participant "Foo-Bar"
      Foo-Bar -> Baz
      @enduml
      """
    When it is parsed
    Then participant "Foo-Bar" was declared
    And line 3 is unsupported as "Foo-Bar"

  # Transcript 79
  @oracle
  Scenario: The oracle rejects a hyphenated declaration that follows a valid line
    Given the diagram:
      """
      @startuml
      Alice -> Bob
      participant Foo-Bar
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 3

  # Transcript 79. D1, fixed
  @parser
  Scenario: burl refuses a hyphenated declaration that follows a valid line
    Given the diagram:
      """
      @startuml
      Alice -> Bob
      participant Foo-Bar
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "Foo-Bar"
    And it is not renderable
    And the participants are ordered Alice, Bob

  # Transcript 80
  @oracle
  Scenario: A diagram of only the frame is the welcome diagram and exits 0
    Given the diagram:
      """
      @startuml
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output contains "Welcome to PlantUML!"

  # Transcript 81
  @oracle
  Scenario: A frame around one blank line is an empty description
    Given the diagram:
      """
      @startuml

      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports "Empty description" on line 2

