require "http/server"

# Says how long the first line of a file is.
module LineSummary
  def self.build(io : IO) : String
    "#{(io.gets || "").size} characters"
  end
end

# Prints the summary of the data file a request names.
class DataSummary
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["file"]? || ""
    File.open(File.join("/srv/data", name)) do |file|
      text = LineSummary.build(file)
      system("logger #{text}")
    end
    context.response.print "logged"
  end
end
