# The layout model of formal-spec/08-layout.md: columns, rows, bars,
# notes, frames, and the arithmetic between them.
#
# @renderer scenarios are burl's acceptance tests. Their sources carry no
# `!pragma teoz true`, because burl's parser records it as a no-op and
# burl always lays out as teoz (08-layout.md §8.0); the transcripts they
# cite were taken with the pragma under 1.2026.3 and without it under
# 1.2026.8, which agree. They assert orderings and containment, and a
# pixel value only where it is a value of the language (a gap's size).
#
# @oracle scenarios assert the oracle's own geometry, read off
# `oracle.sh svg`. Their sources are the transcripts' probes verbatim,
# pragma included, and every number is one both 1.2026.3 (teoz) and
# 1.2026.8 produce; where the two versions differ the claim is made
# @renderer only, for the 1.2026.8 behaviour, with both values in a
# comment.
#
# Messages are numbered among messages only (Diagram#messages, `[->` and
# `->]` included); elements among everything the parser emits
# (ParticipantDecl and Skinparam included; `hide footbox` emits none). In
# an @oracle source the `!pragma teoz true` line is element 1 (the parser
# records it as a Pragma), so its elements are numbered one higher than
# the same diagram's in an @renderer scenario.

Feature: Layout of a sequence diagram

  # --- 8.2 Columns ---------------------------------------------------

  # T7
  @renderer
  Scenario: Columns are laid out left to right in first-mention order
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: A, B, C
    And the head of "A" is left of the head of "B"
    And the head of "B" is left of the head of "C"

  # T7: heads at 10..32.946, 42.946..66.046, 76.046..98.894
  @oracle
  Scenario: The oracle leaves exactly 10 pixels between adjacent heads
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant B
      participant C
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "B" is 10 pixels right of the right edge of the head of "A"
    And the head of "C" is 10 pixels right of the right edge of the head of "B"

  # T12: the two-line head is 52.136 tall at y 10, B is drawn at 29.068; both end at 62.136
  @renderer
  Scenario: Heads of different heights are bottom-aligned
    Given the diagram:
      """
      @startuml
      participant "two\nlines" as A
      participant B
      A -> B : x
      @enduml
      """
    When it is laid out
    Then the bottom of the head of "A" is 0 pixels below the bottom of the head of "B"
    And the top of the head of "A" is above the top of the head of "B"

  # T13, T14: every kind's lifeline runs through the middle of its head
  @renderer
  Scenario: Every kind of head is centred on its lifeline
    Given the diagram:
      """
      @startuml
      participant P
      actor Ac
      boundary Bo
      control Co
      entity En
      database Da
      collections Cl
      queue Qu
      @enduml
      """
    When it is laid out
    Then the head of "P" is centred on the lifeline of "P"
    And the head of "Ac" is centred on the lifeline of "Ac"
    And the head of "Bo" is centred on the lifeline of "Bo"
    And the head of "Co" is centred on the lifeline of "Co"
    And the head of "En" is centred on the lifeline of "En"
    And the head of "Da" is centred on the lifeline of "Da"
    And the head of "Cl" is centred on the lifeline of "Cl"
    And the head of "Qu" is centred on the lifeline of "Qu"

  # T14: actor X is 27 wide (the glyph), actor "A long name here" 122.928 (the name + 6)
  @oracle
  Scenario: An actor's head is as wide as its glyph or its name, whichever is wider
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      actor X
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "X" is 27 pixels wide

  # A visible stereotype is an italic `«X»` line over the name: the head
  # is one 14-pt line taller (33.068 + 19.068 = 52.136), head and
  # footbox, and the shorter head is bottom-aligned with it. Measured
  # 2026-10-11 on 1.2026.3 and 1.2026.8, which agree (plan 318,
  # lane-puml-stereo). 07 T124's own diagram, labelled `hi`, is 115x176
  # under teoz.
  @oracle
  Scenario: A stereotype makes the head one line taller
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant Alice <<X>>
      Alice -> Bob : hello
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is 52.136 pixels tall
    And the footbox of "Alice" is 52.136 pixels tall
    And the head of "Bob" is 33.068 pixels tall
    And the bottom of the head of "Alice" is 0 pixels below the bottom of the head of "Bob"
    And the head of "Alice" is 44.786 pixels wide
    And the diagram is 117 by 176 pixels

  # Each `<<...>>` part is a line of its own (02 T14: `<<A>> <<B>>` is
  # one capture, drawn `«A»` over `«B»`); one space inside each guillemet
  # pair is trimmed (`<< Svc >>` draws `«Svc»`, 33.306 + 14 wide); a
  # stereotype wider than the name widens the head (121.8136 + 14).
  # Measured 2026-10-11 on 1.2026.3 and 1.2026.8.
  @oracle
  Scenario: Every stereotype part is a line, and the widest line sets the head
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant Foo <<A>> <<B>>
      participant Bar << Svc >>
      participant Baz <<a wide stereotype>>
      Foo -> Baz : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Foo" is 71.204 pixels tall
    And the head of "Bar" is 52.136 pixels tall
    And the head of "Bar" is 47.306 pixels wide
    And the head of "Baz" is 135.8136 pixels wide
    And the diagram is 262 by 215 pixels

  # A glyph kind's stereotype goes under the glyph with the name, and its
  # width counts as the name's would (W: 121.8136 + 6). The canvas is the
  # same on both versions, though their footboxes differ (ruling I takes
  # 1.2026.8's, the text over the glyph). Measured 2026-10-11.
  @oracle
  Scenario: A glyph head's stereotype line widens and lengthens it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      actor P <<X>>
      actor W <<a wide stereotype>>
      participant B
      P -> W : hi
      W -> B : yo
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "P" is left of the lifeline of "W"
    And the diagram is 218 by 298 pixels

  # T11: the long name makes A's box 203.685 wide, and B keeps its 10-pixel gap
  @renderer
  Scenario: A long display name widens only its own column
    Given the diagram:
      """
      @startuml
      participant "A very long participant name" as A
      participant B
      A -> B : x
      @enduml
      """
    When it is laid out
    Then the head of "A" is left of the head of "B"
    And the lifeline of "A" is left of message 1's label

  # T61: "Long Name" -> Bob after an alias makes a second column
  @renderer
  Scenario: A display name used as a name makes a column of its own
    Given the diagram:
      """
      @startuml
      participant "Long Name" as L
      "Long Name" -> Bob : x
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: L, Long Name, Bob

  # --- 8.3 Message rows ----------------------------------------------

  # T5
  @renderer
  Scenario: Each message is drawn below the one before it
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> B : x
      A -> B : x
      @enduml
      """
    When it is laid out
    Then message 2 is drawn below message 1
    And message 3 is drawn below message 2
    And message 1's row is above message 2's row

  # T5: arrows at 75.774, 107.48, 139.186
  @oracle
  Scenario: A one-line message row is 31.706 pixels tall in the oracle
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      A -> B : x
      A -> B : x
      @enduml
      """
    When it is run through the oracle as svg
    Then message 2's arrow is 31.706 pixels below message 1's arrow
    And message 3's arrow is 31.706 pixels below message 2's arrow

  # T6: arrows at 58.068 and 72.068
  @oracle
  Scenario: An unlabeled message row is 14 pixels tall in the oracle
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then message 2's arrow is 14 pixels below message 1's arrow

  # T3: lifeline from 44.068, arrow at 75.774
  @oracle
  Scenario: The first arrow sits 8 plus the label plus 6 below the head row
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's arrow is 31.706 pixels below the top of the lifeline of "A"

  # T4: a second label line moves the arrow down by one line height, 17.706
  @oracle
  Scenario: Each extra label line adds one line height to the row
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x\ny
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's label is drawn on 2 lines
    And message 1's arrow is 49.412 pixels below the top of the lifeline of "A"

  # T3
  @renderer
  Scenario: A label is drawn above its arrow, between the two lifelines
    Given the diagram:
      """
      @startuml
      A -> B : hello
      @enduml
      """
    When it is laid out
    Then message 1's label is above message 1's arrow
    And the lifeline of "A" is left of message 1's label
    And message 1's label is left of the lifeline of "B"

  # T8: lifelines 214.463 apart for a 190.463-wide label. The label
  # starts 7 right of A's lifeline, inside A's head (x 28.473 against the
  # head's right edge 32.946, oracle 2026-10-05), so the label does not
  # clear the head.
  @renderer
  Scenario: A label wider than the gap pushes the target column right
    Given the diagram:
      """
      @startuml
      A -> B : a much much longer label here
      @enduml
      """
    When it is laid out
    Then message 1's label is left of the lifeline of "B"
    And the left edge of message 1's label is 7 pixels right of the lifeline of "A"
    And the lifeline of "B" is 214.463 pixels right of the lifeline of "A"

  # T8
  @oracle
  Scenario: The oracle separates the lifelines by the label width plus 24
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : a much much longer label here
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "B" is 214.463 pixels right of the lifeline of "A"

  # T9: B stays 10 from A; the label passes over B's lifeline
  @renderer
  Scenario: A message that skips a column pushes only its target
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> C : a much much longer label here
      @enduml
      """
    When it is laid out
    Then message 1's label overlaps the lifeline of "B"
    And message 1's label is left of the lifeline of "C"

  # T10: the same 214.463, the label starting 17 right of A's lifeline
  @renderer
  Scenario: A right-to-left label also fits between the lifelines
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      B -> A : a much much longer label here
      @enduml
      """
    When it is laid out
    Then the lifeline of "A" is left of message 1's label
    And message 1's label is left of the lifeline of "B"

  # T3: tip at 52.496, line end at 48.496, lifeline at 54.496
  @oracle
  Scenario: The arrowhead's tip stops 2 pixels short of the target lifeline
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "B" is 2 pixels right of the right edge of message 1's arrow

  # T57: 42.719 between the lifelines instead of 33.023
  @oracle
  Scenario: An autonumber is part of the label's width
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      autonumber
      A -> B : x
      A -> B : y
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "B" is 42.719 pixels right of the lifeline of "A"

  # --- 8.4 Label placement -------------------------------------------

  # T53: x at C_A + 7, y at C_A + 17
  @renderer
  Scenario: A label is left-aligned on its arrow by default
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> C : x
      C -> A : y
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned left
    And message 2's label is aligned left

  # T53: x at 51.033, the arrow's midpoint less half the label
  @renderer
  Scenario: sequenceMessageAlign center centres the label on its arrow
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign center
      participant A
      participant B
      participant C
      A -> C : x
      C -> A : y
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned center
    And message 2's label is aligned center

  # T53
  @renderer
  Scenario: sequenceMessageAlign right puts the label at the arrow's right end
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign right
      participant A
      participant B
      participant C
      A -> C : x
      C -> A : y
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned right
    And message 2's label is aligned right

  # T53: x left, y right
  @renderer
  Scenario: sequenceMessageAlign direction aligns each label toward its arrow's start
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign direction
      participant A
      participant B
      participant C
      A -> C : x
      C -> A : y
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned left
    And message 2's label is aligned right

  # T52: at 10 pixels no two words fit on a line, so every word has its own
  @renderer
  Scenario: maxMessageSize wraps a label at word boundaries
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize 10
      A -> B : a much much longer label here
      @enduml
      """
    When it is laid out
    Then message 1's label is drawn on 6 lines

  # T52: `averyveryverylongsingleword` stays one 180.089-wide line at 60
  @renderer
  Scenario: maxMessageSize never breaks a word
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize 60
      A -> B : averyveryverylongsingleword
      @enduml
      """
    When it is laid out
    Then message 1's label is drawn on 1 lines

  # T52: `a much` / `much` / `longer` / `label` / `here` in the oracle's font
  @oracle
  Scenario: maxMessageSize is a width in pixels
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam maxMessageSize 60
      A -> B : a much much longer label here
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's label is drawn on 5 lines
    And the lifeline of "B" is 69.136 pixels right of the lifeline of "A"

  # T54: `A <-- B : y` has its arrow at 87.774 and the label below
  @renderer
  Scenario: responseMessageBelowArrow puts a right-to-left written reply's label below the arrow
    Given the diagram:
      """
      @startuml
      skinparam responseMessageBelowArrow true
      A -> B : x
      A <-- B : y
      @enduml
      """
    When it is laid out
    Then message 2's label is drawn below its arrow
    And message 1's label is above message 1's arrow

  # T54: `B --> A : y` is drawn as without the skinparam
  @renderer
  Scenario: responseMessageBelowArrow leaves a left-to-right written reply alone
    Given the diagram:
      """
      @startuml
      skinparam responseMessageBelowArrow true
      A -> B : x
      B --> A : y
      @enduml
      """
    When it is laid out
    Then message 2's label is above message 2's arrow

  # --- 8.5 Self-messages ---------------------------------------------

  # T21: loop from 21.473 to 63.473, B at 71.473
  @renderer
  Scenario: A self-message loops to the right of its lifeline, clear of the next column
    Given the diagram:
      """
      @startuml
      A -> A : x
      A -> B
      @enduml
      """
    When it is laid out
    Then the lifeline of "A" is left of the self-loop of message 1
    And the self-loop of message 1 is left of the lifeline of "B"
    And message 1's label is above the self-loop of message 1

  @parser
  Scenario: A message from a participant to itself is a self-message
    Given the diagram:
      """
      @startuml
      A -> A : x
      A -> B
      @enduml
      """
    When it is parsed
    Then message 1 is a self-message

  # T21: legs at 75.774 and 88.774, x 21.473..63.473; B 50 right of A
  @oracle
  Scenario: The oracle's self-loop is 42 by 13 and reserves 50 pixels
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> A : x
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 1 is 42 pixels wide
    And the self-loop of message 1 is 13 pixels tall
    And the lifeline of "B" is 50 pixels right of the lifeline of "A"

  # T72: a destroy at depth 2 closes the inner bar only; the cross is centred on it, and the outer bar runs to the body's bottom
  @oracle
  Scenario: The oracle centres a destroy at depth 2 on the inner bar and leaves the outer bar open
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : a
      A -> B ++ : b
      A -> B !! : d
      @enduml
      """
    When it is run through the oracle as svg
    Then the destroy cross of "B" is centred 5 pixels right of the lifeline of "B"
    And the activation bar of "B" at message 1 is 81.412 pixels tall
    And the activation bar of "B" at message 3 is 31.706 pixels tall

  # T73: the self ++ bar is still open at the destroy, so it runs to the body's bottom (138.48), past 1.2026.8's cut (128.48)
  @oracle
  Scenario: The oracle runs a bar still open at a destroy to the bottom of the body
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      C -> C ++ : s
      A -> C : y
      activate C
      destroy C
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "C" at message 1 is 49.706 pixels tall

  # T74: a bar opened after the destroy is drawn (102.774, 18 tall) and adds nothing to the reach: 116 = 55.056 + 50 + 10, not 121
  @oracle
  Scenario: The oracle draws a bar opened after a destroy without widening the canvas for it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> D : y
      destroy D
      D --> D ++
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "D" at message 2 is 18 pixels tall
    And the diagram is 116 by 165 pixels

  # T75: a second destroy of the same participant draws nothing (one cross in both oracles)
  @oracle
  Scenario: The oracle draws one cross for two destroys of one participant
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : y
      destroy B
      destroy B
      @enduml
      """
    When it is run through the oracle as svg
    Then the destroy cross of "B" is 18 pixels wide

  # T77: destroys on two messages; 1.2026.8 cuts the lifeline at the first (83.774, 8 below message 1's arrow)
  @renderer
  Scenario: Destroys on two messages cut the lifeline at the first
    Given the diagram:
      """
      @startuml
      A -> B : x
      destroy B
      A -> B : y
      destroy B
      @enduml
      """
    When it is laid out
    Then the bottom of the lifeline of "B" is 8 pixels below message 1's arrow

  # T78: the bar T50 drops with its cross still counts toward the reach: 123 = 57.103 + 5 + 50 + 10, not 118
  @oracle
  Scenario: The oracle counts a bar dropped with its destroy toward the reach of a self-message
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      B -> B : s
      A -> B ++ : y
      destroy B
      @enduml
      """
    When it is run through the oracle as svg
    Then the diagram is 123 by 215 pixels

  # T88 (1.2026.8; Paul, 2026-10-05: the free destroy follows 1.2026.8, which 1.2026.3 does not draw): an 18-tall row, the cross 9 below its top, B's lifeline stopped at its top
  @renderer
  Scenario: A destroy with no message to attach to is a row 18 tall with the cross in it
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> A : y
      destroy B
      @enduml
      """
    When it is laid out
    Then the row of element 3 is 18 pixels tall
    And the destroy cross of "B" is centred on the lifeline of "B"
    And the top of the destroy cross of "B" is 0 pixels below the top of the row of element 3
    And the bottom of the lifeline of "B" is 0 pixels below the top of the row of element 3

  # T89 (1.2026.8): a free destroy of an active participant closes its bar at the row's top
  @renderer
  Scenario: A free destroy closes the bar at its row
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      A -> A : y
      destroy B
      @enduml
      """
    When it is laid out
    Then the bottom of the activation bar of "B" at message 1 is 0 pixels below the top of the row of element 3

  # T90 (1.2026.8): at depth 2 the free destroy closes the inner bar, its cross stays on the lifeline, and the outer bar runs to the body's bottom
  @renderer
  Scenario: A free destroy at depth 2 keeps its cross on the lifeline
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      A -> B ++ : w
      A -> A : y
      destroy B
      @enduml
      """
    When it is laid out
    Then the destroy cross of "B" is centred on the lifeline of "B"
    And the activation bar of "B" at message 1 is 112.412 pixels tall
    And the activation bar of "B" at message 2 is 52.706 pixels tall

  # 1.2026.8 (probe fd4, the shard matching it to the line): two free destroys draw a row and a cross each, and the lifeline stops at the first
  @renderer
  Scenario: Two free destroys cut the lifeline at the first
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> A : y
      destroy B
      A -> A : z
      destroy B
      @enduml
      """
    When it is laid out
    Then the bottom of the lifeline of "B" is 0 pixels below the top of the row of element 3
    And the row of element 5 is 18 pixels tall

  # T103 (1.2026.8): `destroy C` attaches to `A -> C : z`, but B's free destroy row comes between, so C's lifeline is cut at the destroy line's own tile, 18 below B's cut; C's cross stays on message 2's arrow
  @renderer
  Scenario: A destroy line after another participant's free destroy cuts below that row
    Given the diagram:
      """
      @startuml
      A -> B : x
      A -> C : z
      destroy B
      destroy C
      @enduml
      """
    When it is laid out
    Then the bottom of the lifeline of "C" is 18 pixels below the bottom of the lifeline of "B"
    And message 2's arrow is 9 pixels below the destroy cross of "C"

  # T104 (1.2026.8): a bar closed at or above its open runs to at least the deactivate line's own tile: past one free-destroy row 26 tall (8 + 18), past two 44, on a message or a self-message
  @renderer
  Scenario: A bar closed where it opens runs past the rows before its deactivate
    Given the diagram:
      """
      @startuml
      participant C
      participant D
      A -> B ++ : x
      destroy C
      deactivate B
      Ffff -> Ffff ++
      destroy D
      deactivate Ffff
      A -> B : z
      @enduml
      """
    When it is laid out
    Then the activation bar of "B" at message 1 is 26 pixels tall
    And the activation bar of "Ffff" at message 2 is 26 pixels tall

  # T25: the next arrow is 27 + 6 below the first leg's tile top
  @oracle
  Scenario: An unlabeled self-message row is 27 pixels tall in the oracle
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> A
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's row is 27 pixels tall

  # T23: `B <- B` loops from 29.473 to 70.473, and B moves to 50 right of A
  @renderer
  Scenario: A right-to-left self-message loops to the left and pushes its own column
    Given the diagram:
      """
      @startuml
      A -> B
      B <- B : x
      @enduml
      """
    When it is laid out
    Then the lifeline of "A" is left of the self-loop of message 2
    And the self-loop of message 2 is left of the lifeline of "B"

  # --- 8.6 Found and lost messages -----------------------------------

  # T51: the arrow starts at the content border (x 10); A's lifeline 35.388 right of it
  @renderer
  Scenario: A found message runs from the diagram's left edge and pushes the diagram right
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      [-> A : in
      @enduml
      """
    When it is laid out
    Then the left edge of message 1's arrow is 0 pixels right of the left edge of the diagram
    And message 1's label is left of the lifeline of "A"

  @parser
  Scenario: A found message starts at the left edge
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      [-> A : in
      @enduml
      """
    When it is parsed
    Then message 1 starts at the left edge

  # T51
  @oracle
  Scenario: A found message reserves its label width plus 24 left of its target
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant B
      [-> A : in
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "A" is 35.388 pixels right of the left edge of the diagram

  # T51: `A ->] : out` from A's lifeline, label right of it
  @renderer
  Scenario: A lost message runs from its source toward the right edge
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      A ->] : out
      @enduml
      """
    When it is laid out
    Then the lifeline of "A" is left of message 1's label

  @parser
  Scenario: A lost message ends at the right edge
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      A ->] : out
      @enduml
      """
    When it is parsed
    Then message 1 ends at the right edge

  # --- 8.7 Activation ------------------------------------------------

  # T15: the bar from 75.774 (arrow x) to 107.48 (arrow y)
  @renderer
  Scenario: A bar opened by activate after a message starts at that message's arrow
    Given the diagram:
      """
      @startuml
      A -> B : x
      activate B
      B -> A : y
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2
    And the top of the activation bar of "B" at message 1 is 0 pixels below message 1's arrow
    And the bottom of the activation bar of "B" at message 2 is 0 pixels below message 2's arrow

  # T15: the arrow's tip stops at the bar's left edge
  @renderer
  Scenario: An arrow into an active participant ends at the bar, not the lifeline
    Given the diagram:
      """
      @startuml
      A -> B : x
      activate B
      B -> A : y
      deactivate B
      @enduml
      """
    When it is laid out
    Then message 1's arrow is left of the activation bar of "B" at message 1
    And the activation bar of "B" at message 1 is centred on the lifeline of "B"

  # T15: bar x 52.35..62.35 around C_B = 57.35
  @oracle
  Scenario: The oracle's activation bar is 10 pixels wide, centred on the lifeline
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      activate B
      B -> A : y
      deactivate B
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is 10 pixels wide
    And the activation bar of "B" at message 1 is centred on the lifeline of "B"

  # T17: the self ++ opens a second bar at the loop's return leg
  @renderer
  Scenario: A nested activation is a second bar offset to the right
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> B ++ : self
      B -> A : y
      deactivate B
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 2 at message 3
    And the lifeline of "B" is left of the activation bar of "B" at message 3

  # T17: depth-2 bar x 57.35..67.35, lifeline 57.35
  @oracle
  Scenario: The oracle nests bars 5 pixels apart
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B ++ : self
      B -> A : y
      deactivate B
      deactivate B
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 3 is centred 5 pixels right of the lifeline of "B"

  # T20: three bars at 81.379, 86.379, 91.379 around 86.379
  @oracle
  Scenario: The third level is centred 10 pixels right of the lifeline
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B ++ : n2
      B -> B ++ : n3
      B -> A : back
      B -> A : back2
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 4 is centred 10 pixels right of the lifeline of "B"

  # T18: the bar ends at the return's own arrow
  @renderer
  Scenario: return closes the bar at its own arrow
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      return y
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to the return at element 2
    And the activation bar of "B" at message 1 is 31.706 pixels tall

  # T83: an unlabelled return is an unlabelled message's row, 14 tall: the bar ends 14 below message 1's arrow, and message 2 is 14 + 31.706 below it
  @oracle
  Scenario: The oracle draws an unlabelled return as a 14-pixel row
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      return
      A -> B : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is 14 pixels tall
    And message 2's arrow is 45.706 pixels below message 1's arrow

  # T84: a return with no bar to close (the previous message answers it) still draws its row: 170 tall, not 138
  @oracle
  Scenario: The oracle draws a return with no bar to close as a row of its own
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      return y
      @enduml
      """
    When it is run through the oracle as svg
    Then the diagram is 77 by 170 pixels

  # T85: nested returns close the inner bar first, as T16's `--` replies do, to the digit
  @oracle
  Scenario: The oracle closes nested bars at their returns
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> C ++ : y
      return z
      return w
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "C" at message 2 is 31.706 pixels tall
    And the activation bar of "B" at message 1 is 95.118 pixels tall

  # T71: a self-message closing a bar opened before it brings its return leg back to the lifeline (C, not C + 6): the loop spans C..C + 47, and the bar ends at its first leg
  @oracle
  Scenario: The oracle brings back the return leg of a self-message that closes an older bar
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B : s
      deactivate B
      A -> B : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 2 is 0 pixels right of the lifeline of "B"
    And the self-loop of message 2 is 47 pixels wide
    And the bottom of the activation bar of "B" at message 1 is 0 pixels below the top of the self-loop of message 2

  # T91: inline `--` on a self-message draws as T71's attached deactivate
  @oracle
  Scenario: The oracle draws -- on a self-message as a deactivate after it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B -- : s
      A -> B : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 2 is 0 pixels right of the lifeline of "B"
    And the self-loop of message 2 is 47 pixels wide

  # T92: closing at depth 2 the return leg lands at C + 5 (depth after the close 1), the start at C + 10, the far leg at C + 52
  @oracle
  Scenario: The oracle lands the return leg at the depth after the close
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B ++ : s1
      B -> B : s2
      deactivate B
      B -> A : y
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 3 is 5 pixels right of the lifeline of "B"
    And the self-loop of message 3 is 47 pixels wide

  # T102: a `deactivate` with nothing active, attached to a self-message, closes nothing: the loop is T21's, C..C + 42 (burl-ff's fuzz, 2026-10-05)
  @oracle
  Scenario: The oracle draws a self-message an unmatched deactivate follows as a plain loop
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      B -> B : m
      deactivate B
      A -> B : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 2 is 0 pixels right of the lifeline of "B"
    And the self-loop of message 2 is 42 pixels wide

  # m5 of burl-ff's fuzz (both versions): after `Ab --> Ffff --` (an unmatched deactivate of Ab), `Ab --> Ab ++` draws its bar (18 tall, to the body's bottom) but adds nothing to Ab's reach: Ffff stays 50 right of Ab
  @oracle
  Scenario: The oracle draws a bar opened after an unmatched deactivate and widens nothing for it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      Ab --> Ffff --
      Ab --> Ab ++
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "Ab" at message 2 is 18 pixels tall
    And the lifeline of "Ffff" is 50 pixels right of the lifeline of "Ab"

  # probe u-d (both versions): an unmatched `deactivate C` attached to `A -> C : x` changes nothing for a standalone `activate C` after it: the bar runs from the `activate` line (128.48) to the body's bottom, 54.706 tall
  @oracle
  Scenario: The oracle draws a standalone activate after an attached unmatched deactivate from its line
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> C : x
      deactivate C
      A -> A : s
      activate C
      A -> A : t
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "C" at message 3 is 54.706 pixels tall

  # probe u-g (both versions), the control: with no unmatched deactivate, a standalone `activate C` opens its bar at its own line (96.774), 54.706 tall
  @oracle
  Scenario: The oracle draws a standalone activate from its line when nothing was deactivated
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> A : s
      activate C
      A -> A : t
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "C" at message 2 is 54.706 pixels tall

  # probe u-b (1.2026.8; Paul, 2026-10-05): after a loose unmatched `deactivate C`, the standalone `activate C`'s bar starts at the next message involving C, z's arrow, 18 tall
  @renderer
  Scenario: A standalone activate after a loose unmatched deactivate starts at the next message involving it
    Given the diagram:
      """
      @startuml
      A -> A : s
      deactivate C
      activate C
      A -> C : z
      @enduml
      """
    When it is laid out
    Then the top of the activation bar of "C" at message 2 is 0 pixels below message 2's arrow
    And the activation bar of "C" at message 2 is 18 pixels tall

  # probe u-e (1.2026.8): the next message involving C comes two rows later, and the bar waits for it
  @renderer
  Scenario: A standalone activate after a loose unmatched deactivate waits for a later message
    Given the diagram:
      """
      @startuml
      A -> A : s
      deactivate C
      activate C
      A -> A : t
      A -> C : z
      @enduml
      """
    When it is laid out
    Then the top of the activation bar of "C" at message 3 is 0 pixels below message 3's arrow

  # T93: `!!` on a self-message at depth 0: the cross is centred on the lifeline at the return leg (9 above the loop's bottom)
  @oracle
  Scenario: The oracle centres a self-message's destroy cross on its return leg
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      B -> B !! : s
      @enduml
      """
    When it is run through the oracle as svg
    Then the destroy cross of "B" is centred on the lifeline of "B"
    And the bottom of the self-loop of message 2 is 9 pixels below the top of the destroy cross of "B"

  # T93 (1.2026.8): a destroy on a self-message stops the lifeline at the self-message tile's bottom (128.48), 8 below the loop's return leg
  @renderer
  Scenario: A destroy on a self-message cuts the lifeline at its tile's bottom
    Given the diagram:
      """
      @startuml
      A -> B : x
      B -> B !! : s
      @enduml
      """
    When it is laid out
    Then the bottom of the lifeline of "B" is 8 pixels below the bottom of the self-loop of message 2

  # T97: a leftward self-message beside a column with bars is held off that column's C2: 55 = 5 + 50
  @oracle
  Scenario: The oracle holds a leftward self-message off a column with bars by its reach
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> A : y
      C <- C : s
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "C" is 55 pixels right of the lifeline of "B"

  # T99: a leftward self-message at depth 2 on the first column reaches 5 past its width: B is pushed to 65 and the canvas is 128 wide
  @oracle
  Scenario: The oracle grows the canvas for a leftward self-message at a bar
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant B
      A -> B ++ : x
      A -> B ++ : y
      B <- B : s
      @enduml
      """
    When it is run through the oracle as svg
    Then the diagram is 128 by 215 pixels

  # T19: bar from 52.068, the top of the first tile
  @renderer
  Scenario: An activate before any message opens a bar above the first arrow
    Given the diagram:
      """
      @startuml
      activate A
      A -> B : x
      deactivate A
      @enduml
      """
    When it is laid out
    Then participant "A" is active from the start to message 1
    And the top of the activation bar of "A" at message 1 is above message 1's arrow

  # T19: 52.068 - 44.068
  @oracle
  Scenario: The oracle starts that bar 8 pixels below the head row
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      activate A
      A -> B : x
      deactivate A
      @enduml
      """
    When it is run through the oracle as svg
    Then the top of the activation bar of "A" at message 1 is 8 pixels below the top of the lifeline of "A"

  # T63: accepted, nothing drawn
  @renderer
  Scenario: Deactivating a participant that was never activated draws no bar
    Given the diagram:
      """
      @startuml
      A -> B : x
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 0 at message 1
    And the activation bar of "B" at message 1 is not drawn

  # T63
  @oracle
  Scenario: The oracle refuses a deactivate before any message
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      deactivate B
      A -> B : x
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports "You cannot deactivate here" on line 3

  # --- 8.8 Notes -----------------------------------------------------

  # T26 n01: ink 15..44, lifeline 49.034
  @renderer
  Scenario: note left of a participant ends left of its lifeline
    Given the diagram:
      """
      @startuml
      A -> B : x
      note left of A : n
      @enduml
      """
    When it is laid out
    Then the note at element 2 is left of the lifeline of "A"
    And message 1's arrow is above the note at element 2

  # T26 n02: ink from 26.473, lifeline 21.473
  @renderer
  Scenario: note right of a participant starts right of its lifeline
    Given the diagram:
      """
      @startuml
      A -> B : x
      note right of A : n
      @enduml
      """
    When it is laid out
    Then the lifeline of "A" is left of the note at element 2

  # T26 n03
  @renderer
  Scenario: note over a participant is centred on its lifeline
    Given the diagram:
      """
      @startuml
      A -> B : x
      note over A : n
      @enduml
      """
    When it is laid out
    Then the note at element 2 is centred on the lifeline of "A"

  # T26: the ink is 29 by 27 for a one-line `n` (8.034 wide)
  @oracle
  Scenario: The oracle draws a one-line note as its text plus 21 by one line plus 10
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      note left of A : n
      @enduml
      """
    When it is run through the oracle as svg
    Then the note at element 3 is 29 pixels wide
    And the note at element 3 is 27 pixels tall

  # T32: the hexagon 32 by 25, the rectangle 16 by 25
  @oracle
  Scenario: hnote and rnote are narrower paddings of the same text
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      hnote over A : n
      rnote over A : n
      @enduml
      """
    When it is run through the oracle as svg
    Then the note at element 3 is 32 pixels wide
    And the note at element 4 is 16 pixels wide
    And the note at element 3 is above the note at element 4

  # T27 n04: from B_A to D_B, the ink 5 inside each end
  @renderer
  Scenario: note over two participants spans both lifelines
    Given the diagram:
      """
      @startuml
      A -> B : x
      note over A, B : n
      @enduml
      """
    When it is laid out
    Then the note at element 2 spans columns "A" to "B"
    And the note at element 2 overlaps the lifeline of "A"
    And the note at element 2 overlaps the lifeline of "B"

  # T27 n05: over A, C covers B too
  @renderer
  Scenario: note over the outer two of three participants covers the middle one
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      note over A, C : n
      @enduml
      """
    When it is laid out
    Then the note at element 4 overlaps the lifeline of "B"

  # T28: the note covers B's lifeline, B stays 33.023 from A
  @oracle
  Scenario: The oracle lets a wide note overlap the next column
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      note right of A : a much much wider note text
      @enduml
      """
    When it is run through the oracle as svg
    Then the note at element 3 overlaps the lifeline of "B"
    And the lifeline of "B" is 33.023 pixels right of the lifeline of "A"

  # T28 n07: note left of B hangs left past A
  @oracle
  Scenario: The oracle lets a wide note left of a column overlap the column before it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      note left of B : a much much wider note text
      @enduml
      """
    When it is run through the oracle as svg
    Then the note at element 3 overlaps the lifeline of "A"

  # T33 n11: `note left` after a message attaches to it, left of its left end
  @renderer
  Scenario: note left with no participant sits beside the previous message
    Given the diagram:
      """
      @startuml
      A -> B : x
      note left : n
      @enduml
      """
    When it is laid out
    Then the note at element 2 is attached to element 1
    And the note at element 2 is left of the lifeline of "A"
    And the note at element 2 is inside message 1's row

  # T35: a three-line note makes the second row 73.118 tall
  @oracle
  Scenario: A note on a message makes the row as tall as the note
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      A -> B : y
      note left : n\ntwo\nthree
      @enduml
      """
    When it is run through the oracle as svg
    Then message 2's row is 73.118 pixels tall

  # T34: B active; the note starts right of B's bar
  @renderer
  Scenario: note right of an active participant clears its bar
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      note right of B : n
      @enduml
      """
    When it is laid out
    Then the activation bar of "B" at message 1 is left of the note at element 2

  # --- 8.9 Groups ----------------------------------------------------

  # T36
  @renderer
  Scenario: A group's frame encloses its messages and not the ones before it
    Given the diagram:
      """
      @startuml
      A -> B : x
      alt ok
      A -> B : y
      end
      @enduml
      """
    When it is laid out
    Then the group at element 2 encloses messages 2 to 2
    And message 2's arrow is inside the frame of the group at element 2
    And message 1's arrow is above the frame of the group at element 2
    And the tab of the group at element 2 is inside the frame of the group at element 2

  # T36: frame x 13, lifeline 29; frame 61.412 tall
  @oracle
  Scenario: The oracle pads a frame 16 pixels outside the leftmost lifeline
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      alt ok
      A -> B : y
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "A" is 16 pixels right of the frame of the group at element 3
    And the frame of the group at element 3 is 61.412 pixels tall

  # T40: frame 237.901 wide = 176.901 + 45 + 16
  @oracle
  Scenario: A long group label sets the frame's width
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      group a very long group label text
      A -> B : y
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 3 is 237.901 pixels wide

  # T39
  @renderer
  Scenario: A nested group's frame is inside its parent's
    Given the diagram:
      """
      @startuml
      A -> B : x
      alt ok
      loop inner
      A -> B : y
      end
      end
      @enduml
      """
    When it is laid out
    Then the group at element 3 is nested in the group at element 2
    And the frame of the group at element 3 is inside the frame of the group at element 2

  # T39: outer frame at 13, inner at 32
  @oracle
  Scenario: The oracle nests frames 19 pixels apart on the left
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      alt ok
      loop inner
      A -> B : y
      end
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 4 is 19 pixels right of the frame of the group at element 3

  # burl-ff's G1c (2026-10-05): an empty group's frame starts at the
  # first head's left, not 16 left of it; 1.2026.3 and 1.2026.8 agree
  @oracle
  Scenario: The oracle starts an empty group's frame at the first head
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant B
      participant C
      loop c1
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "A" is 0 pixels right of the frame of the group at element 5
    And the lifeline of "A" is 11.473 pixels right of the frame of the group at element 5

  # burl-ff's G1d (2026-10-05): a divider spans every column, so a group
  # holding one encloses the first head; 1.2026.3 and 1.2026.8 agree
  @oracle
  Scenario: The oracle widens a group holding a divider to the first head
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant B
      participant C
      group c1
      B -> A : r
      == phase ==
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "A" is 16 pixels right of the frame of the group at element 5
    And the lifeline of "A" is 27.473 pixels right of the frame of the group at element 5

  # burl-ff's G1e (2026-10-05): a note over two columns stretched to
  # their heads reaches its drawn outline, not its padded box, so the
  # frame starts 16 left of the outline; 1.2026.3 and 1.2026.8 agree
  @oracle
  Scenario: The oracle frames a stretched note over two columns by its outline
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant "Somebody Long" as L
      group g
      note over A, L : x
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "A" is 35.433 pixels right of the frame of the group at element 4

  # T37: the else line lies between the two branches' arrows
  @renderer
  Scenario: An else line separates the branches across the whole frame
    Given the diagram:
      """
      @startuml
      A -> B : x
      alt ok
      A -> B : y
      else bad
      A -> B : z
      end
      @enduml
      """
    When it is laid out
    Then the else at element 4 belongs to the group at element 2
    And message 2's arrow is above the else line at element 4
    And the else line at element 4 is above message 3's arrow
    And the else line at element 4 is inside the frame of the group at element 2

  # T41: under 1.2026.8 C moves to 9 right of the frame; 1.2026.3 lets the frame cover C
  @renderer
  Scenario: The column after a group is pushed clear of the frame
    Given the diagram:
      """
      @startuml
      participant A
      participant B
      participant C
      A -> B : x
      opt o
      A -> B : y
      end
      @enduml
      """
    When it is laid out
    Then the frame of the group at element 5 is left of the head of "C"

  # T42: the frame is drawn and closed at the end of the diagram
  @renderer
  Scenario: An unclosed group is closed at the end of the diagram
    Given the diagram:
      """
      @startuml
      A -> B : x
      alt open
      A -> B : y
      @enduml
      """
    When it is laid out
    Then the group at element 2 is not closed
    And message 2's arrow is inside the frame of the group at element 2

  # G2 (burl-ff, plan 318 3b backlog line 12): a `&` pair inside a group.
  # The group's frame is 16 outside both members, as for any two
  # messages: 1.2026.8's group holds its tiles flat, `&` or not. Frame
  # 13 to 128.077, lifelines 29, 70.514, 112.077, canvas 148 by 186, alike
  # under 1.2026.3 and 1.2026.8 (2026-10-11). The shard had drawn the
  # frame from no children, every column 4.576 left on a 129-wide canvas.
  @oracle
  Scenario: The oracle frames a & pair inside a group by both members
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      group g
      C -> Bob : p
      & Bob -> A : q
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "C" is 16 pixels right of the frame of the group at element 2
    And the frame of the group at element 2 is 115.077 pixels wide
    And message 1's arrow is inside the frame of the group at element 2
    And message 2's arrow is inside the frame of the group at element 2
    And the diagram is 148 by 186 pixels

  # Overlapping `&` messages inside a group (plan 318, lane-puml-amp):
  # 1.2026.8 pushes a pair whose spans overlap apart only among the
  # diagram's top-level tiles (`PlayingSpace.ensureDisjoint`), never
  # inside a group, so B stays where its head puts it, under the wider
  # arrow. Lifelines 29, 62.023, 146.951, frame 13 to 162.951, canvas 182
  # by 186, alike under 1.2026.3 and 1.2026.8 (2026-10-11).
  @oracle
  Scenario: The oracle draws overlapping & messages inside a group as written
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant B
      participant C
      group g
      A -> C : wider label text
      & B -> A : q
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "B" is 33.023 pixels right of the lifeline of "A"
    And the lifeline of "A" is 16 pixels right of the frame of the group at element 5
    And the frame of the group at element 5 is 149.951 pixels wide
    And message 1's arrow is inside the frame of the group at element 5
    And message 2's arrow is inside the frame of the group at element 5
    And the diagram is 182 by 186 pixels

  # --- 8.10 Dividers, delays, gaps ------------------------------------

  # T43: the double line spans 10..74.153, both lifelines inside
  @renderer
  Scenario: A divider spans every column, between the messages around it
    Given the diagram:
      """
      @startuml
      A -> B : x
      == sep ==
      A -> B : y
      @enduml
      """
    When it is laid out
    Then message 1's arrow is above the divider at element 2
    And the divider at element 2 is above message 2's arrow
    And the divider at element 2 overlaps the lifeline of "A"
    And the divider at element 2 overlaps the lifeline of "B"

  # T43: 17.706 + 8 + 20
  @oracle
  Scenario: The oracle's divider row is 45.706 pixels tall
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      == sep ==
      A -> B : y
      @enduml
      """
    When it is run through the oracle as svg
    Then the row of element 3 is 45.706 pixels tall

  # T45: the gap is the number the source gives
  @renderer
  Scenario: An explicit gap is exactly its pixel count tall
    Given the diagram:
      """
      @startuml
      A -> B : x
      ||45||
      A -> B : y
      @enduml
      """
    When it is laid out
    Then the row of element 2 is 45 pixels tall

  @parser
  Scenario: An explicit gap names its pixel count
    Given the diagram:
      """
      @startuml
      A -> B : x
      ||45||
      A -> B : y
      @enduml
      """
    When it is parsed
    Then the spacer at element 2 is a gap of 45 pixels

  # T45: 132.48 - 83.774 - 23.706
  @renderer
  Scenario: A bare gap is 25 pixels tall
    Given the diagram:
      """
      @startuml
      A -> B : x
      |||
      A -> B : y
      @enduml
      """
    When it is laid out
    Then the row of element 2 is 25 pixels tall

  # T44: 135.48 - 83.774 - 23.706
  @oracle
  Scenario: The oracle's bare delay row is 28 pixels tall
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      ...
      A -> B : y
      @enduml
      """
    When it is run through the oracle as svg
    Then the row of element 3 is 28 pixels tall

  # T60: a delay cuts an activation bar into pieces with open ends: 8 tall to the delay's top, 23.706 from its bottom to the closing arrow (both versions)
  @oracle
  Scenario: The oracle cuts an activation bar at a delay
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      ...
      B -> A -- : y
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is 8 pixels tall
    And the activation bar of "B" at message 2 is 23.706 pixels tall

  # two delays cut one bar into three pieces, the middle one open at both ends (31.706 tall, holding message 2's arrow; both versions, probe 2026-10-05)
  @oracle
  Scenario: The oracle cuts an activation bar at each delay it crosses
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      ...
      A -> B : y
      ...
      B -> A -- : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is 8 pixels tall
    And the activation bar of "B" at message 2 is 31.706 pixels tall
    And the activation bar of "B" at message 3 is 23.706 pixels tall

  # D3 of burl-ff's delay review (both versions): a bar opened inside a group widens its frame by 5 (85.591, not 80.591); one opened after it does not
  @oracle
  Scenario: The oracle widens a group frame for a bar opened inside it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant Bob
      participant C
      group g
      A -> Bob ++-- : m3
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 5 is 85.591 pixels wide

  # burl-ff's d169, shrunk (both versions): a bar on the group's leftmost column reaches 5 left of its lifeline, so the frame starts 21 left of A (A at 34, not 29) and is 122.154 wide
  @oracle
  Scenario: The oracle starts a group frame left of a bar on its first column
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant Bob
      participant C
      group g
      C -> A ++ : m5
      end
      Bob -> C : m8
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 5 is 122.154 pixels wide
    And the lifeline of "A" is 21 pixels right of the frame of the group at element 5

  # burl-ff's G4 (both versions): a bar already open when the group starts does not reach its frame: A stays at 29, 16 right of the frame, which is 115.077 wide
  @oracle
  Scenario: The oracle frames a group without a bar opened before it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant Bob
      participant C
      activate A
      alt c
      A --> C : m1
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 6 is 115.077 pixels wide
    And the lifeline of "A" is 16 pixels right of the frame of the group at element 6

  # G4's second form: the bar is opened by a message before the group
  @oracle
  Scenario: The oracle frames a group without a bar a message opened before it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant A
      participant Bob
      participant C
      C --> A ++ : m7
      group g
      A --> C : m8
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 6 is 115.077 pixels wide
    And the lifeline of "A" is 16 pixels right of the frame of the group at element 6

  # T44
  @renderer
  Scenario: A delay sits between the messages around it
    Given the diagram:
      """
      @startuml
      A -> B : x
      ...later...
      A -> B : y
      @enduml
      """
    When it is laid out
    Then message 1's row is above the row of element 2
    And the row of element 2 is above message 2's row

  # T46: burl reads newpage (Paul, 2026-10-04: "Read it now"); drawing the
  # pages it starts is the renderer's, required by slice 5's AC
  @parser
  Scenario: newpage reaches the layout as an element of the stream
    Given the diagram:
      """
      @startuml
      A -> B : x
      newpage
      A -> B : y
      @enduml
      """
    When it is parsed
    Then it is renderable
    And element 2 is a Newpage

  # --- 8.11 Create and destroy ---------------------------------------

  # T48: C's head at y 83.774, the top of message 2's row; no head at the top
  @renderer
  Scenario: A created participant's head is drawn in the creating message's row
    Given the diagram:
      """
      @startuml
      A -> B : x
      create C
      A -> C : new
      A -> C : y
      @enduml
      """
    When it is laid out
    Then participant "C" is created at message 2
    And the columns are, left to right: A, B, C
    And message 1's arrow is above the head of "C"
    And the head of "C" is inside message 2's row
    And message 2's arrow is left of the head of "C"

  # T48
  @oracle
  Scenario: The oracle draws a created head at the top of its row
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      create C
      A -> C : new
      A -> C : y
      @enduml
      """
    When it is run through the oracle as svg
    Then the top of the head of "C" is 0 pixels below the top of message 2's row

  # T49: the cross centred at 54.496, 75.774
  @renderer
  Scenario: destroy puts a cross on the lifeline at the message's arrow
    Given the diagram:
      """
      @startuml
      A -> B : x
      destroy B
      @enduml
      """
    When it is laid out
    Then participant "B" is destroyed at message 1
    And the destroy cross of "B" is centred on the lifeline of "B"
    And the destroy cross of "B" is drawn

  # T49
  @oracle
  Scenario: The oracle's destroy cross is 18 pixels across
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      destroy B
      @enduml
      """
    When it is run through the oracle as svg
    Then the destroy cross of "B" is 18 pixels wide

    And the destroy cross of "B" is 18 pixels tall

  # T49 e03: under 1.2026.8 B's lifeline stops at 115.48, above z's arrow at 139.186; 1.2026.3 runs it to the footbox
  @renderer
  Scenario: A destroyed participant's lifeline ends at the destroy
    Given the diagram:
      """
      @startuml
      A -> B : x
      B -> A : y
      destroy B
      A -> A : z
      @enduml
      """
    When it is laid out
    Then the bottom of the lifeline of "B" is above the self-loop of message 3

  # T50: `A -> B ++` then `destroy B` draws neither bar nor cross
  @oracle
  Scenario: The oracle draws no cross for a destroy directly after an activation
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      destroy B
      @enduml
      """
    When it is run through the oracle as svg
    Then the destroy cross of "B" is not drawn

  # @oracle ones hold on 1.2026.3 and 1.2026.8 alike (each transcript's diff
  # shows no change), so they run live and, under F1, against the shard's svg.
  # The 1.2026.8-only claims (a destroyed lifeline's end, ruling I) are
  # @renderer: checked of the layout against the recorded 1.2026.8 numbers.

  # T64: the bar runs from the arrow (75.774) to 13 below it (88.774)
  @oracle
  Scenario: The oracle draws a bar opened and closed on one message 13 pixels tall
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      deactivate B
      A -> B : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is 13 pixels tall
    And the top of the activation bar of "B" at message 1 is 0 pixels below message 1's arrow

  # T64
  @renderer
  Scenario: A bar opened and closed on one message is laid out 13 pixels tall
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      deactivate B
      A -> B : z
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 1
    And the activation bar of "B" at message 1 is 13 pixels tall

  # T65: lines rather than ++, the same 13-tall bar
  @oracle
  Scenario: The oracle draws activate and deactivate on one message as the same 13-pixel bar
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      activate B
      deactivate B
      A -> B : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is 13 pixels tall

  # T66: the self ++ opens at the return leg; the deactivate on the first leg closes above it, and the bar is 13 tall (corrected 2026-10-05)
  @oracle
  Scenario: The oracle draws a self ++ closed on the same self-message as a 13-pixel bar at the return leg
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      B -> B ++ : s
      deactivate B
      A -> B : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 2 is 13 pixels tall
    And the top of the activation bar of "B" at message 2 is 13 pixels below the top of the self-loop of message 2
    And the activation bar of "B" at message 3 is not drawn

  # T17: a self ++ at depth 1 starts on the old bar's edge (C + 5) and draws the rest off the new one (C + 10)
  @oracle
  Scenario: The oracle draws a self ++ loop from the old bar's edge to 42 past the new one
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B ++ : self
      B -> A : y
      deactivate B
      deactivate B
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 2 is 5 pixels right of the lifeline of "B"
    And the self-loop of message 2 is 47 pixels wide
    And message 2's label is 17 pixels right of the lifeline of "B"
    And the top of the activation bar of "B" at message 2 is 13 pixels below the top of the self-loop of message 2
    And the lifeline of "B" is 35.877 pixels right of the lifeline of "A"

  # T20: the third level's loop, and the last column's canvas grown from C2 = C + 15
  @oracle
  Scenario: The oracle draws the third level's loop off its bar and grows the canvas from the deepest bar
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B ++ : n2
      B -> B ++ : n3
      B -> A : back
      B -> A : back2
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 3 is 10 pixels right of the lifeline of "B"
    And the self-loop of message 3 is 47 pixels wide
    And message 3's label is 22 pixels right of the lifeline of "B"
    And the diagram is 162 by 291 pixels

  # T67: an activate attached to a plain self-message counts at it: the loop is drawn off C + 5
  @oracle
  Scenario: The oracle draws a self-message an activate follows off the bar it opens
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      B -> B : s
      activate B
      A -> B : z
      deactivate B
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 2 is 0 pixels right of the lifeline of "B"
    And the self-loop of message 2 is 47 pixels wide
    And message 2's label is 12 pixels right of the lifeline of "B"

  # T70: a plain self-message at depth 1 starts on the bar, and C is pushed from C2 = C + 5
  @oracle
  Scenario: The oracle starts a self-message at a bar on the bar's edge and pushes the next column from it
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> B : s
      B -> A : y
      A -> C : w
      @enduml
      """
    When it is run through the oracle as svg
    Then the self-loop of message 2 is 5 pixels right of the lifeline of "B"
    And the self-loop of message 2 is 42 pixels wide
    And message 2's label is 12 pixels right of the lifeline of "B"
    And the lifeline of "C" is 55 pixels right of the lifeline of "B"

  # T16: arrow ends at bars, both ways; z's gap holds the active source's 5 and the active target's 5 (40.11 = 6.11 + 24 + 5 + 5)
  @oracle
  Scenario: The oracle ends arrows on bar edges and widens a leftward gap for both active ends
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> C ++ : y
      C --> B -- : z
      B --> A -- : w
      @enduml
      """
    When it is run through the oracle as svg
    Then message 2's arrow is 5 pixels right of the lifeline of "B"
    And the lifeline of "C" is 7 pixels right of the right edge of message 2's arrow
    And message 3's arrow is 6 pixels right of the lifeline of "B"
    And the lifeline of "C" is 6 pixels right of the right edge of message 3's arrow
    And the lifeline of "C" is 40.11 pixels right of the lifeline of "B"

  # T69 with a short self-message label (probed 2026-10-05, both versions): A at 21.473, B at 71.473, so B's bar is a multiple of 5 from both lifelines
  @oracle
  Scenario: The oracle's bar 50 pixels from another lifeline still belongs to its own
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> A : y
      destroy B
      A -> A : z
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is centred on the lifeline of "B"
    And the activation bar of "A" at message 1 is not drawn
    And the lifeline of "B" is 50 pixels right of the lifeline of "A"

  # T67: the bar starts at the loop's return leg, 13 below its first leg
  @oracle
  Scenario: The oracle opens a bar attached to a self-message at the loop's return leg
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      B -> B : s
      activate B
      A -> B : z
      deactivate B
      @enduml
      """
    When it is run through the oracle as svg
    Then the top of the activation bar of "B" at message 3 is 13 pixels below the top of the self-loop of message 2

  # T68: the bar is centred on C's lifeline from the creating arrow
  @oracle
  Scenario: The oracle opens the bar of a ++ on the creating message on the created lifeline
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      create C
      A -> C ++ : new
      C -> A : back
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "C" at message 3 is centred on the lifeline of "C"
    And the top of the activation bar of "C" at message 3 is 0 pixels below message 2's arrow
    And the lifeline of "C" is 66.008 pixels right of the lifeline of "A"
    And the top of the lifeline of "C" is 8 pixels below message 1's arrow

  # T68: the created head is centred on the bar's left edge, 5 left of its lifeline
  @renderer
  Scenario: A created participant activated by its creating message draws its head 5 pixels left
    Given the diagram:
      """
      @startuml
      A -> B : x
      create C
      A -> C ++ : new
      C -> A : back
      @enduml
      """
    When it is laid out
    Then participant "C" is created at message 2
    And the lifeline of "C" is centred 5 pixels right of the head of "C"
    And the footbox of "C" is centred on the lifeline of "C"

  # T69: the bar ends at the destroy's message, under the cross
  @oracle
  Scenario: The oracle ends a destroyed participant's bar at the destroy's message
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      B -> A : y
      destroy B
      A -> A : z is longer
      @enduml
      """
    When it is run through the oracle as svg
    Then the bottom of the activation bar of "B" at message 1 is 0 pixels below message 2's arrow
    And the destroy cross of "B" is centred on the lifeline of "B"
    And message 2's arrow is 9 pixels below the destroy cross of "B"

  # T69 under 1.2026.8 (ruling I): the lifeline stops at message 2's tile bottom, 8 below its arrow
  @renderer
  Scenario: A destroyed active participant's lifeline stops 8 pixels below the destroy's arrow
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      B -> A : y
      destroy B
      A -> A : z is longer
      @enduml
      """
    When it is laid out
    Then participant "B" is destroyed at message 2
    And the bottom of the lifeline of "B" is 8 pixels below message 2's arrow

  # T50: neither bar nor cross, on both versions (08:1268 asserts the cross)
  @oracle
  Scenario: The oracle draws no bar for an activation a destroy follows directly
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B ++ : x
      destroy B
      @enduml
      """
    When it is run through the oracle as svg
    Then the activation bar of "B" at message 1 is not drawn

  # T50 under 1.2026.8 (ruling I): no bar, no cross, and the lifeline still cut at the tile bottom
  @renderer
  Scenario: An activation a destroy follows directly draws nothing and cuts the lifeline
    Given the diagram:
      """
      @startuml
      A -> B ++ : x
      destroy B
      @enduml
      """
    When it is laid out
    Then the activation bar of "B" at message 1 is not drawn
    And the destroy cross of "B" is not drawn
    And the bottom of the lifeline of "B" is 8 pixels below message 1's arrow

  # --- 8.12 Boxes ----------------------------------------------------

  # T56: BoxPadding 30 moves B's lifeline 60 further from A's (120.222 against 60.222)
  @oracle
  Scenario: BoxPadding widens the space between two boxes
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam BoxPadding 30
      box "one"
      participant A
      end box
      box "two"
      participant B
      end box
      A -> B : x
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "B" is 120.222 pixels right of the lifeline of "A"

  # T56 u03: a message across the box boundary is an ordinary message.
  # Its short label sits 7 right of A and left of B, as the oracle draws
  # it (2026-10-05: `x` at 38.473..45.35, B at 64.496); the step that
  # said it overlaps B was not true of the oracle.
  @renderer
  Scenario: A message crossing a box boundary is laid out like any other
    Given the diagram:
      """
      @startuml
      box "one"
      participant A
      participant B
      end box
      participant C
      A -> C : x
      @enduml
      """
    When it is laid out
    Then the lifeline of "A" is left of message 1's label
    And the left edge of message 1's label is 7 pixels right of the lifeline of "A"
    And message 1's label is left of the lifeline of "B"
    And message 1's label is left of the lifeline of "C"

  # --- 8.13 Footbox and canvas ---------------------------------------

  # T3
  @renderer
  Scenario: Every column is repeated below the body
    Given the diagram:
      """
      @startuml
      A -> B : x
      @enduml
      """
    When it is laid out
    Then the footbox of "A" is drawn
    And the footbox of "B" is drawn
    And message 1's arrow is above the footbox of "A"

  # T47
  @renderer
  Scenario: hide footbox removes the repeated heads
    Given the diagram:
      """
      @startuml
      A -> B : x
      hide footbox
      @enduml
      """
    When it is laid out
    Then the footbox of "A" is not drawn
    And the footbox of "B" is not drawn

  @parser
  Scenario: hide footbox hides the footbox
    Given the diagram:
      """
      @startuml
      A -> B : x
      hide footbox
      @enduml
      """
    When it is parsed
    Then the footbox is hidden

  # T1 p02: 96.422 + 20 = 116.42 wide, 10 + 34.068 + 49.706 + 34.068 + 10 tall
  @oracle
  Scenario: The oracle's canvas is the body plus two head rows plus 10 on each side
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      Alice -> Bob : hello
      @enduml
      """
    When it is run through the oracle as svg
    Then the diagram is 117 by 138 pixels
    And the head of "Alice" is 0 pixels right of the left edge of the diagram

  # T47: 34.068 less than with the footbox
  @oracle
  Scenario: The oracle's canvas loses one head row under hide footbox
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      A -> B : x
      hide footbox
      @enduml
      """
    When it is run through the oracle as svg
    Then the diagram is 77 by 104 pixels
