require "http/server"

# Says whether the host a request names answers a ping.
class HostPing
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    host = context.request.query_params["host"]? || "localhost"
    output = Process.run("ping", ["-c", "1", "--", host], output: Process::Redirect::Pipe) { |process| process.output.gets_to_end }
    context.response.print output
  end
end
