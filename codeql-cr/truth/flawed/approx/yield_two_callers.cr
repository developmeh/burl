require "http/server"

# Hands each word of a text to the block.
class Words
  def each_word(text : String, &)
    text.split.each { |word| yield word }
  end
end

# Echoes each word of a request's text, and then each word of a fixed text.
class EchoWords
  include HTTP::Handler

  def initialize(@words : Words)
  end

  def call(context : HTTP::Server::Context) : Nil
    @words.each_word(context.request.query_params["q"]? || "") { |word| system("echo #{word}") }
    @words.each_word("alpha beta") { |word| system("echo #{word}") }
    context.response.print "echoed"
  end
end
