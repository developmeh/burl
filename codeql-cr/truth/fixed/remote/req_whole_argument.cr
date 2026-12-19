require "http/server"

# Answers a request by reading aloud the text it gives.
module ReadAloud
  def self.handle(req : HTTP::Request, res : HTTP::Server::Response) : Nil
    text = req.query_params["text"]? || "nothing"
    Process.run("espeak", ["--", text])
    res.print "read"
  end
end
