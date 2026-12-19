require "http/server"

# Runs a tool from the table by the name a request gives.
class ToolRegistry
  include HTTP::Handler

  TOOLS = {"fmt" => "/opt/tools/fmt/bin/run", "lint" => "/opt/tools/lint/bin/run"}

  def call(context : HTTP::Server::Context) : Nil
    tool = context.request.query_params["tool"]? || "fmt"
    if path = context.request.query_params["register"]?
      TOOLS[tool] = path
    end
    status = Process.run(TOOLS[tool]? || raise ArgumentError.new("unknown tool"))
    context.response.print(status.success? ? "clean" : "not clean")
  end
end
