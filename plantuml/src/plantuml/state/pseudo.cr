module PlantUML::State
  # The pseudo-states and the `<<sdlreceive>>` frame (plan 1355 S6), as
  # 1.2026.8 sizes and draws them (`EntityImageBranch`,
  # `EntityImageSynchroBar`, `EntityImagePseudoState`,
  # `EntityImageDeepHistory`, `EntityImageState2` with `USymbolFrame`, read
  # at 149874a; measured on w14, w12 and w13). None draws its label.
  module Draw
    # `<<choice>>`: a diamond 24 by 24, `activityDiagram`'s diamond paint.
    CHOICE_SIDE = 24.0
    # `<<fork>>`, `<<join>>`: a bar 80 by 8, filled #555, unstroked.
    BAR_W    = 80.0
    BAR_H    =  8.0
    BAR_FILL = "#555555"
    # `<<history>>`, `[H]`: a circle 22 across, with H or H* centred.
    HISTORY_D = 22.0
    # `<<sdlreceive>>`: the label 6 in either side (`BodyFactory`), then
    # the frame's margins, 15 left and 25 right, 20 above and 10 below;
    # the frame's corner at a third of its width, 12 down, cut 7.
    SDL_PAD     =  6.0
    SDL_LEFT    = 15.0
    SDL_RIGHT   = 25.0
    SDL_TOP     = 20.0
    SDL_BOTTOM  = 10.0
    SDL_TAB_H   = 12.0
    SDL_TAB_CUT =  7.0

    def self.pseudo_image(e : Entity, m : Render::TextMeasure, hide_empty : Bool) : Image
      case e.kind
      when .choice?                  then Image.new(CHOICE_SIDE, CHOICE_SIDE, 0.0)
      when .fork_join?               then Image.new(BAR_W, BAR_H, 0.0)
      when .history?, .deep_history? then Image.new(HISTORY_D, HISTORY_D, 0.0)
      else
        # `GeneralImageBuilder` draws an empty state under `hide empty
        # description` before it looks for `<<sdlreceive>>`: unmeasured.
        raise Render::Refused.new("an <<sdlreceive>> state under hide empty description", e.line_number) if hide_empty
        tw = m.width(e.label, NAME_SIZE)
        Image.new(tw + 2 * SDL_PAD + SDL_LEFT + SDL_RIGHT, m.ascent(NAME_SIZE) + m.descent(NAME_SIZE) + SDL_TOP + SDL_BOTTOM, tw)
      end
    end

    def self.shape_of(k : Kind) : Description::Dot::Shape
      case k
      in .state?                                        then Description::Dot::Shape::Rounded
      in .start?, .end?, .history?, .deep_history?      then Description::Dot::Shape::Circle
      in .choice?                                       then Description::Dot::Shape::Diamond
      in .json?                                         then Description::Dot::Shape::Table
      in .fork_join?, .sdl?, .note?, .transition_label? then Description::Dot::Shape::Rect
      in .entry_point?, .exit_point?, .input_pin?, .output_pin?, .expansion_input?, .expansion_output?
        Description::Dot::Shape::Rect
      end
    end

    private def self.draw_pseudo(items : Array(Render::DL::Prim), e : Entity, img : Image, x : Float64, y : Float64,
                                 m : Render::TextMeasure, paints : Styled? = nil) : Nil
      line = Render::DL::Stroke.new(BORDER, BORDER_WIDTH)
      case e.kind
      when .choice?
        h = CHOICE_SIDE / 2
        pts = [{x + h, y}, {x + 2 * h, y + h}, {x + h, y + 2 * h}, {x, y + h}, {x + h, y}]
        c = paints.try(&.choice) || Styled::Paint.new(FILL, BORDER, BORDER_WIDTH, INK)
        items << Render::DL::Poly.new(pts, Render::DL::Paint.new(fill: c.fill, stroke: Render::DL::Stroke.new(c.line, c.width)))
      when .fork_join?
        items << Render::DL::Rect.new(x, y, BAR_W, BAR_H,
          Render::DL::Paint.new(fill: BAR_FILL, stroke: Render::DL::Stroke.new(Render::DL::NONE, 1.0, widthless: true)))
      when .history?, .deep_history?
        r = HISTORY_D / 2
        items << Render::DL::Ellipse.new(x + r, y + r, r, r, Render::DL::Paint.new(fill: FILL, stroke: line))
        s = e.kind.history? ? "H" : "H*"
        th = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
        text(items, s, x + (HISTORY_D - m.width(s, NAME_SIZE)) / 2, y + (HISTORY_D - th) / 2 + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number, plain: true)
      else
        items << Render::DL::Rect.new(x, y, img.w, img.h, Render::DL::Paint.new(fill: FILL, stroke: line), CORNER, CORNER)
        tab = x + img.w / 3
        segs = [
          Render::DL::Segment.new('M', [tab, y]),
          Render::DL::Segment.new('L', [tab, y + SDL_TAB_H - SDL_TAB_CUT]),
          Render::DL::Segment.new('L', [tab - SDL_TAB_CUT, y + SDL_TAB_H]),
          Render::DL::Segment.new('L', [x, y + SDL_TAB_H]),
        ]
        items << Render::DL::Path.new(segs, Render::DL::Paint.new(fill: "none", stroke: line))
        text(items, e.label, x + SDL_LEFT + SDL_PAD, y + SDL_TOP + m.ascent(NAME_SIZE), NAME_SIZE, m, e.line_number)
      end
    end

    # A pseudo-state's extent, as `LimitFinder` takes it: a polygon 10
    # wider each way, a rect from 1 above and left to 1 short, an ellipse
    # from its corner to 1 short. A history's H counts as a text does, from
    # its baseline less its height plus 1.5 to 1.5 under it, which reaches
    # 1.136 above the circle (w13, measured: its composite 1 taller).
    private def self.pseudo_box(e : Entity, img : Image, x : Float64, y : Float64, m : Render::TextMeasure) : {Float64, Float64, Float64, Float64}
      case e.kind
      when .choice? then {x - 10, y, x + img.w + 10, y + img.h}
      when .history?, .deep_history?
        th = m.ascent(NAME_SIZE) + m.descent(NAME_SIZE)
        base = y + (HISTORY_D - th) / 2 + m.ascent(NAME_SIZE)
        {x, {y, base - m.line_height(NAME_SIZE) + 1.5}.min, x + img.w - 1, {y + img.h - 1, base + 1.5}.max}
      else {x - 1, y - 1, x + img.w - 1, y + img.h - 1}
      end
    end
  end
end
