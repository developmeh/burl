# What a recipe has for each MCP tool (`mcp_parity_spec.cr`).
module MCPParity
  enum How
    Done  # a verb or step does what the tool does
    Part  # one does part of it; `says` is what is missing
    Gap   # none yet; `says` is what one would do
    Never # none is wanted; `says` is why
  end

  record Row, tool : String, how : How, by : Array(String), says : String

  PARTS = 0
  GAPS  = 0

  ROWS = [] of Row
end
