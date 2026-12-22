# Text burl did not write -- a file's name, a line of a note -- made ready
# for the command line to print. A terminal acts on a control character
# instead of showing it, so each is printed as its escape, `\e` or `\r`.
module Burl::TerminalText
  # `text` for the middle of one line of output.
  def self.line(text : String) : String
    text.gsub { |char| char.control? ? char.to_s.inspect_unquoted : char }
  end

  # `text` with its own line breaks and tabs kept, for a message.
  def self.message(text : String) : String
    text.gsub { |char| char.control? && !char.in?('\n', '\t') ? char.to_s.inspect_unquoted : char }
  end
end
