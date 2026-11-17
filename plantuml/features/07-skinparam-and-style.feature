# 07. Skinparam and style -- the claims of ../formal-spec/07-skinparam-and-style.md.
#
# Numbering: "element <n>" counts every element PlantUML.parse produces,
# 1-based, @startuml excluded; "message <n>" counts only Message
# elements, 1-based.
#
# Transcripts (Tn) are in 07-skinparam-and-style.md, run under PlantUML
# 1.2026.3, which lays out with puma unless `!pragma teoz true` is given.
# The scenarios whose transcript reads that puma SVG (a canvas, a
# diagram type) run `as classic svg`: they evidence the parse, and the
# teoz picture the shard targets (1.2026.8, which ignores the pragma) is
# held by F1, F2 and 08 (plan 318, the version switch, 2026-10-15).
# Geometry numbers in comments are SVG user units read by the probe
# directory's geo.pl; "canvas" is the SVG viewBox.
#
# @differs scenarios assert what burl's parser does where it departs
# from the oracle on purpose; each carries its "deliberate:" reason. The
# rows that were gaps (D1..D18 for the layout? list, the "Other
# departures" table otherwise) are fixed and their scenarios now assert
# the oracle's answer under @parser, each naming its row. A @defect
# scenario asserts a gap that is still open, with a "DEFECT:" comment.

Feature: Skinparam and style

  # ---------------------------------------------------------------- parser

  # CONFORMANCE.md: `separates the layout-affecting skinparams from the cosmetic ones`; T12
  @parser
  Scenario: A skinparam line records its key and value
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign right
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then element 1 is a Skinparam
    And skinparam "sequenceMessageAlign" is "right"

  # CONFORMANCE.md: `separates the layout-affecting skinparams from the cosmetic ones`; T12: 'ok' label x 44.39 -> 97.71
  @parser
  Scenario: sequenceMessageAlign is a layout skinparam
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign right
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "sequenceMessageAlign" affects layout

  # CONFORMANCE.md: `separates the layout-affecting skinparams from the cosmetic ones`; T2: label wraps, reply y 104.48 -> 122.19
  @parser
  Scenario: maxMessageSize is a layout skinparam
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize 40
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "maxMessageSize" affects layout

  # CONFORMANCE.md: `separates the layout-affecting skinparams from the cosmetic ones`; T77: geometry identical to T1
  @parser
  Scenario: ArrowColor is not a layout skinparam
    Given the diagram:
      """
      @startuml
      skinparam ArrowColor red
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then skinparam "ArrowColor" does not affect layout

  # CONFORMANCE.md: `flattens a skinparam block into prefixed keys`; T16
  @parser
  Scenario: A skinparam block prefixes its name to each key inside it
    Given the diagram:
      """
      @startuml
      skinparam sequence {
        MessageAlign right
      }
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "sequenceMessageAlign" is "right"

  # T1 vs T31: the block form strokes the arrow exactly as the flat key
  # does. D6: that is stroke width only, no coordinate moves, so neither
  # spelling is layout (this scenario asserted the opposite until D6 was fixed)
  @parser
  Scenario: A flattened block key keeps its layout classification
    Given the diagram:
      """
      @startuml
      skinparam sequence {
        ArrowThickness 4
      }
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "sequenceArrowThickness" does not affect layout

  # CONFORMANCE.md: `reads the hide footbox directive`; T94: canvas 110x130 -> 110x91
  @parser
  Scenario: hide footbox hides the footbox
    Given the diagram:
      """
      @startuml
      hide footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the footbox is hidden

  # T95: participant-tail count 0 -> 2
  @parser
  Scenario: show footbox after hide footbox shows it again
    Given the diagram:
      """
      @startuml
      hide footbox
      show footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the footbox is shown

  # T101
  @parser
  Scenario: hide footbox is case-insensitive
    Given the diagram:
      """
      @startuml
      HIDE FOOTBOX
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the footbox is hidden

  # T102
  @parser
  Scenario: hide footbox applies from the last line of the source
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      hide footbox
      @enduml
      """
    When it is parsed
    Then the footbox is hidden

  # CONFORMANCE.md: `hide`/`show` of anything else; T104. Read since
  # 2026-10-04 (Paul: "Implement all now"): `Diagram#hides`, applied by
  # the unlinked fold (02's renderer scenarios)
  @parser
  Scenario: hide unlinked is accepted
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T109: the oracle drops the stereotype line from the head
  # (113x168 -> 110x130). Read into `Diagram#hides` since 2026-10-04
  @parser
  Scenario: hide stereotype is accepted
    Given the diagram:
      """
      @startuml
      hide stereotype
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T110: accepted, changes nothing
  @parser
  Scenario: hide circle is accepted
    Given the diagram:
      """
      @startuml
      hide circle
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T111: accepted, changes nothing
  @parser
  Scenario: hide empty description is accepted
    Given the diagram:
      """
      @startuml
      hide empty description
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T112: accepted, changes nothing
  @parser
  Scenario: hide members is accepted
    Given the diagram:
      """
      @startuml
      hide members
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T132: accepted, changes nothing
  @parser
  Scenario: show circle is accepted
    Given the diagram:
      """
      @startuml
      show circle
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T128: accepted, changes nothing on its own
  @parser
  Scenario: show stereotype is accepted
    Given the diagram:
      """
      @startuml
      show stereotype
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T135: a qualified hide is accepted, and in a sequence diagram the
  # qualifier is ignored: `members` changes nothing, whoever it names
  @parser
  Scenario: a hide qualified by a participant is accepted
    Given the diagram:
      """
      @startuml
      hide Alice members
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # T136: the qualifier does not narrow it; every stereotype is hidden
  @parser
  Scenario: a hide stereotype qualified by a stereotype is accepted
    Given the diagram:
      """
      @startuml
      hide <<S>> stereotype
      participant Alice <<S>>
      participant Bob <<T>>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable

  # Other departures, pragma row; T115: the oracle accepts it and switches
  # to teoz. burl draws that engine, so the pragma is recorded as a no-op
  @parser
  Scenario: pragma teoz is recorded as a no-op and does not refuse the diagram
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then element 1 is a Pragma
    And it is renderable

  # G7; T98 of 09-errors-and-refusal.md: the oracle rejects graphviz_dot by name, exit 200
  @parser
  Scenario: A graphviz_dot pragma is refused, as the oracle refuses it
    Given the diagram:
      """
      @startuml
      Alice -> Bob : hi
      !pragma graphviz_dot jdot
      Bob -> Alice : ok
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "!pragma"
    And it is not renderable

  # T89: the oracle refuses it too, exit 200
  @parser
  Scenario: A skinparam with no value is not renderable
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is not renderable

  # T35: the only value of `style` that acts
  @parser
  Scenario: style strictuml is recorded as a layout skinparam
    Given the diagram:
      """
      @startuml
      skinparam style strictuml
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "style" is "strictuml"
    And skinparam "style" affects layout

  # ------------------------------------------- parser: rows fixed (were @differs)

  # D1; T22: Alice x 5 and Bob x 99.42 unchanged; only a warning banner
  @parser
  Scenario: ParticipantPadding is not a layout skinparam: the oracle ignores it
    Given the diagram:
      """
      @startuml
      skinparam ParticipantPadding 40
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "ParticipantPadding" does not affect layout

  # D2; T28: nothing moves
  @parser
  Scenario: sequenceBoxPadding is not a layout skinparam: the oracle ignores it
    Given the diagram:
      """
      @startuml
      skinparam sequenceBoxPadding 30
      box "B1"
      participant Alice
      participant Bob
      end box
      participant Carol
      Alice -> Carol : hi
      @enduml
      """
    When it is parsed
    Then skinparam "sequenceBoxPadding" does not affect layout

  # D3; T33: geometry identical to T32, dasharray still 5,5
  @parser
  Scenario: lifelineStrategy is not a layout skinparam: the oracle ignores it
    Given the diagram:
      """
      @startuml
      skinparam lifelineStrategy solid
      Alice -> Bob : go
      activate Bob
      Bob --> Alice : done
      deactivate Bob
      @enduml
      """
    When it is parsed
    Then skinparam "lifelineStrategy" does not affect layout

  # D4; T38: ref text x 78.59 in both
  @parser
  Scenario: sequenceReferenceAlign is not a layout skinparam: the oracle ignores it
    Given the diagram:
      """
      @startuml
      skinparam sequenceReferenceAlign right
      participant Alice
      participant Bob
      participant Carol
      Alice -> Carol : hi
      ref over Alice, Carol : x
      @enduml
      """
    When it is parsed
    Then skinparam "sequenceReferenceAlign" does not affect layout

  # D7; T4: wraps exactly as maxMessageSize does
  @parser
  Scenario: wrapMessageWidth is a layout skinparam: it wraps labels
    Given the diagram:
      """
      @startuml
      skinparam wrapMessageWidth 40
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "wrapMessageWidth" affects layout

  # D8; T55: participant boxes 44.79 -> 114 wide
  @parser
  Scenario: MinClassWidth is a layout skinparam: it widens participants
    Given the diagram:
      """
      @startuml
      skinparam MinClassWidth 100
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "MinClassWidth" affects layout

  # D11; T67: canvas 150x162 -> 300x324
  @parser
  Scenario: dpi is a layout skinparam: it scales the image
    Given the diagram:
      """
      @startuml
      skinparam dpi 192
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "dpi" affects layout

  # D17; T14 = T12: the oracle normalises the spelling
  @parser
  Scenario: SequenceMessageAlignment is classed as sequenceMessageAlign is
    Given the diagram:
      """
      @startuml
      skinparam SequenceMessageAlignment right
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "SequenceMessageAlignment" affects layout

  # D17; T15 = T12
  @parser
  Scenario: sequence_message_align is classed as sequenceMessageAlign is
    Given the diagram:
      """
      @startuml
      skinparam sequence_message_align right
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "sequence_message_align" affects layout

  # D6, D17; T30 = T29: arrow stroke 1 -> 4 either way, and no coordinate moves
  @parser
  Scenario: ArrowThickness is classed as sequenceArrowThickness is, and neither is layout
    Given the diagram:
      """
      @startuml
      skinparam ArrowThickness 4
      skinparam sequenceArrowThickness 4
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "ArrowThickness" does not affect layout
    And skinparam "sequenceArrowThickness" does not affect layout

  # D1, D17; T25 = T24: the flattened key normalises to participantpadding, as ParticipantPadding does
  @parser
  Scenario: A sequence block's ParticipantPadding is classed as the flat key is
    Given the diagram:
      """
      @startuml
      skinparam sequence {
        ParticipantPadding 40
      }
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then skinparam "sequenceParticipantPadding" does not affect layout

  # D18; T35: only strictuml acts (SkinParam.java:233)
  @parser
  Scenario: style with any value but strictuml is not a layout skinparam
    Given the diagram:
      """
      @startuml
      skinparam style foo
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then skinparam "style" does not affect layout
    And the footbox is shown

  # D12; T100: the oracle hides the footbox, 110x130 -> 110x91
  @parser
  Scenario: skinparam footbox hide hides the footbox
    Given the diagram:
      """
      @startuml
      skinparam footbox hide
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the footbox is hidden
    And skinparam "footbox" affects layout

  # Other departures, strictuml row; T35: canvas height 162 -> 123, no participant-tail
  @parser
  Scenario: style strictuml hides the footbox
    Given the diagram:
      """
      @startuml
      skinparam style strictuml
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then the footbox is hidden

  # Other departures, strictuml row; T36: participant-tail count 0
  @parser
  Scenario: style strictuml keeps the footbox hidden past a later show footbox
    Given the diagram:
      """
      @startuml
      skinparam style strictuml
      show footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then the footbox is hidden

  # Other departures, nameless and nested blocks; T17: the oracle applies MessageAlign right
  @parser
  Scenario: A nameless skinparam block flattens its nested block
    Given the diagram:
      """
      @startuml
      skinparam {
        sequence {
          ' a comment
          MessageAlign right
        }
      }
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then it is renderable
    And skinparam "sequenceMessageAlign" is "right"
    And skinparam "sequenceMessageAlign" affects layout

  # Other departures, nameless blocks; T18
  @parser
  Scenario: A nameless skinparam block holding a full key sets it
    Given the diagram:
      """
      @startuml
      skinparam {
        sequenceMessageAlign right
      }
      Bob --> Alice : ok
      Alice -> Bob : hello world
      @enduml
      """
    When it is parsed
    Then it is renderable
    And skinparam "sequenceMessageAlign" is "right"

  # Other departures, skinparamlocked; T19 = T12
  @parser
  Scenario: skinparamlocked reads as skinparam
    Given the diagram:
      """
      @startuml
      skinparamlocked sequenceMessageAlign right
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then it is renderable
    And skinparam "sequenceMessageAlign" is "right"

  # Other departures, footbox off/on/hidefootbox; T96: the oracle hides the footbox
  @parser
  Scenario: footbox off hides the footbox
    Given the diagram:
      """
      @startuml
      footbox off
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable
    And the footbox is hidden

  # Other departures, footbox off/on/hidefootbox; T97: canvas back to 110x130
  @parser
  Scenario: footbox on shows the footbox again
    Given the diagram:
      """
      @startuml
      hide footbox
      footbox on
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable
    And the footbox is shown

  # Other departures, footbox off/on/hidefootbox; T99: canvas 110x91
  @parser
  Scenario: hidefootbox with no space hides the footbox
    Given the diagram:
      """
      @startuml
      hidefootbox
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then it is renderable
    And the footbox is hidden

  # Other departures, one-line block; T91: the oracle exits 200
  @parser
  Scenario: A one-line skinparam block is refused
    Given the diagram:
      """
      @startuml
      skinparam sequence { MessageAlign right }
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "skinparam"
    And it is not renderable

  # G2; T92: the oracle exits 200, and nothing after the block is lost to it
  @parser
  Scenario: An unterminated skinparam block is refused and does not swallow @enduml
    Given the diagram:
      """
      @startuml
      skinparam sequence {
        MessageAlign right
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "skinparam"
    And it is not renderable

  # Other departures, <style>; T82: the oracle widens each head by 26
  @parser
  Scenario: A style block is one refused element and declares no participant
    Given the diagram:
      """
      @startuml
      <style>
      sequenceDiagram {
        participant {
          Padding 20
        }
      }
      </style>
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "<style>"
    And element 1 is a Unsupported
    And element 2 is a ParticipantDecl
    And there are 2 participants
    And it is not renderable

  # G4; T84: a second <style> closes the block
  @parser
  Scenario: A second style tag closes a style block
    Given the diagram:
      """
      @startuml
      <style>
      participant {
        Padding 20
      }
      <style>
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "<style>"
    And there are 2 participants
    And there are 1 messages

  # Other departures, pragma/scale; T69: scale 2 = dpi 192
  @parser
  Scenario: scale is recorded as a uniform scale and does not refuse the diagram
    Given the diagram:
      """
      @startuml
      scale 2
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is parsed
    Then it is renderable
    And element 1 is a Scale

  # G8; T73: the oracle exits 200, "Scale cannot be zero"
  @parser
  Scenario: scale 0 is refused
    Given the diagram:
      """
      @startuml
      scale 0
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "scale"

  # ---------------------------------------------------------------- differs

  # Other departures, bare footbox; T98. deliberate: the 1.2026.3 oracle
  # crashes on it and reclassifies the diagram, while the Java at 87fe16c
  # would hide the footbox; the two oracle versions disagree, so burl
  # refuses it by name rather than pick one.
  @differs
  Scenario: A bare footbox is refused by name
    Given the diagram:
      """
      @startuml
      footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "footbox"
    And the footbox is shown

  # Other departures, hide foo; T113. deliberate: the oracle stops reading
  # the source as a sequence diagram and draws a class diagram; burl
  # refuses the line by name, as CONFORMANCE.md's reclassification row does.
  @differs
  Scenario: An unknown hide is refused by name rather than reclassifying
    Given the diagram:
      """
      @startuml
      hide foo
      Alice -> Bob : hi
      @enduml
      """
    When it is parsed
    Then line 2 is unsupported as "hide foo"
    And it is not renderable

  # ---------------------------------------------------------------- renderer

  # T2: 'hello' at y 66.96 and 'world' at y 84.67
  @renderer
  Scenario: maxMessageSize wraps a label that is wider than it
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize 40
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is laid out
    Then message 1's label is drawn on 2 lines

  # T5 = T2
  @renderer
  Scenario: A style MaximumWidth on arrows wraps a label as maxMessageSize does
    Given the diagram:
      """
      @startuml
      <style>
      sequenceDiagram {
        arrow {
          MaximumWidth 40
        }
      }
      </style>
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is laid out
    Then message 1's label is drawn on 2 lines

  # T1: 'ok' label x 44.39, near the arrow's left end
  @renderer
  Scenario: A message label is left-aligned by default
    Given the diagram:
      """
      @startuml

      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is laid out
    Then message 2's label is aligned left

  # T12: 'ok' label x 44.39 -> 97.71
  @renderer
  Scenario: sequenceMessageAlign right puts the label at the arrow's right end
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign right
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is laid out
    Then message 2's label is aligned right

  # T8: 'hi' 34.39 -> 75.13
  @renderer
  Scenario: sequenceMessageAlign center centres the label
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign center
      participant Alice
      participant Bob
      participant Carol
      Alice -> Carol : hi
      Carol -> Alice : yo
      Alice <-- Carol : back
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned center

  # T9: L-to-R 'hi' stays at 34.39
  @renderer
  Scenario: sequenceMessageAlign direction puts a left-to-right label at its left end
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign direction
      participant Alice
      participant Bob
      participant Carol
      Alice -> Carol : hi
      Carol -> Alice : yo
      Alice <-- Carol : back
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned left

  # T9: R-to-L 'yo' 44.39 -> 112.75
  @renderer
  Scenario: sequenceMessageAlign direction puts a right-to-left label at its right end
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign direction
      participant Alice
      participant Bob
      participant Carol
      Alice -> Carol : hi
      Carol -> Alice : yo
      Alice <-- Carol : back
      @enduml
      """
    When it is laid out
    Then message 2's label is aligned right

  # T10: L-to-R 'hi' 34.39 -> 105.86
  @renderer
  Scenario: sequenceMessageAlign reverseDirection puts a left-to-right label at its right end
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign reverseDirection
      participant Alice
      participant Bob
      participant Carol
      Alice -> Carol : hi
      Carol -> Alice : yo
      Alice <-- Carol : back
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned right

  # T11: the reverse-defined 'back' stays at 44.39 while R-to-L 'yo' goes to 112.75
  @renderer
  Scenario: sequenceMessageAlign first counts a reverse-defined arrow from the side it was written
    Given the diagram:
      """
      @startuml
      skinparam sequenceMessageAlign first
      participant Alice
      participant Bob
      participant Carol
      Alice -> Carol : hi
      Carol -> Alice : yo
      Alice <-- Carol : back
      @enduml
      """
    When it is laid out
    Then message 3's label is aligned left

  # T21: arrow y 104.48 -> 84.77, label y 98.67 -> 99.67
  @renderer
  Scenario: responseMessageBelowArrow puts a reverse-defined arrow's label below it
    Given the diagram:
      """
      @startuml
      skinparam responseMessageBelowArrow true
      Alice -> Bob : ask
      Alice <-- Bob : answer
      @enduml
      """
    When it is laid out
    Then message 2's label is drawn below its arrow

  # T104: 3 heads -> 2, canvas 159 -> 110 wide
  @renderer
  Scenario: hide unlinked drops a participant no message touches
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      @enduml
      """
    When it is laid out
    Then the columns are, left to right: Alice, Bob

  # T59: 'hi' x 34.39 -> 71.74
  @renderer
  Scenario: defaultTextAlignment center centres message labels
    Given the diagram:
      """
      @startuml
      skinparam defaultTextAlignment center
      Alice -> Bob : hi
      Alice -> Bob : a longer line\nx
      @enduml
      """
    When it is laid out
    Then message 1's label is aligned center

  # ---------------------------------------------------------------- oracle

  # T2: canvas 150x162 -> 117x180, Bob x 99.42 -> 66.10
  @oracle
  Scenario: maxMessageSize wraps and pulls the columns together
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize 40
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 2 of 07-skinparam-and-style.md

  # T13 = T12: 'ok' at 97.71
  @oracle
  Scenario: skinparam is case-insensitive in keyword, key and value
    Given the diagram:
      """
      @startuml
      SKINPARAM SEQUENCEMESSAGEALIGN RIGHT
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 13 of 07-skinparam-and-style.md

  # T17: a nameless block with a nested block and a comment; 'ok' at 97.71
  @oracle
  Scenario: A nameless skinparam block flattens a nested block
    Given the diagram:
      """
      @startuml
      skinparam {
        sequence {
          ' a comment
          MessageAlign right
        }
      }
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 17 of 07-skinparam-and-style.md

  # T19 = T12
  @oracle
  Scenario: skinparamlocked acts as skinparam
    Given the diagram:
      """
      @startuml
      skinparamlocked sequenceMessageAlign right
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 19 of 07-skinparam-and-style.md

  # T21: arrow y 104.48 -> 84.77
  @oracle
  Scenario: responseMessageBelowArrow moves a reverse-defined arrow above its label
    Given the diagram:
      """
      @startuml
      skinparam responseMessageBelowArrow true
      Alice -> Bob : ask
      Alice <-- Bob : answer
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 21 of 07-skinparam-and-style.md

  # T22: canvas 150x162 -> 387x184 from the banner; heads at x 5 and 99.42 as in T1
  @oracle
  Scenario: ParticipantPadding moves no participant and draws a warning banner
    Given the diagram:
      """
      @startuml
      skinparam ParticipantPadding 40
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 22 of 07-skinparam-and-style.md

  # T27: everything +30 right, canvas 169 -> 229
  @oracle
  Scenario: BoxPadding adds room outside a box
    Given the diagram:
      """
      @startuml
      skinparam BoxPadding 30
      box "B1"
      participant Alice
      participant Bob
      end box
      participant Carol
      Alice -> Carol : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 27 of 07-skinparam-and-style.md

  # T33 = T32
  @oracle
  Scenario: lifelineStrategy solid changes nothing
    Given the diagram:
      """
      @startuml
      skinparam lifelineStrategy solid
      Alice -> Bob : go
      activate Bob
      Bob --> Alice : done
      deactivate Bob
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 33 of 07-skinparam-and-style.md

  # T35: canvas height 162 -> 123, 3-point arrowheads
  @oracle
  Scenario: style strictuml drops the footbox and opens the arrowheads
    Given the diagram:
      """
      @startuml
      skinparam style strictuml
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 35 of 07-skinparam-and-style.md

  # T36: participant-tail count 0
  @oracle
  Scenario: style strictuml overrides show footbox
    Given the diagram:
      """
      @startuml
      skinparam style strictuml
      show footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 36 of 07-skinparam-and-style.md

  # T38: ref text x 78.59 as in T37
  @oracle
  Scenario: sequenceReferenceAlign changes nothing
    Given the diagram:
      """
      @startuml
      skinparam sequenceReferenceAlign right
      participant Alice
      participant Bob
      participant Carol
      Alice -> Carol : hi
      ref over Alice, Carol : x
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 38 of 07-skinparam-and-style.md

  # T42: Alice head 44.79x33.07 -> 84.79x73.07, text inset 7 -> 27
  @oracle
  Scenario: Padding pads every textual component
    Given the diagram:
      """
      @startuml
      skinparam Padding 20
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 42 of 07-skinparam-and-style.md

  # T55: participant boxes 114 wide
  @oracle
  Scenario: MinClassWidth widens every participant box
    Given the diagram:
      """
      @startuml
      skinparam MinClassWidth 100
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 55 of 07-skinparam-and-style.md

  # T63: rects become polygons; text x unchanged
  @oracle
  Scenario: handwritten jitters shapes without moving text
    Given the diagram:
      """
      @startuml
      skinparam handwritten true
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 63 of 07-skinparam-and-style.md

  # T65: every coordinate as in T1
  @oracle
  Scenario: monochrome changes colours only
    Given the diagram:
      """
      @startuml
      skinparam monochrome true
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 65 of 07-skinparam-and-style.md

  # T67: canvas 150x162 -> 300x324
  @oracle
  Scenario: dpi 192 doubles every coordinate
    Given the diagram:
      """
      @startuml
      skinparam dpi 192
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 67 of 07-skinparam-and-style.md

  # T69 = T67
  @oracle
  Scenario: scale 2 doubles every coordinate as dpi 192 does
    Given the diagram:
      """
      @startuml
      scale 2
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 69 of 07-skinparam-and-style.md

  # T73
  @oracle
  Scenario: scale 0 is refused
    Given the diagram:
      """
      @startuml
      scale 0
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports "Scale cannot be zero" on line 2

  # T80: geometry as in T1
  @oracle
  Scenario: An unknown skinparam key is accepted silently
    Given the diagram:
      """
      @startuml
      skinparam fooBarBaz 12
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # T89: utxt names line 3
  @oracle
  Scenario: A skinparam with no value is refused
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # T91
  @oracle
  Scenario: A skinparam block written on one line is refused
    Given the diagram:
      """
      @startuml
      skinparam sequence { MessageAlign right }
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # T92: utxt names line 2
  @oracle
  Scenario: An unterminated skinparam block is refused
    Given the diagram:
      """
      @startuml
      skinparam sequence {
        MessageAlign right
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle reports a syntax error on line 2

  # T82: Alice head 44.79x33.07 -> 70.79x59.07
  @oracle
  Scenario: A style block is accepted in a sequence diagram and pads participants
    Given the diagram:
      """
      @startuml
      <style>
      sequenceDiagram {
        participant {
          Padding 20
        }
      }
      </style>
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 82 of 07-skinparam-and-style.md

  # T84: a second <style> closes the block
  @oracle
  Scenario: A style block may be closed by a second style tag
    Given the diagram:
      """
      @startuml
      <style>
      participant {
        Padding 20
      }
      <style>
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle exits 0
    And the oracle's output matches transcript 84 of 07-skinparam-and-style.md

  # T85: utxt names line 2
  @oracle
  Scenario: A one-line style element is refused
    Given the diagram:
      """
      @startuml
      <style>participant { Padding 20 }</style>
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200

  # T94: canvas 110x130 -> 110x91
  @oracle
  Scenario: hide footbox drops the repeated participant boxes
    Given the diagram:
      """
      @startuml
      hide footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 94 of 07-skinparam-and-style.md

  # T96
  @oracle
  Scenario: footbox off hides the footbox
    Given the diagram:
      """
      @startuml
      footbox off
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 96 of 07-skinparam-and-style.md

  # T98: NullPointerException in CommandFootbox, then data-diagram-type CLASS.
  # That is 1.2026.3's parse. The two versions split here: the picture
  # oracle, 1.2026.8, draws it as a sequence diagram (the next scenario;
  # measured 2026-10-15, data-diagram-type SEQUENCE, no crash). The shard
  # refuses `footbox` by name (CONFORMANCE.md's bare-`footbox` row), so
  # neither version's picture is drawn wrong (plan 318 backlog, note 453).
  @oracle
  Scenario: A bare footbox line reclassifies the diagram as a class diagram
    Given the diagram:
      """
      @startuml
      footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 98 of 07-skinparam-and-style.md

  # T98 on the picture oracle (plan 318, the version switch, 2026-10-15):
  # 1.2026.8 reads the same source as a sequence diagram and draws it.
  @oracle
  Scenario: The picture oracle draws a bare footbox line's diagram as a sequence diagram
    Given the diagram:
      """
      @startuml
      footbox
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the oracle exits 0
    And the oracle draws, left to right: Alice, Bob
    And the oracle's output contains "hi"

  # T99
  @oracle
  Scenario: hidefootbox with no space hides the footbox
    Given the diagram:
      """
      @startuml
      hidefootbox
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 99 of 07-skinparam-and-style.md

  # T100
  @oracle
  Scenario: skinparam footbox hide hides the footbox
    Given the diagram:
      """
      @startuml
      skinparam footbox hide
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 100 of 07-skinparam-and-style.md

  # T104
  @oracle
  Scenario: hide unlinked drops the participant nobody talks to
    Given the diagram:
      """
      @startuml
      hide unlinked
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob

  # T107
  @oracle
  Scenario: hide unlinked applies from the last line of the source
    Given the diagram:
      """
      @startuml
      participant Alice
      participant Bob
      participant Idle
      Alice -> Bob : hi
      hide unlinked
      @enduml
      """
    When it is run through the oracle
    Then the oracle draws, left to right: Alice, Bob

  # T109: canvas 113x168 -> 110x130
  @oracle
  Scenario: hide stereotype removes the stereotype line from the head
    Given the diagram:
      """
      @startuml
      hide stereotype
      participant Alice <<Svc>>
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 109 of 07-skinparam-and-style.md

  # T113: data-diagram-type CLASS
  @oracle
  Scenario: hide of an unknown portion reclassifies the diagram as a class diagram
    Given the diagram:
      """
      @startuml
      hide foo
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0
    And the oracle's output matches transcript 113 of 07-skinparam-and-style.md

  # T115: canvas 110x130 -> 115x138, no classed groups
  @oracle
  Scenario: pragma teoz true switches the layout engine
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 115 of 07-skinparam-and-style.md

  # T117 = T115
  @oracle
  Scenario: pragma teoz with no value turns teoz on
    Given the diagram:
      """
      @startuml
      !pragma teoz
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 117 of 07-skinparam-and-style.md

  # T120: 296x170 -> 245x170
  @oracle
  Scenario: pragma sequence_message_span narrows a teoz diagram
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      !pragma sequence_message_span true
      Alice -> Bob : hi
      Bob -> Carol : a much longer label here
      @enduml
      """
    When it is run through the oracle
    Then the oracle's output matches transcript 120 of 07-skinparam-and-style.md

  # ---------------------------------------------------------------- unmeasured

  # Open question 7: no probe ordered two values
  @renderer @unmeasured
  Scenario: A later skinparam value replaces an earlier one
    Given the diagram:
      """
      @startuml
      skinparam maxMessageSize 40
      skinparam maxMessageSize 400
      Alice -> Bob : hello world
      @enduml
      """
    When it is laid out
    Then message 1's label is drawn on 1 lines

  # Open question 8: COMMENT_SINGLE_LINE admits /' ... '/ inside a block
  @oracle @unmeasured
  Scenario: A block comment on one line is accepted inside a skinparam block
    Given the diagram:
      """
      @startuml
      skinparam sequence {
        /' a comment '/
        MessageAlign right
      }
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  # ------------------------------------------------------------------
  # 07's cosmetic rows under teoz, read through the paint steps (plan 318
  # slice 8). Each draws what its transcript records and moves nothing: the
  # canvas is the plain diagram's, measured 2026-10-11 against the same
  # source with the skinparam removed (1.2026.3 / 208af3a; every coordinate
  # equal to three decimals, `SvgGeometry.difference`). The transcripts
  # are classic-engine SVG; these are their teoz counterparts.

  # T75 under teoz: the lifeline is stroked red; 155x170 as without it
  @oracle
  Scenario: sequenceLifeLineBorderColor strokes the lifelines and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam sequenceLifeLineBorderColor red
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then the lifeline of "Alice" is stroked "#FF0000"
    And the lifeline of "Bob" is stroked "#FF0000"
    And the lifeline of "Alice" is stroked dashed 5,5
    And message 1's arrow is stroked "#181818"
    And the diagram is 155 by 170 pixels

  # T77 under teoz: the shaft and head are red; 115x138 as without it
  @oracle
  Scenario: ArrowColor paints the arrow and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam ArrowColor red
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's arrow is stroked "#FF0000"
    And message 1's arrow is filled "#FF0000"
    And the text of message 1's label is filled "#000000"
    And the lifeline of "Alice" is stroked "#181818"
    And the diagram is 115 by 138 pixels

  # T79 under teoz: a body rect filled #FFEEEE is drawn under the frame;
  # nothing else changes (120x186)
  @oracle
  Scenario: sequenceGroupBodyBackgroundColor fills the group's body and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam sequenceGroupBodyBackgroundColor #FFEEEE
      group g
      Alice -> Bob : hi
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 3 is filled "#FFEEEE"
    And the frame of the group at element 3 is stroked "#000000"
    And the diagram is 120 by 186 pixels

  # Without the skinparam the frame has no body: the control for T79's step
  @oracle
  Scenario: A group with no body colour has no body
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      group g
      Alice -> Bob : hi
      end
      @enduml
      """
    When it is run through the oracle as svg
    Then the frame of the group at element 2 is filled "none"

  # T124's key under teoz, with the stereotype hidden: the qualified key
  # still fills the head red and leaves Bob's alone (115x138 as without
  # it). T124 as written, the stereotype shown, follows the control below
  @oracle
  Scenario: participantBackgroundColor<<X>> fills only the participant with that stereotype
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam participantBackgroundColor<<X>> red
      hide stereotype
      participant Alice <<X>>
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is filled "#FF0000"
    And the footbox of "Alice" is filled "#FF0000"
    And the head of "Bob" is filled "#E2E2F0"
    And the diagram is 115 by 138 pixels

  # The control for the one above (coordinator, 2026-10-11): the same key
  # on another stereotype leaves the head alone
  @oracle
  Scenario: participantBackgroundColor<<X>> leaves a participant of another stereotype alone
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam participantBackgroundColor<<X>> red
      hide stereotype
      participant Alice <<Y>>
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is filled "#E2E2F0"

  # T124 as written, under teoz: the stereotype drawn, the head one line
  # taller (115x176 against 115x138 hidden), and still filled red.
  # Measured 2026-10-11 on 1.2026.3 and 1.2026.8 (plan 318,
  # lane-puml-stereo)
  @oracle
  Scenario: T124 as written fills a visible stereotype's head and draws its line
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam participantBackgroundColor<<X>> red
      participant Alice <<X>>
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is filled "#FF0000"
    And the footbox of "Alice" is filled "#FF0000"
    And the head of "Bob" is filled "#E2E2F0"
    And the stereotype of the head of "Alice" is filled "#000000"
    And the head of "Alice" is 52.136 pixels tall
    And the diagram is 115 by 176 pixels

  # A stereotype line's colour: `participantStereotypeFontColor` colours
  # it and not the name; `sequenceParticipant underline` underlines the
  # name and not it. Measured 2026-10-11 on 1.2026.3 and 1.2026.8
  @oracle
  Scenario: participantStereotypeFontColor colours the stereotype line and not the name
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam participantStereotypeFontColor blue
      skinparam sequenceParticipant underline
      participant A <<X>>
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the stereotype of the head of "A" is filled "#0000FF"
    And the text of the head of "A" is filled "#000000"
    And the text of the head of "A" is underlined

  # The name's colour reaches the stereotype line when it is written last
  # (`participantStereotypeFontColor blue` then `participantFontColor
  # red`: both red); measured 2026-10-11 on 1.2026.3 and 1.2026.8
  @oracle
  Scenario: participantFontColor written last colours the stereotype line too
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam participantStereotypeFontColor blue
      skinparam participantFontColor red
      participant A <<X>>
      A -> B
      @enduml
      """
    When it is run through the oracle as svg
    Then the stereotype of the head of "A" is filled "#FF0000"
    And the text of the head of "A" is filled "#FF0000"

  # A qualified key matches any part of a stereotype of several, and the
  # key written last wins, whichever part the stereotype names first
  # (`<<A>>` red then `<<B>>` blue: `<<A>> <<B>>` and `<<B>> <<A>>` are
  # both blue). Re-recorded from 1.2026.10, plan 1354 M8 (2026-11-17):
  # on 1.2026.8 the first part with a key won, and `P` was red.
  @oracle
  Scenario: A qualified key matches any part of a stereotype, and the key written last wins
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam participantBackgroundColor<<A>> red
      skinparam participantBackgroundColor<<B>> blue
      participant P <<A>> <<B>>
      participant Q <<B>> <<A>>
      participant R <<C>> <<A>>
      P -> Q
      Q -> R
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "P" is filled "#0000FF"
    And the head of "Q" is filled "#0000FF"
    And the head of "R" is filled "#FF0000"

  # An inline `#colour` on a note fills it over `noteBackgroundColor`, the
  # note's fold too, on every shape. Measured 2026-10-11 on 1.2026.3 and
  # 1.2026.8 (plan 318, lane-puml-stereo)
  @oracle
  Scenario: An inline colour fills its note over the skinparam
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam noteBackgroundColor blue
      A -> B : x
      note over A #red : n
      hnote over B #F80 : h
      rnote right of B #LightBlue : r
      note right of B : plain
      @enduml
      """
    When it is run through the oracle as svg
    Then the note at element 4 is filled "#FF0000"
    And the note at element 5 is filled "#FF8800"
    And the note at element 6 is filled "#ADD8E6"
    And the note at element 7 is filled "#0000FF"

  # T65 under teoz: #E2E2F0 becomes #E3E3E3; #181818 stays; 155x170
  @oracle
  Scenario: monochrome true greys every colour and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam monochrome true
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is filled "#E3E3E3"
    And the head of "Alice" is stroked "#181818"
    And message 1's arrow is stroked "#181818"
    And the diagram's background is "#FFFFFF"
    And the diagram is 155 by 170 pixels

  # T66 under teoz: the palette inverts its greys; the background is black
  @oracle
  Scenario: monochrome reverse inverts the greys and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam monochrome reverse
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is filled "#1C1C1C"
    And the head of "Alice" is stroked "#E7E7E7"
    And the text of the head of "Alice" is filled "#FFFFFF"
    And message 1's arrow is stroked "#E7E7E7"
    And the lifeline of "Alice" is stroked "#E7E7E7"
    And the diagram's background is "#000000"
    And the diagram is 115 by 138 pixels


  # T29 under teoz: the shaft goes 1 -> 4; the head polygon keeps stroke 1; 155x170
  @oracle
  Scenario: sequenceArrowThickness thickens the shaft and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam sequenceArrowThickness 4
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's arrow is stroked 4 wide
    And message 2's arrow is stroked 4 wide
    And message 2's arrow is stroked dashed 2,2
    And the diagram is 155 by 170 pixels

  # T30 under teoz: ArrowThickness is the same key as sequenceArrowThickness
  @oracle
  Scenario: ArrowThickness thickens the shaft as sequenceArrowThickness does
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam ArrowThickness 4
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's arrow is stroked 4 wide
    And the diagram is 155 by 170 pixels

  # T31 under teoz: the block form strokes the shaft as the flat key does
  @oracle
  Scenario: A sequence block ArrowThickness thickens the shaft
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam sequence {
        ArrowThickness 4
      }
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then message 1's arrow is stroked 4 wide
    And the diagram is 155 by 170 pixels

  # T43 under teoz: the participant rx goes 2.5 -> 10 on heads and footboxes; 155x170
  @oracle
  Scenario: RoundCorner rounds the participant boxes and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam RoundCorner 20
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" has corners of radius 10
    And the footbox of "Bob" has corners of radius 10
    And the diagram is 155 by 170 pixels

  # Without RoundCorner the participant rx is 2.5: the control for T43's step
  @oracle
  Scenario: A participant box has corners of radius 2.5 by default
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" has corners of radius 2.5

  # T44 under teoz: the participant stroke goes 0.5 -> 4; 155x170
  @oracle
  Scenario: sequenceParticipantBorderThickness thickens the participant boxes and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam sequenceParticipantBorderThickness 4
      participant Alice
      participant Bob
      Alice -> Bob : hello world
      Bob --> Alice : ok
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is stroked 4 wide
    And the footbox of "Bob" is stroked 4 wide
    And the diagram is 155 by 170 pixels

  # T45 under teoz: the block form, as T44
  @oracle
  Scenario: A sequence block ParticipantBorderThickness thickens the participant boxes
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam sequence {
        ParticipantBorderThickness 4
      }
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the head of "Alice" is stroked 4 wide
    And the head of "Alice" is filled "#E2E2F0"
    And the diagram is 115 by 138 pixels

  # T76 under teoz: every head and footbox name is underlined; the label is not; 115x138
  @oracle
  Scenario: sequenceParticipant underline underlines the names and moves nothing
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      skinparam sequenceParticipant underline
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the text of the head of "Alice" is underlined
    And the text of the footbox of "Bob" is underlined
    And the text of message 1's label is not underlined
    And the diagram is 115 by 138 pixels

  # Without it no name is underlined: the control for T76's step
  @oracle
  Scenario: A participant name is not underlined by default
    Given the diagram:
      """
      @startuml
      !pragma teoz true
      Alice -> Bob : hi
      @enduml
      """
    When it is run through the oracle as svg
    Then the text of the head of "Alice" is not underlined
