# Area 04 of ../formal-spec/: lifelines and activation.
#
# Transcript numbers (T<n>) are those of
# ../formal-spec/04-lifelines-and-activation.md, measured under PlantUML
# 1.2026.3. Element numbers count every element PlantUML.parse emits;
# message numbers count only Message elements (Diagram#messages), so a
# `return` is never "message <n>" and is always named by its element
# number. Both are 1-based.
#
# @renderer scenarios are the acceptance tests for the activation fold
# and the depth fold (the spec's Semantics). The fold is written against
# plantuml 87fe16c. Where the 1.2026.3 oracle answers differently, the
# scenario asserts 87fe16c, is tagged @unmeasured because no binary of
# that commit was run, and says in a comment what the oracle drew.
#
# The spec's "Where burl differs" table names each row (B<n>) where
# burl's parser disagreed with the oracle. None was deliberate. The fixed
# rows are @parser scenarios asserting the oracle; the one left, B10, is
# @defect and asserts today's parser, with the reason above it.

Feature: Lifelines and activation

  # ------------------------------------------------------ parser: lifelines

  # CONFORMANCE: "activate / deactivate / destroy name a participant"
  @parser @oracle
  Scenario: activate names a participant as a Lifeline element
    # T1
    Given the diagram:
      """
      @startuml
      A -> B: call
      activate B
      B -> C: nested
      activate C
      C --> B: done
      deactivate C
      B --> A: back
      deactivate B
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 activates "B"

  @parser
  Scenario: deactivate names a participant as a Lifeline element
    # T1
    Given the diagram:
      """
      @startuml
      A -> B: call
      activate B
      B -> C: nested
      activate C
      C --> B: done
      deactivate C
      B --> A: back
      deactivate B
      @enduml
      """
    When it is parsed
    Then the lifeline at element 6 deactivates "C"

  @parser
  Scenario: destroy names a participant as a Lifeline element
    # T22
    Given the diagram:
      """
      @startuml
      A -> B: one
      destroy B
      A -> A: after
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 destroys "B"

  @parser
  Scenario: create before a message is a Lifeline element
    # T18
    Given the diagram:
      """
      @startuml
      A -> B: one
      create C
      B -> C: new
      C -> A: hi
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 creates "C"

  # CONFORMANCE: "activate X #colour tints the activation bar"
  @parser
  Scenario: activate keeps its colour verbatim
    # T17
    Given the diagram:
      """
      @startuml
      A -> B: one
      activate B #FFBBBB
      B -> C ++ #gold : two
      B -> B: self
      activate B #DarkSalmon #blue
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 has colour "#FFBBBB"

  @parser
  Scenario: a lifeline command's keyword is case-insensitive and a quoted target loses its quotes
    # T40
    Given the diagram:
      """
      @startuml
      A -> B : one
      ACTIVATE B#red
      B -> A : two
      DEACTIVATE "B"
      activate C
      @enduml
      """
    When it is parsed
    Then the lifeline at element 4 deactivates "B"

  @parser
  Scenario: activate of a name never mentioned creates an undeclared participant
    # T40
    Given the diagram:
      """
      @startuml
      A -> B : one
      ACTIVATE B#red
      B -> A : two
      DEACTIVATE "B"
      activate C
      @enduml
      """
    When it is parsed
    Then participant "C" was not declared

  # ------------------------------------------------ parser: message shorthands

  # CONFORMANCE: "++ and -- after the target activate and deactivate"
  @parser @oracle
  Scenario: ++ after the target sets the message's activates flag
    # T3
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : nested
      return inner
      return outer
      @enduml
      """
    When it is parsed
    Then message 1 activates the target

  @parser
  Scenario: ++ does not become part of the label
    # T3
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : nested
      return inner
      return outer
      @enduml
      """
    When it is parsed
    Then message 1 is labelled "call"

  @parser
  Scenario: -- after the target sets the message's deactivates flag
    # T26 -- the flag acts on the sender, B; see the renderer scenario below
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> A -- : answer
      @enduml
      """
    When it is parsed
    Then message 2 deactivates the target

  # CONFORMANCE: "** creates and !! destroys, in the same slot"
  @parser
  Scenario: ** after the target sets the message's creates flag
    # T20
    Given the diagram:
      """
      @startuml
      A -> B: one
      B -> C ** : new
      C -> A: hi
      @enduml
      """
    When it is parsed
    Then message 2 creates the target

  @parser
  Scenario: !! after the target sets the message's destroys flag
    # T23
    Given the diagram:
      """
      @startuml
      A -> B !! : kill
      A -> A: after
      @enduml
      """
    When it is parsed
    Then message 1 destroys the target

  @parser
  Scenario: ++-- sets both the activates and the deactivates flag
    # T27
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++-- : pass on
      C -> A --++ : jump
      @enduml
      """
    When it is parsed
    Then message 2 activates the target
    And message 2 deactivates the target

  # ------------------------------------------------------- parser: return

  # CONFORMANCE: "return is a dotted reply that also deactivates"
  @parser
  Scenario: return is its own element rather than a message
    # T3
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : nested
      return inner
      return outer
      @enduml
      """
    When it is parsed
    Then element 3 is a Return
    And there are 2 messages

  @parser
  Scenario: return keeps the rest of the line as its label
    # T3
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : nested
      return inner
      return outer
      @enduml
      """
    When it is parsed
    Then the return at element 3 is labelled "inner"

  @parser
  Scenario: a bare return has no label
    # T5
    Given the diagram:
      """
      @startuml
      A -> B: hello
      return
      @enduml
      """
    When it is parsed
    Then the return at element 2 has no label

  # ------------------------------------ parser: the rows burl used to differ on

  @parser
  Scenario: autoactivate on and off are mode switches
    # T14 -- B1
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B: call
      B -> C: nested
      return inner
      return outer
      autoactivate off
      A -> B: plain
      @enduml
      """
    When it is parsed
    Then element 1 is a Autoactivate
    And element 6 is a Autoactivate
    And there are 3 messages
    And it is renderable

  @parser
  Scenario: a standalone B++ line is activate B and B-- is deactivate B
    # T15 -- B2
    Given the diagram:
      """
      @startuml
      A -> B: call
      B++
      B -> C: two
      B--
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 activates "B"
    And the lifeline at element 4 deactivates "B"
    And there are 3 participants
    And it is renderable

  @parser
  Scenario: a bare deactivate is its own element
    # T16 -- B3: which participant it deactivates is the fold's (the top of the stack's receiver)
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : two
      deactivate
      deactivate
      @enduml
      """
    When it is parsed
    Then element 3 is a BareDeactivate
    And element 4 is a BareDeactivate
    And it is renderable

  @parser
  Scenario: a second colour on activate is the bar's border, not part of the target
    # T17 -- B4: B, background #DarkSalmon, border #blue
    Given the diagram:
      """
      @startuml
      A -> B: one
      activate B #FFBBBB
      B -> C ++ #gold : two
      B -> B: self
      activate B #DarkSalmon #blue
      @enduml
      """
    When it is parsed
    Then the lifeline at element 5 activates "B"
    And the lifeline at element 5 has colour "#DarkSalmon"
    And there are 3 participants

  @parser
  Scenario: a colour may touch the name
    # T40 -- B5
    Given the diagram:
      """
      @startuml
      A -> B : one
      ACTIVATE B#red
      B -> A : two
      DEACTIVATE "B"
      activate C
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 activates "B"
    And the lifeline at element 2 has colour "#red"
    And there are 3 participants

  @parser
  Scenario: a colour straight after return is the arrow's, not the label's
    # T36 -- B6: the oracle draws a red arrow labelled "failed"
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      return #red failed
      @enduml
      """
    When it is parsed
    Then the return at element 2 is labelled "failed"

  @parser
  Scenario: & return is a parallel return
    # T37 -- B7
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      A -> C ++ : call2
      return c-back
      & return b-back
      @enduml
      """
    When it is parsed
    Then element 4 is a Return
    And the return at element 4 is labelled "b-back"
    And it is renderable

  @parser
  Scenario: create participant declares the participant and creates it
    # T21 -- B8
    Given the diagram:
      """
      @startuml
      A -> B: one
      create participant C
      B -> C: new
      @enduml
      """
    When it is parsed
    Then the lifeline at element 2 creates "C"
    And participant "C" was declared
    And there are 3 participants
    And it is renderable

  @parser
  Scenario: a hyphen in an activate target is refused
    # T53 -- B9: the oracle reports a syntax error on this line
    Given the diagram:
      """
      @startuml
      A -> B : x
      activate B-C
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "activate"
    And it is not renderable
    And there are 2 participants

  @parser
  Scenario: two ++ tokens on one message are refused
    # T45 -- B10, fixed by area 03 (D16): the oracle stops treating the
    # line as a sequence message; the activation is one token
    Given the diagram:
      """
      @startuml
      A -> B ++ ++ : twice
      @enduml
      """
    When it is parsed
    Then it is not renderable
    And there are 0 messages

  # ------------------------------------------------- parser: refusals (B12)

  @parser
  Scenario: the parser refuses a return with nothing to return to
    # T7 -- "Nowhere to return to."
    Given the diagram:
      """
      @startuml
      participant A
      return
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "return"
    And it is not renderable

  @parser
  Scenario: the parser refuses a return whose only candidate is a group end
    # T49
    Given the diagram:
      """
      @startuml
      alt x
        A -> B : in
      end
      return
      @enduml
      """
    When it is parsed
    Then line 5 is unsupported as "return"

  @parser
  Scenario: the parser refuses a return whose only candidate is a found message
    # T50
    Given the diagram:
      """
      @startuml
      [-> A : found
      return
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "return"

  @parser
  Scenario: the parser refuses deactivate before any message of a participant never activated
    # T8 -- "You cannot deactivate here"
    Given the diagram:
      """
      @startuml
      participant A
      deactivate A
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "deactivate"
    And it is not renderable

  @parser
  Scenario: the parser refuses a bare deactivate with nothing open
    # T54 -- "Nothing to deactivate."
    Given the diagram:
      """
      @startuml
      A -> B : one
      deactivate
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "deactivate"

  @parser
  Scenario: the parser refuses a message after create that is not to the created participant
    # T19 -- the oracle points at the message: After create command, you have to send a message to "C"
    Given the diagram:
      """
      @startuml
      A -> B: one
      create C
      A -> B: not to C
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "create"
    And it is not renderable

  @parser
  Scenario: the parser refuses activate after deactivate of the same participant on the same message
    # T29 -- "Activate/Deactivate already done on B"
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      deactivate B
      activate B
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "activate"

  @parser
  Scenario: the parser refuses activate straight after a return that deactivated the same participant
    # T56
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      return done
      activate B
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "activate"

  @parser
  Scenario: the parser refuses an activation change straight after a delay
    # T30 -- "You cannot Activate/Deactivate just after a ..."
    Given the diagram:
      """
      @startuml
      A -> B: one
      ...
      activate B
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "activate"
    And it is not renderable

  @parser
  Scenario: the parser accepts a deactivate of an inactive participant after a message
    # T4 -- accepted by the oracle, and not an error
    Given the diagram:
      """
      @startuml
      A -> B: hello
      deactivate B
      @enduml
      """
    When it is parsed
    Then it is renderable

  @parser
  Scenario: --++ closes the sender before it opens the receiver, so a bare deactivate after it is accepted
    # T57 -- exit 0: the pop meets an empty stack, then the push leaves B on top
    Given the diagram:
      """
      @startuml
      A -> B --++ : m
      deactivate
      @enduml
      """
    When it is parsed
    Then it is renderable

  @parser
  Scenario: ++-- opens the receiver before it closes the sender, so a bare deactivate after it is refused
    # T57 -- exit 200 on line 3, "Nothing to deactivate.": the pop takes the entry the push made
    Given the diagram:
      """
      @startuml
      A -> B ++-- : m
      deactivate
      @enduml
      """
    When it is parsed
    Then line 3 is unsupported as "deactivate"
    And it is not renderable

  @parser
  Scenario: a return after --++ and a divider still finds the receiver on the stack
    # T58 -- exit 0
    Given the diagram:
      """
      @startuml
      A -> B --++ : m
      == d ==
      |||
      B--
      return ok
      @enduml
      """
    When it is parsed
    Then it is renderable

  # ------------------------------------------ renderer: the activation fold

  @renderer @oracle
  Scenario: a box opens at the message before activate
    # T1
    Given the diagram:
      """
      @startuml
      A -> B: call
      activate B
      B -> C: nested
      activate C
      C --> B: done
      deactivate C
      B --> A: back
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 4

  @renderer
  Scenario: a nested box closes at the message before its deactivate
    # T1
    Given the diagram:
      """
      @startuml
      A -> B: call
      activate B
      B -> C: nested
      activate C
      C --> B: done
      deactivate C
      B --> A: back
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "C" is active from message 2 to message 3

  @renderer
  Scenario: a message that closes its sender's box still leaves from that box
    # T1 -- depth counts the message's activations, not its deactivations
    Given the diagram:
      """
      @startuml
      A -> B: call
      activate B
      B -> C: nested
      activate C
      C --> B: done
      deactivate C
      B --> A: back
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "C" has activation depth 1 at message 3

  @renderer
  Scenario: a box never closed runs to the end
    # T2
    Given the diagram:
      """
      @startuml
      A -> B: one
      activate B
      B -> B: self
      activate B
      B -> C: two
      activate C
      @enduml
      """
    When it is laid out
    Then participant "C" is active from message 3 to the end

  @renderer
  Scenario: a second activate of an active participant nests
    # T2
    Given the diagram:
      """
      @startuml
      A -> B: one
      activate B
      B -> B: self
      activate B
      B -> C: two
      activate C
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 2 at message 3

  @renderer @oracle
  Scenario: the first return answers the most recent activating message
    # T3
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : nested
      return inner
      return outer
      @enduml
      """
    When it is laid out
    Then the return at element 3 answers message 2

  @renderer
  Scenario: the second return answers the message beneath it on the stack
    # T3
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : nested
      return inner
      return outer
      @enduml
      """
    When it is laid out
    Then the return at element 4 answers message 1

  @renderer
  Scenario: a return closes the box of the participant it answers from
    # T3
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : nested
      return inner
      return outer
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to the return at element 4

  @renderer
  Scenario: three returns unwind a three-deep chain innermost first
    # T10
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> C ++ : two
      C -> D ++ : three
      return r3
      return r2
      return r1
      @enduml
      """
    When it is laid out
    Then the return at element 5 answers message 2

  @renderer
  Scenario: ++ on a self-message nests a second box on the same column
    # T11
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> B ++ : self
      return r-self
      return r-one
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 2 at message 2

  @renderer
  Scenario: a return from a self-message answers the self-message
    # T11
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> B ++ : self
      return r-self
      return r-one
      @enduml
      """
    When it is laid out
    Then the return at element 3 answers message 2

  @renderer
  Scenario: nested boxes of one participant close innermost first
    # T11 -- B's outer box runs y=72.77 to 193.9, from message 1 to the second return;
    # the inner one y=112.48 to 155.2, from message 2 to the first
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> B ++ : self
      return r-self
      return r-one
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to the return at element 4

  @renderer @oracle
  Scenario: deactivate pops the top of the return stack whoever it names
    # T12 -- deactivate B pops the entry for B -> C, so the return answers A -> B
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> C ++ : two
      deactivate B
      return which
      @enduml
      """
    When it is laid out
    Then the return at element 4 answers message 1

  @renderer
  Scenario: a box whose stack entry was popped by someone else's deactivate stays open
    # T12
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> C ++ : two
      deactivate B
      return which
      @enduml
      """
    When it is laid out
    Then participant "C" is active from message 2 to the end

  # CONFORMANCE: "Activation nests, and an unbalanced deactivate is an error" -- half wrong
  @renderer @oracle
  Scenario: deactivate of an inactive participant after a message is accepted
    # T4
    Given the diagram:
      """
      @startuml
      A -> B: hello
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 0 at message 1

  @renderer
  Scenario: a return with nothing open answers the previous message
    # T5
    Given the diagram:
      """
      @startuml
      A -> B: hello
      return
      @enduml
      """
    When it is laid out
    Then the return at element 2 answers message 1

  @renderer
  Scenario: a return with nothing open closes no box
    # T5
    Given the diagram:
      """
      @startuml
      A -> B: hello
      return
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 0 at message 1

  @renderer
  Scenario: a return with nothing on the stack leaves an initial activation open
    # T59 -- B's bar runs from the top of the lifeline past the reply to the last message
    Given the diagram:
      """
      @startuml
      activate B
      A -> B : m
      return
      A -> B : later
      @enduml
      """
    When it is laid out
    Then participant "B" is active from the start to the end

  @renderer
  Scenario: an extra return answers the previous return
    # T34
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      return one
      return two
      return three
      @enduml
      """
    When it is laid out
    Then the return at element 3 answers the return at element 2

  @renderer
  Scenario: activate before any message opens a box from the start
    # T9
    Given the diagram:
      """
      @startuml
      activate A
      A -> B: one
      deactivate A
      @enduml
      """
    When it is laid out
    Then participant "A" is active from the start to message 1

  @renderer
  Scenario: two activates before any message nest
    # T43
    Given the diagram:
      """
      @startuml
      activate A #gold
      activate A
      A -> B : first
      deactivate A
      deactivate A
      @enduml
      """
    When it is laid out
    Then participant "A" has activation depth 2 at message 1

  @renderer
  Scenario: two activations of one participant on one message nest
    # T28
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      activate B
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 2 at message 1

  @renderer
  Scenario: three nested self-activations reach depth three
    # T42 -- drawn at x = 61.065, 66.065, 71.065: half a bar's width per level
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> B ++ : two
      B -> B ++ : three
      B -> A : out
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 3 at message 4

  # ------------------------------------------ renderer: message shorthands

  @renderer @oracle
  Scenario: -- on a message deactivates its sender
    # T26
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> A -- : answer
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2

  @renderer
  Scenario: ++-- activates the receiver and deactivates the sender
    # T27
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++-- : pass on
      C -> A --++ : jump
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2

  @renderer
  Scenario: --++ deactivates the sender and activates the receiver
    # T27
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++-- : pass on
      C -> A --++ : jump
      @enduml
      """
    When it is laid out
    Then participant "A" is active from message 3 to the end

  @renderer
  Scenario: ++ on a leftward arrow activates the left-hand name
    # T47 -- A <- D: A is the receiver
    Given the diagram:
      """
      @startuml
      A -> B ++ #gold : one
      A -> C ** : make
      A -> C !! : kill
      A <- D ++ : leftward
      @enduml
      """
    When it is laid out
    Then participant "A" is active from message 4 to the end

  @renderer
  Scenario: ++ on a found message activates its participant
    # T38
    Given the diagram:
      """
      @startuml
      [-> A ++ : found
      A -> B ++ : call
      return inner
      return outer
      @enduml
      """
    When it is laid out
    Then the return at element 4 answers message 1

  # -------------------------------------------------- renderer: autoactivate

  @renderer
  Scenario: under autoactivate a solid arrow activates its receiver
    # T13 -- needs B1 fixed first; the parser refuses autoactivate today
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B: call
      B -> C: nested
      C --> B: done
      B --> A: back
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 4

  @renderer
  Scenario: under autoactivate a dotted arrow deactivates its sender
    # T13
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B: call
      B -> C: nested
      C --> B: done
      B --> A: back
      @enduml
      """
    When it is laid out
    Then participant "C" is active from message 2 to message 3

  @renderer
  Scenario: under autoactivate a return answers the autoactivated message
    # T14
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B: call
      B -> C: nested
      return inner
      return outer
      autoactivate off
      A -> B: plain
      @enduml
      """
    When it is laid out
    Then the return at element 4 answers message 2

  @renderer
  Scenario: autoactivate off stops activating
    # T14
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B: call
      B -> C: nested
      return inner
      return outer
      autoactivate off
      A -> B: plain
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 0 at message 3

  @renderer
  Scenario: autoactivate does not act on a lost message's cross head
    # T41
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B : sync
      B ->> C : async
      C ->x D : lost
      C -\ D : half
      B -> B : self
      A -> E -- : explicit
      @enduml
      """
    When it is laid out
    Then participant "D" is active from message 4 to the end

  @renderer
  Scenario: a written shorthand switches autoactivate off for that message
    # T41
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B : sync
      B ->> C : async
      C ->x D : lost
      C -\ D : half
      B -> B : self
      A -> E -- : explicit
      @enduml
      """
    When it is laid out
    Then participant "E" has activation depth 0 at message 6

  @renderer
  Scenario: under autoactivate a written dotted reply leaves a later return nothing to answer
    # T52 -- the reply popped the stack, so the return reverses the reply
    Given the diagram:
      """
      @startuml
      autoactivate on
      A -> B : call
      B --> A : back
      return extra
      @enduml
      """
    When it is laid out
    Then the return at element 4 answers message 2

  # --------------------------------------- renderer: standalone shorthands

  @renderer
  Scenario: B++ on its own line activates B at the previous message
    # T15 -- needs B2 fixed first
    Given the diagram:
      """
      @startuml
      A -> B: call
      B++
      B -> C: two
      B--
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2

  @renderer
  Scenario: a bare deactivate closes the box of the top message's receiver
    # T16 -- needs B3 fixed first
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      B -> C ++ : two
      deactivate
      deactivate
      @enduml
      """
    When it is laid out
    Then participant "C" is active from message 2 to message 2

  # --------------------------------------------- renderer: groups, anchors

  @renderer
  Scenario: a box opened before a group stays open through it
    # T31
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      alt ok
        B -> C ++ : inner
        return fine
      else bad
        B -> C : other
      end
      return done
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to the return at element 8

  @renderer
  Scenario: a return inside a group branch answers the message inside it
    # T31
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      alt ok
        B -> C ++ : inner
        return fine
      else bad
        B -> C : other
      end
      return done
      @enduml
      """
    When it is laid out
    Then the return at element 4 answers message 2

  @renderer
  Scenario: an activate straight after end is detached and the next message meets its box
    # T32z -- Teoz draws it after the end; Puma (T32) draws it from the top of the lifeline
    Given the diagram:
      """
      @startuml
      A -> B : call
      alt ok
        B -> C : inner
      end
      activate B
      B -> A : later
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 1 at message 3

  @renderer
  Scenario: a note between a message and activate leaves the activation on that message
    # T51
    Given the diagram:
      """
      @startuml
      A -> B : one
      note right: n
      activate B
      B -> A : two
      deactivate B
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2

  @renderer @unmeasured
  Scenario: a deactivate after a message that does not name its participant does not pop the stack
    # T33 shows 1.2026.3 popping it: its return answers message 2, drawn D -> C.
    # 87fe16c detaches the deactivate (SequenceDiagram.java:392-393), so the return answers message 1.
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      C -> D : unrelated
      deactivate B
      return which
      @enduml
      """
    When it is laid out
    Then the return at element 4 answers message 1

  @renderer @unmeasured
  Scenario: a deactivate straight after end does not pop the stack
    # T55 shows 1.2026.3 popping it and then refusing the return: "Nowhere to return to."
    # 87fe16c detaches the deactivate, so the return answers message 1.
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      alt x
      A -> C : two
      end
      deactivate B
      return r
      @enduml
      """
    When it is laid out
    Then the return at element 6 answers message 1

  @renderer
  Scenario: a deactivate straight after a divider closes the box before the next message
    # T35 -- 1.2026.3 attaches it to message 1, so the box ends above the divider; 87fe16c
    # makes the divider an anchor (SequenceDiagram.java:275) and ends it below. Both leave depth 0 here.
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      == phase ==
      deactivate B
      A -> B : again
      @enduml
      """
    When it is laid out
    Then participant "B" has activation depth 0 at message 2

  # ------------------------------------------- renderer: create and destroy

  # CONFORMANCE: "create X before a message draws the participant at that point"
  @renderer @oracle
  Scenario: create before a message makes that message the creating one
    # T18 -- C's head is drawn at message 2's row
    Given the diagram:
      """
      @startuml
      A -> B: one
      create C
      B -> C: new
      C -> A: hi
      @enduml
      """
    When it is laid out
    Then participant "C" is created at message 2

  @renderer
  Scenario: ** on a message creates its receiver at that message
    # T20
    Given the diagram:
      """
      @startuml
      A -> B: one
      B -> C ** : new
      C -> A: hi
      @enduml
      """
    When it is laid out
    Then participant "C" is created at message 2

  @renderer
  Scenario: destroy after a message destroys the participant at that message
    # T22 -- the X is drawn at message 1's row
    Given the diagram:
      """
      @startuml
      A -> B: one
      destroy B
      A -> A: after
      @enduml
      """
    When it is laid out
    Then participant "B" is destroyed at message 1

  @renderer
  Scenario: !! on a message destroys its receiver at that message
    # T23
    Given the diagram:
      """
      @startuml
      A -> B !! : kill
      A -> A: after
      @enduml
      """
    When it is laid out
    Then participant "B" is destroyed at message 1

  @renderer
  Scenario: destroy of an active participant closes its box
    # T24
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> C: two
      destroy B
      @enduml
      """
    When it is laid out
    Then participant "B" is active from message 1 to message 2

  # ------------------------------------------------- renderer: refusals

  @renderer
  Scenario: a return with no message before it is refused
    # T7 -- "Nowhere to return to."
    Given the diagram:
      """
      @startuml
      participant A
      return
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "return"

  @renderer
  Scenario: a return whose only candidate is a group end is refused
    # T49 -- "Nowhere to return to."
    Given the diagram:
      """
      @startuml
      alt x
        A -> B : in
      end
      return
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "return"

  @renderer
  Scenario: a return whose only candidate is a found message is refused
    # T50 -- "Nowhere to return to."
    Given the diagram:
      """
      @startuml
      [-> A : found
      return
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "return"

  @renderer
  Scenario: deactivate before any message of a participant never activated is refused
    # T8 -- "You cannot deactivate here"
    Given the diagram:
      """
      @startuml
      participant A
      deactivate A
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "deactivate"

  @renderer
  Scenario: create followed by a message not to the created participant is refused
    # T19 -- After create command, you have to send a message to "C"
    Given the diagram:
      """
      @startuml
      A -> B: one
      create C
      A -> B: not to C
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "create"

  @renderer
  Scenario: activate after deactivate of the same participant on the same message is refused
    # T29 -- "Activate/Deactivate already done on B"
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      deactivate B
      activate B
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "activate"

  @renderer
  Scenario: activate straight after a return that deactivated the same participant is refused
    # T56 -- "Activate/Deactivate already done on B"
    Given the diagram:
      """
      @startuml
      A -> B ++ : call
      return done
      activate B
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "activate"

  @renderer
  Scenario: an activation change straight after a delay is refused
    # T30 -- "You cannot Activate/Deactivate just after a ..."
    Given the diagram:
      """
      @startuml
      A -> B: one
      ...
      activate B
      @enduml
      """
    When it is laid out
    Then the layout is refused naming "activate"

  # ------------------------------------------------------------- oracle

  @oracle
  Scenario: the oracle refuses a return with nothing to return to
    # T7
    Given the diagram:
      """
      @startuml
      participant A
      return
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Nowhere to return to."

  @oracle
  Scenario: the oracle refuses deactivate before any message
    # T8
    Given the diagram:
      """
      @startuml
      participant A
      deactivate A
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "You cannot deactivate here"

  @oracle
  Scenario: the oracle refuses a bare deactivate with nothing open
    # T54
    Given the diagram:
      """
      @startuml
      A -> B : one
      deactivate
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 200
    And the oracle's output contains "Nothing to deactivate."

  @oracle
  Scenario: the oracle accepts a deactivate of an inactive participant after a message
    # T4
    Given the diagram:
      """
      @startuml
      A -> B: hello
      deactivate B
      @enduml
      """
    When it is run through the oracle
    Then the oracle exits 0

  @oracle
  Scenario: the oracle draws three nested activations as a staircase of boxes
    # T10
    Given the diagram:
      """
      @startuml
      A -> B ++ : one
      B -> C ++ : two
      C -> D ++ : three
      return r3
      return r2
      return r1
      @enduml
      """
    When it is run through the oracle
    And it is run through the oracle as classic svg: 1.2026.3, parse evidence, not the target picture
    Then the oracle's output matches transcript 10 of 04-lifelines-and-activation.md

  # ------------------------------------------------------------------
  # Every colour of an activation and a return is looked up (T61, T62,
  # B14).
  # ------------------------------------------------------------------

  @parser
  Scenario: activate with a colour the oracle does not know is refused
    # T61; B14
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      activate A #yllow
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#yllow"
    And it is not renderable

  @parser
  Scenario: the border colour of activate is looked up too
    # T61; B14
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      activate A #red #12345Z
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#12345Z"

  @parser
  Scenario: deactivate, destroy and the ++ shorthand check their colour
    # T61; B14
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      deactivate A #yllow
      destroy A #yllow
      A ++ #yllow
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#yllow"
    And line 5 is unsupported as "#yllow"
    And line 6 is unsupported as "#yllow"

  @parser
  Scenario: an activation colour the oracle knows is kept, in any case or as hex
    # T61; B14 (controls)
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      activate A #yellow
      activate A #YELLOW
      activate A #123456
      @enduml
      """
    When it is parsed
    Then the lifeline at element 3 has colour "#yellow"
    And the lifeline at element 4 has colour "#YELLOW"
    And the lifeline at element 5 has colour "#123456"
    And it is renderable

  @parser
  Scenario: a return with a colour the oracle does not know is refused
    # T62; B14
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      return #yllow r
      @enduml
      """
    When it is parsed
    Then line 4 is unsupported as "#yllow"
    And it is not renderable

  @parser
  Scenario: a return colour the oracle knows is kept
    # T62; B14 (control)
    Given the diagram:
      """
      @startuml
      participant A
      A -> A : m
      return #red r
      @enduml
      """
    When it is parsed
    Then element 3 is a Return
    And it is renderable
