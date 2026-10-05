require "../../src/plantuml/render"
require "./oracle_steps"

# The shard's renderer against the oracle (plan 318, decision F). Only
# `checks.plantuml-oracle` loads this file, through
# `../oracle_features.cr`: it needs the oracle's SVG.
module OracleRender
  # Sources slice 1 draws, each wrapped in `@startuml` / `!pragma teoz
  # true` / `@enduml`. Every direction, line style and column order the
  # slice claims to draw is here once.
  CORPUS = [
    "Alice -> Bob : hello",
    "A -> B",
    "B -> A : back",
    "A <- B : left",
    "A <-- B",
    "A --> B : dotted",
    "participant A\nparticipant B\nparticipant C\nA -> C : skips B",
    "A -> B : one\nB -> C : two\nC -> A : three",
    "participant Zed\nparticipant Amy\nAmy -> Zed : leftward by declaration",
    "Alice -> Bob : a much much longer label here so that the column moves",
    "\"Long Participant Name\" -> X : hi",
    "participant \"Display\" as P\nP -> Q : alias",
    "A -> B : ünïcödé lâbel",
    "participant A\nparticipant B\nparticipant C\nparticipant D\nA -> D : far\nD -> B : mid\nB <- C : x\nC --> A",
  ]

  def self.source(body : String) : String
    "@startuml\n!pragma teoz true\n#{body}\n@enduml"
  end

  def self.lays_out?(source : String) : Bool
    PlantUML::Render::Layout.compute(PlantUML.parse(source))
    true
  rescue PlantUML::Render::Refused
    false
  end

  def self.shard_svg(source : String) : String
    PlantUML::Render::Svg.render(PlantUML::Render::Layout.compute(PlantUML.parse(source)))
  end

  def self.geometry(svg : String, source : String) : OracleGeometry
    OracleGeometry.new(OracleSvg.parse(svg), PlantUML.parse(source))
  end

  # The scenario's geometry Thens, run on `OracleGeometry` over the
  # shard's SVG.
  def self.run_on_shard(sc : Gherkin::Scenario, source : String) : Nil
    g = geometry(shard_svg(source), source)
    ran = 0
    sc.steps.each do |s|
      next unless s.keyword == "Then"
      found = GeometrySteps.matching(s.text)
      next unless found.size == 1
      d, m = found.first
      begin
        d.body.call(g, m)
      rescue e : GeometrySteps::Failure | GeometrySteps::Unrecoverable
        raise OracleSteps::Failure.new("#{s}: #{e.message}")
      end
      ran += 1
    end
    raise OracleSteps::Failure.new("no geometry step ran") if ran == 0
  end

  # Every ref slice 1 draws, off both SVGs, equal to three decimals.
  def self.compare(source : String) : Nil
    oracle = OracleSteps.run("svg", source)
    raise OracleSteps::Failure.new("the oracle exits #{oracle.exit}") unless oracle.exit == 0
    o = geometry(oracle.stdout, source)
    s = geometry(shard_svg(source), source)
    d = PlantUML.parse(source)
    refs = d.participants.flat_map { |p| ["the lifeline", "the head", "the footbox"].map { |k| "#{k} of #{p.id.inspect}" } }
    refs += (1..d.messages.size).map { |n| "message #{n}'s arrow" }
    refs += ["the left edge of the diagram", "the top edge of the diagram"]
    refs.each do |text|
      ref = GeometrySteps.parse_ref(text)
      a, b = o.box!(ref), s.box!(ref)
      next if same?(a, b)
      raise OracleSteps::Failure.new("#{text}: the oracle draws #{show(a)}, the shard #{show(b)}")
    end
    OracleSteps.eq("the canvas", s.size, o.size)
    (1..d.messages.size).each { |n| OracleSteps.eq("message #{n}'s label lines", s.label_lines(n), o.label_lines(n)) }
  end

  private def self.same?(a : GeometrySteps::Box, b : GeometrySteps::Box) : Bool
    [a.x, a.y].zip([b.x, b.y]).all? do |p, q|
      next p.nil? && q.nil? if p.nil? || q.nil?
      (p.lo - q.lo).abs < 0.0005 && (p.hi - q.hi).abs < 0.0005
    end
  end

  private def self.show(b : GeometrySteps::Box) : String
    [b.x, b.y].map { |s| s ? "#{s.lo.round(4)}..#{s.hi.round(4)}" : "-" }.join(" by ")
  end
end
