module PlantUML::Activity
  # One instruction of a new-syntax activity diagram (formal-spec 15 G2).
  # Each carries what the line before it said about the arrow into it: the
  # colour `link #c` gave it (S3), and the label `->text;` gave it (S10).
  abstract class Node
    getter line_number : Int32
    property link : String? = nil
    property arrow_label : String? = nil

    def initialize(@line_number)
    end

    # The bodies it holds, for a walk of the tree: none, unless it is a block.
    def bodies : Array(Array(Node))
      [] of Array(Node)
    end
  end

  # `:text;` or a list form (`- text`, `* text`): its lines, read as creole
  # when drawn.
  class Action < Node
    getter lines : Array(String)
    # Its stereogroup (S16): the fill, text and border colours it gives,
    # and the box style it names.
    property fill : String? = nil
    property font : String? = nil
    property line : String? = nil
    property style : String? = nil
    # The note written after it (S19).
    property note : Note? = nil
    # `detach` or `kill` written after it (S22): its flow ends at it.
    property? killed : Bool = false

    def initialize(line_number, @lines)
      super(line_number)
    end
  end

  # `note left|right: text` or `note` … `end note` (S19): its lines, which
  # side of its action, and whether it floats (no link).
  record Note, lines : Array(String), right : Bool, floating : Bool

  # `while (c) is (in)` … `endwhile (out)` (S11): its condition, the label
  # on the way into its body and on the way out, its body, the colour
  # `<<#c>>` gives its hexagon, and a `backward:` action on the way back.
  class While < Node
    getter cond : String
    getter in_label : String?
    property out_label : String? = nil
    getter body = [] of Node
    property fill : String? = nil
    property backward : Action? = nil

    def initialize(line_number, @cond, @in_label)
      super(line_number)
    end

    def bodies : Array(Array(Node))
      [body]
    end
  end

  # `repeat` … `repeat while (c) is (yes) not (no)` (S12): the action
  # `repeat :R;` starts it with, if any, and the colour `<<#c>>` gives that;
  # its body; its condition and labels, read at its end; and a `backward:`.
  class Repeat < Node
    property start : Action? = nil
    property fill : String? = nil
    getter body = [] of Node
    property cond : String = ""
    property yes : String? = nil
    property no : String? = nil
    property backward : Action? = nil
    # `skinparam conditionStyle` (S17): :hexagon, :empty_diamond or
    # :inside_diamond.
    property style : Symbol = :hexagon

    def bodies : Array(Array(Node))
      [body]
    end
  end

  # `start`, `stop` and `end` (S2).
  class Start < Node
  end

  class Stop < Node
  end

  class End < Node
  end

  # One branch of an `if` or an `elseif`: its condition, the label on the
  # way in (`then (yes)`, or the `is`/`equals` test), the label written
  # before an `elseif` (`(no) elseif`), its body, and the colour a
  # `<<#colour>>` stereotype gives its hexagon (jar `*_stereo`).
  class Branch
    getter cond : String
    getter label : String?
    getter before : String?
    getter line_number : Int32
    getter body = [] of Node
    property fill : String? = nil

    def initialize(@cond, @label, @before, @line_number)
    end
  end

  # `if` … `elseif` … `else` … `endif`. The diamonds are filled with the
  # first branch's colour, where a branch has none of its own
  # (`FtileFactoryDelegatorIf`).
  class If < Node
    getter branches = [] of Branch
    getter else_body = [] of Node
    property else_label : String? = nil
    property? has_else : Bool = false
    # `skinparam ConditionEndStyle hline` (S17): the end is a line, not a
    # diamond.
    property? hline : Bool = false

    def fill : String?
      branches.first?.try(&.fill)
    end

    def bodies : Array(Array(Node))
      branches.map(&.body) + [else_body]
    end
  end

  # `switch (c) <<#c>>` … `case (label)` … `endswitch` (S13): its
  # condition, the colour `<<#c>>` gives both hexagons, and each case's
  # label and body.
  class Switch < Node
    getter cond : String
    property fill : String? = nil
    getter cases = [] of {String, Array(Node)}

    def initialize(line_number, @cond)
      super(line_number)
    end

    def bodies : Array(Array(Node))
      cases.map(&.[1])
    end
  end

  # `fork` … `fork again` … `end fork {label}` or `end merge` (S15): its
  # branches, how it ends and the label `end fork` gives its bar.
  class Fork < Node
    getter branches = [[] of Node]
    property? merge = false
    property label : String? = nil

    def bodies : Array(Array(Node))
      branches
    end
  end

  # `partition #c "N" <<s>> {` … `}` (S18): its title, the colour that
  # fills its frame, and its body.
  class Partition < Node
    getter title : String
    getter fill : String?
    getter body = [] of Node
    # The note written before its first instruction (S21).
    property note : Note? = nil

    def initialize(line_number, @title, @fill)
      super(line_number)
    end

    def bodies : Array(Array(Node))
      [body]
    end
  end

  class Graph
    getter nodes : Array(Node)
    getter diagram : Diagram
    # The preprocessor's warnings, then the lines' in source order, each
    # once (S14; `Diagram#warnings`).
    getter warnings : Array(Array(String))

    def initialize(@nodes, @diagram, @warnings = [] of Array(String))
    end
  end
end
