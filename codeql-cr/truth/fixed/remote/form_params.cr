require "http/server"

# Tags the file a form names with the label it gives.
class FileTag
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    label = context.request.form_params["label"]? || ""
    tagged = Process.run("tag-file", ["--label=#{label}", "inbox.txt"]).success?
    context.response.print(tagged ? "tagged" : "failed")
  end
end
