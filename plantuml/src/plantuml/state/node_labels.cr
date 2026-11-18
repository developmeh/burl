module PlantUML::State
  # A transition's label drawn as a node of its own (plan 1355 S11):
  # `skinparam stateDiagramEdgeLabelStyle node`, or `-[node]->` on one
  # transition (`CommandLinkStateCommon.createTransitionWithIntermediateNode`,
  # read at 149874a; measured on w43-w45 against 1.2026.10). The label
  # becomes a leaf between the transition's ends, created after both, and
  # the transition two: source to label, undecorated, and label to target,
  # with the transition's own head. Each has length 2 (`minlen=1`); an up
  # or left transition inverts both, a right one is drawn down, and its
  # colour and line style go on both.
  NO_HEAD_TAG    = "end:none"
  NODE_TAG       = "style:node"
  FIRST_HALF_TAG = "label:first"
  LABEL_NODE     = "[T]"

  class Parser < PlantUML::Parser
    # Each label node's text, by its alias.
    @label_texts = {} of String => String

    # The transitions with their node-style labels split in two, and each
    # one's composite. Called once, before entities and numbers are read.
    private def expand_node_labels : Nil
      global = @skinparams.any? { |k, v| PlantUML::Skinparam.normalize(k) == "statediagramedgelabelstyle" && v.strip.downcase == "node" }
      links = [] of Description::Link
      parents = [] of String?
      notes = {} of Int32 => Array(String)
      seen = Set({String, String, String}).new
      @links.each_with_index do |l, i|
        node = l.tags.includes?(NODE_TAG)
        if node && l.label.strip.empty?
          # `-[node]->` with no label makes no node; what its style draws
          # is unmeasured.
          gap(l.line_number, "", "a node-style transition with no label")
          next
        end
        if !(node || global) || l.label.strip.empty? || l.tags.includes?(NOTE_TAG)
          @link_notes[i]?.try { |n| notes[links.size] = n }
          links << l
          parents << @link_parents[i]
          next
        end
        if @link_notes.has_key?(i)
          gap(l.line_number, "", "a note on a transition whose label is drawn as a node")
          next
        end
        unless seen.add?({l.from, l.to, l.label})
          # The jar names the node by its ends, its label and the clock's
          # millisecond, so two alike may share one node: unmeasured.
          gap(l.line_number, "", "two node-style labels alike on one pair of states")
          next
        end
        name = "#{LABEL_NODE}#{@label_texts.size + 1}"
        @label_texts[name] = l.label
        style = l.tags.reject { |t| t == NODE_TAG || t.starts_with?("start:") || t.starts_with?("end:") }
        # Each half is length 2 whatever the direction: the jar inverts both
        # for LEFT or UP and drops RIGHT, so a sideways one lays out down
        # (burl-support's break pass on bcb1532c: `A -right-> B : lbl`,
        # 72x345).
        dir = l.direction.in?("LEFT", "UP") ? "UP" : nil
        links << Description::Link.new(l.from, name, "", l.line_number, 2, dir, true, false, false, style + [NO_HEAD_TAG, FIRST_HALF_TAG])
        links << Description::Link.new(name, l.to, "", l.line_number, 2, dir, true, false, false, l.tags.reject(&.==(NODE_TAG)))
        parents << @link_parents[i] << @link_parents[i]
      end
      @links = links
      @link_parents = parents
      @link_notes = notes
    end

    # A link's ends in creation order: a label node's first half creates
    # the transition's target before the node (w43: State2 is 4, the label
    # 5).
    private def ends_in_order(i : Int32) : Array(String)
      l = @links[i]
      return [l.from, l.to] unless l.tags.includes?(FIRST_HALF_TAG)
      [l.from, @links[i + 1].to, l.to]
    end
  end

  module Draw
    # The label node (`EntityImageStateTransitionLabel`, measured on w43
    # and w45): its lines at 13, 4 in each way; a rect with no fill and
    # no stroke, corners 2.5.
    LABEL_NODE_PAD    = 4.0
    LABEL_NODE_CORNER = 2.5

    private def self.label_node_lines(e : Entity) : Array(Array(Render::Creole::Piece))
      e.label.split("\\n").map do |t|
        Render::Creole.pieces(t, LABEL_SIZE, "state diagram's text", e.line_number, unicode: true, escape: BODY_ESCAPE)
      end
    end

    def self.label_node_image(e : Entity, m : Render::TextMeasure) : Image
      lines = label_node_lines(e)
      tw = lines.max_of { |ps| ps.sum { |p| Render::Creole.width(m, p) } }
      th = lines.size * (m.ascent(LABEL_SIZE) + m.descent(LABEL_SIZE))
      Image.new(tw + 2 * LABEL_NODE_PAD, th + 2 * LABEL_NODE_PAD, tw)
    end

    # Each line's start and baseline: centred in the block 4 in, one line
    # height apart (w45: `next step` centred over the longer second line).
    private def self.label_node_text(e : Entity, at : Point, m : Render::TextMeasure) : Array({Float64, Float64, Array(Render::Creole::Piece)})
      line_h = m.ascent(LABEL_SIZE) + m.descent(LABEL_SIZE)
      lines = label_node_lines(e)
      widths = lines.map { |ps| ps.sum { |p| Render::Creole.width(m, p) } }
      lines.map_with_index do |ps, k|
        {at[0] + LABEL_NODE_PAD + (widths.max - widths[k]) / 2, at[1] + LABEL_NODE_PAD + m.ascent(LABEL_SIZE) + k * line_h, ps}
      end
    end

    private def self.draw_label_node(items : Array(Render::DL::Prim), e : Entity, img : Image, at : Point, m : Render::TextMeasure) : Nil
      none = Render::DL::Stroke.new(Render::DL::NONE, 1.0, widthless: true)
      items << Render::DL::Rect.new(at[0], at[1], img.w, img.h, Render::DL::Paint.new(fill: "none", stroke: none), LABEL_NODE_CORNER, LABEL_NODE_CORNER)
      label_node_text(e, at, m).each do |(x, base, ps)|
        Render::Creole.runs(ps, x, base, m.descent(LABEL_SIZE), m).each { |t| Render::Draw.text(items, t, fill: INK) }
      end
    end

    # Its extent: the rect from 1 above and left, and each line as a text.
    private def self.label_node_boxes(e : Entity, img : Image, at : Point, m : Render::TextMeasure) : Array({Float64, Float64, Float64, Float64})
      x, y = at
      boxes = [{x - 1, y - 1, x + img.w - 1, y + img.h - 1}]
      label_node_text(e, at, m).each do |(tx, base, ps)|
        boxes << {tx, base - m.line_height(LABEL_SIZE) + 1.5, tx + ps.sum { |p| Render::Creole.width(m, p) }, base + 1.5}
      end
      boxes
    end
  end
end
