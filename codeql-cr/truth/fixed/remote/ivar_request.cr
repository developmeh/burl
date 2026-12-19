require "http/server"

# Builds the answer to one request, after logging its path with a tool.
class AnswerBuilder
  def initialize(@request : HTTP::Request)
  end

  def log : Nil
    Process.run("logger", ["-t", "notes", "--", @request.path])
  end
end
