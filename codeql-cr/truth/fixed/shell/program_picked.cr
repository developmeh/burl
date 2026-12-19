require "http/server"

# Runs the tool a request names over the project.
class ToolRun
  include HTTP::Handler

  TOOLS = {"fmt" => "/opt/tools/fmt/bin/run", "lint" => "/opt/tools/lint/bin/run"}

  def call(context : HTTP::Server::Context) : Nil
    tool = context.request.query_params["tool"]? || "fmt"
    status = Process.run(TOOLS[tool]? || raise ArgumentError.new("unknown tool"))
    context.response.print(status.success? ? "clean" : "not clean")
  end
end
