require "http/server"

# Answers a request by speaking the name it gives.
module Speaker
  def self.handle(req : HTTP::Request, res : HTTP::Server::Response) : Nil
    name = req.query_params["name"]? || "nobody"
    Process.run("espeak", ["hello #{name}"])
    res.print "spoken"
  end
end
