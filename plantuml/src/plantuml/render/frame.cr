module PlantUML::Render
  # What slice 5 of plan 318 draws around the body: the footbox and
  # `hide footbox`, boxes, the legend and pages.
  #
  # `skinparam footbox hide|show` is read by the parser into
  # `Diagram#footbox?`, the same flag `hide footbox` sets, so the renderer
  # takes the skinparam rather than refusing it by name.
  DiagramChecks.accept_skinparam("footbox")
end
