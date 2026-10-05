# The unlinked fold (formal-spec/02-participants.md, *`hide unlinked`*;
# 07-skinparam-and-style.md, *`hide` / `show`*): which participants some
# event names, and from that which columns are drawn under
# `hide unlinked`.

module PlantUML
  module UnlinkedFold
    # A message's end at the diagram's edge, `[` or `]`, names nobody.
    UNLINKED_EDGES = {"[", "]"}

    # Every participant id some element of `elements` names, measured on
    # 1.2026.3 one kind of event at a time:
    #
    # - a message's two ends, found and lost messages included (02,
    #   transcript 93), but **not** the extra receivers of a multicast
    #   `A -> B & C`, which the oracle drops under `hide unlinked`
    #   (transcript 92);
    # - a lifeline command's target: `activate`, `deactivate`, `destroy`,
    #   `create` (transcripts 74, 84, 85, 88);
    # - every participant a note names (transcript 83). A `note left` with
    #   no participant names nobody (transcript 94).
    #
    # - every participant a `ref` names (transcript 86, measured again by
    #   burl-ff on 2026-10-04: `ref over C` links C).
    #
    # A declaration, a `box` (transcript 87) and a `return` (which names
    # no participant) link nobody.
    def self.linked(elements : Array(Element)) : Set(String)
      ids = Set(String).new
      elements.each do |el|
        case el
        when Message
          {el.from, el.to}.each { |p| ids << p unless UNLINKED_EDGES.includes?(p) }
        when Lifeline
          ids << el.target
        when Note, Ref
          ids.concat(el.participants)
        end
      end
      ids
    end

    # The columns drawn, left to right: `Diagram#participants`, less every
    # participant no event names when the source says `hide unlinked`
    # (07, T104; the last `hide`/`show unlinked` wins, 02 transcript 89).
    #
    # ```
    # d = PlantUML.parse("hide unlinked\nparticipant Idle\nA -> B : hi")
    # PlantUML::UnlinkedFold.columns(d).map(&.id) # => ["A", "B"]
    # ```
    def self.columns(diagram : Diagram) : Array(Participant)
      all = diagram.participants
      return all unless diagram.hides.unlinked?
      ids = linked(diagram.elements)
      all.select { |p| ids.includes?(p.id) }
    end
  end
end
