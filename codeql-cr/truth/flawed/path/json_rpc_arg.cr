require "json"

# Answers JSON-RPC requests, one per line, with the file each one names.
class LineServer
  def initialize(@input : IO, @output : IO, @root : String)
  end

  def run : Nil
    while line = @input.gets
      message = JSON.parse(line)
      name = message["params"]["name"].as_s
      @output.puts File.read(File.join(@root, name))
    end
  end
end
