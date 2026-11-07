module PlantUML::Render
  # The lifeline commands a note reads past (08 A12a, T187), apart from
  # `note.cr` to keep it under burl-shape's 500 lines.
  class NoteTile
    # The `activate X` lines straight after this note that are attached to
    # a message (`LiveBoxes.getLevelAtInternal`'s Note branch, `:183-203 @
    # 149874a`). The walk passes other notes and lines that are no event
    # (a declaration, a skinparam, `autonumber`), steps over life events
    # of other participants and every `deactivate`, and stops at anything
    # else. It reads the raw fold: the attachment it needs is the
    # parser's, before any layout rewrites it (a note after a `|||` gap,
    # probe na1). A note in a `/` row never walks in 1.2026.8, and every
    # command this walk would count after one is refused before layout
    # (`check_after_row`).
    private def activates_after(ctx : Context, fold : ActivationFold::Result, participant : String) : Int32
      elements = ctx.diagram.elements
      count = 0
      (index + 1...elements.size).each do |i|
        case elements[i]
        when Note, ParticipantDecl, Skinparam, Autonumber, Autoactivate, Pragma, Scale
          next
        when Lifeline, BareDeactivate
          count += fold.events.count { |e|
            e.raised == i && e.participant == participant && e.action.activate? && e.attachment.anchored?
          }
        else
          break
        end
      end
      count
    end

    # A lifeline command attached to the message before a `/` row, and
    # written after the row. To 1.2026.8 the row is one `Notes` event,
    # which stops the message's look ahead for its life events
    # (`LiveBoxes.nextLife`, `:130-140 @ 149874a`), so the arrow or the bar
    # moves. Unmeasured as a rule, so refused where the shard's picture
    # differs (`moved_by_row?`). A command with a `|||` gap or a ref
    # between it and its message is not refused here: the look ahead stops
    # at that first, and the row plays no part (lane-puml-lifecmd's s3, the
    # bar where the same source without the row puts it).
    def self.check_after_row(ctx : Context, index : Int32) : Nil
      elements = ctx.diagram.elements
      fold = ActivationFold.fold(elements)
      (index + 1...elements.size).each do |i|
        el = elements[i]
        case el
        when Note, ParticipantDecl, Skinparam, Autonumber, Autoactivate, Pragma, Scale
          next
        when Lifeline, BareDeactivate
          if fold.events.any? { |e| e.raised == i && (at = e.attached_to) && !gap_or_ref?(elements, at, i) && moved_by_row?(fold, e, at) }
            raise Refused.new("a lifeline command after a / note row", el.line_number)
          end
        else
          break
        end
      end
    end

    # Which commands after a `/` row the shard draws otherwise than
    # 1.2026.8, measured 2026-11-07 on the jar against master efa7a7a2. An
    # `activate` always (m01, m03, burl-support's s01, s04, p10). A
    # `deactivate` only when it closes a bar and its message carries no
    # `activate` of the same participant (q01, q04, q06, q23 differ;
    # burl-support's s02 and p12, q03, q20 and q24 agree). A `destroy` is
    # not refused here: it is the lifeline tile's to draw or refuse
    # (`ActivationGeometry.walk_stopped?`, T183).
    private def self.moved_by_row?(fold : ActivationFold::Result, e : ActivationFold::Event, at : Int32) : Bool
      case e.action
      when .activate?
        true
      when .deactivate?
        fold.bars(e.participant).any? { |b| b.closing == e } &&
          fold.events.none? { |o| o.action.activate? && o.participant == e.participant && o.attached_to == at }
      else
        false
      end
    end

    private def self.gap_or_ref?(elements : Array(Element), from : Int32, to : Int32) : Bool
      (from + 1...to).any? { |j| (el = elements[j]).is_a?(Ref) || (el.is_a?(Spacer) && el.kind.gap?) }
    end
  end
end
