# The group fold (formal-spec/05-groups-notes-dividers.md, *The group
# fold*), and the two note questions that ride on the same walk: which
# element an arrow note is drawn against (S20, S21), and which columns a
# participant note covers (S18, S19).
#
# A pure function over the parser's element stream: it reads elements,
# never changes them, and never consults participants except to answer
# `GroupFold.note_columns`, which is a question about columns. Element
# positions are 0-based indices into the array it was given.

module PlantUML
  module GroupFold
    # One group: a `GroupStart`, the `GroupElse`s that split it into
    # branches and the `GroupEnd` that closed it, if one did.
    class Group
      getter start : GroupStart
      # Where the `GroupStart` is in the stream.
      getter start_index : Int32
      # The group open around this one when it started, or nil at top
      # level (fold step 2).
      getter parent : Group?
      # 0 at top level, the parent's depth + 1 inside it (step 2).
      getter depth : Int32
      # Where each `GroupElse` of this group is, in order (step 3).
      getter else_indices = [] of Int32
      # Where the paired `GroupEnd` is; nil when the stream ended with
      # this group still open (step 6).
      property end_index : Int32? = nil
      # One past the last element the group encloses: its `GroupEnd`, or
      # the end of the stream for a group left open (step 6, teoz).
      property stop_index : Int32 = 0

      def initialize(@start, @start_index, @parent)
        @depth = (parent.try(&.depth) || -1) + 1
      end

      def closed? : Bool
        !@end_index.nil?
      end

      # The indices of the elements strictly between the start and the
      # end, nested groups whole and every branch included (step 5).
      def enclosed : Range(Int32, Int32)
        (start_index + 1)...stop_index
      end

      def encloses?(index : Int32) : Bool
        enclosed.includes?(index)
      end

      # True when `other` is this group's parent, or its parent's, and
      # so on up.
      def nested_in?(other : Group) : Bool
        p = parent
        while p
          return true if p.same?(other)
          p = p.parent
        end
        false
      end
    end

    # What one fold over a stream found.
    class Result
      # Every group, in the order their starts appear.
      getter groups = [] of Group
      # The group each `GroupElse` belongs to, by the else's index.
      getter else_owner = {} of Int32 => Group
      # The `GroupElse` and `GroupEnd` indices that found no group open.
      # The oracle rejects the diagram for these (S4); the parser refuses
      # them before they get here, so this is empty for anything
      # `PlantUML.parse` produced.
      getter strays = [] of Int32
      # The element each arrow note (`note left :`, `note right :`,
      # `note top :`, `note bottom :`) is drawn against, by the note's
      # index; nil when there was nothing to attach to (S21).
      getter note_anchor = {} of Int32 => Int32?

      def group_at?(index : Int32) : Group?
        groups.find { |g| g.start_index == index }
      end
    end

    # The positions of a note that names no participant and is placed
    # against the previous event instead (S15).
    GROUP_FOLD_ARROW_NOTE = {NotePosition::Left, NotePosition::Right,
                             NotePosition::Top, NotePosition::Bottom}

    # Fold the stream. Steps are the spec's.
    def self.group_fold(elements : Array(Element)) : Result
      result = Result.new
      stack = [] of Group # step 1: innermost last
      anchor = nil.as(Int32?)
      elements.each_with_index do |el, i|
        case el
        when GroupStart # step 2
          g = Group.new(el, i, stack.last?)
          result.groups << g
          stack << g
        when GroupElse # step 3
          if top = stack.last?
            top.else_indices << i
            result.else_owner[i] = top
          else
            result.strays << i
          end
        when GroupEnd # step 4
          if top = stack.pop?
            top.end_index = i
            top.stop_index = i
          else
            result.strays << i
          end
        end
        # Step 5 needs no bookkeeping: a group encloses its index range.

        if el.is_a?(Note) && GROUP_FOLD_ARROW_NOTE.includes?(el.position)
          result.note_anchor[i] = anchor
        end
        anchor = i if group_fold_anchor?(el)
      end
      # Step 6: what is still open encloses everything after its start.
      stack.each { |g| g.stop_index = elements.size }
      result
    end

    # Whether an arrow note written after `el` is drawn against it: Java's
    # `EventWithNote`, which `getLastEventWithNote` looks back for past
    # every other event (`SequenceDiagram.java:154-159 @ 87fe16c0`; S20).
    #
    # Its implementers are `AbstractMessage` (a message, and a `return`,
    # which Java builds as a message: T101), `Reference` (T97), and
    # `GroupingLeaf` -- an `else` as well as an `end`
    # (`GroupingLeaf.java:48`; T59, T102).
    #
    # The parser asks this too, to refuse a note whose anchor is an
    # `else` (D32): the oracle attaches it there and draws nothing, so
    # such a note never reaches the fold from `PlantUML.parse`. It stays
    # an anchor here so the notes after it pair as the oracle pairs them.
    #
    # burl refuses every `ref`, so a ref reaches here as `Unsupported`
    # naming "ref"; it anchors for the same reason.
    def self.group_fold_anchor?(el : Element) : Bool
      case el
      when Message, Return, GroupElse, GroupEnd then true
      when Unsupported                          then el.construct == "ref"
      else                                           false
      end
    end

    # The leftmost and rightmost column a participant note covers, by
    # participant id, in the diagram's column order: `note over X, Y`
    # spans from whichever of the two is further left to the other,
    # whatever order they are written in (S18); `note over X` covers X;
    # `note across` covers every column (S19). nil for a note placed
    # beside a column or against an event, which spans none.
    def self.note_columns(diagram : Diagram, note : Note) : {String, String}?
      columns = diagram.participants.map(&.id)
      return nil if columns.empty?
      case note.position
      when .across?
        {columns.first, columns.last}
      when .over?
        at = note.participants.compact_map { |id| columns.index(id) }
        return nil if at.empty?
        {columns[at.min], columns[at.max]}
      end
    end
  end
end
