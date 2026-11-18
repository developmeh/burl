module PlantUML::State
  # A state diagram's node (plan 1355 S1): a state, or the diagram's start
  # or end, which `[*]` writes on the left of a transition and on its right.
  # `label` is what the state draws: its quoted name, or its name.
  #
  # The pseudo-states (S6) are what a stereotype makes of a `state` line
  # (`Stereogroup.getLeafType`, read at 149874a): `<<choice>>` a diamond,
  # `<<fork>>` and `<<join>>` a bar, `<<start>>` and `<<end>>` the start's
  # and the end's circles, `<<history>>` and `<<history*>>` the history
  # circles that `[H]` and `[H*]` also name. `Sdl` is a state stereotyped
  # `<<sdlreceive>>`, drawn as a frame (`EntityImageState2`). None draws
  # its label.
  enum Kind
    State
    Start
    End
    Choice
    ForkJoin
    History
    DeepHistory
    Sdl
    # A note (S7): on a state (`note left of X : text`), or floating
    # (`note "text" as N`).
    Note
    # A transition's label drawn as a node of its own (S11;
    # `stateDiagramEdgeLabelStyle node`, `-[node]->`): STATE_TRANSITION_LABEL.
    TransitionLabel
    # A composite's entry and exit points, pins and expansion nodes (S9):
    # `EntityPosition`, drawn on its frame by `EntityImageStateBorder`.
    EntryPoint
    ExitPoint
    InputPin
    OutputPin
    ExpansionInput
    ExpansionOutput
    # A `json X { … }` entity (S13): its data drawn as a table
    # (`EntityImageJson`).
    Json

    def port? : Bool
      entry_point? || exit_point? || input_pin? || output_pin? || expansion_input? || expansion_output?
    end

    # Ranked first in its composite's cluster (`EntityPosition.getInputs`).
    def input? : Bool
      entry_point? || input_pin? || expansion_input?
    end
  end
end
