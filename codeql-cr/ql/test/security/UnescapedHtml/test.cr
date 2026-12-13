# Controls for security/UnescapedHtml.ql. Every value marked "row" must be
# a row of UnescapedHtml.expected, and no other value may be.
# `false_positive` is a row that is not a fault, and `missed` holds what
# the query is known not to see.

def flagged(name, note)
  "<p>#{name}</p>"                              # row
  "<a href=\"/n/#{note.id}\">#{note.title}</a>" # row, twice
  # Escaped for a regex, not for HTML.
  "<code>#{Regex.escape(name)}</code>" # row
  # A heredoc: the value on its second line is a row.
  <<-HTML
    <li>#{name}</li>
    HTML
end

def escaped(name, note)
  "<p>#{HTML.escape(name)}</p>"
  "<a href=\"/n/#{escape(note.id)}\">#{escape_html(note.title)}</a>"
end

def not_html(name, count)
  "#{name} has #{count} notes"
  "a < #{count}"
  "<p>#{42}</p>"
  "usage: tool open <path> #{name}"
  "<p>#{NOTES_TITLE}</p>"
end

def false_positive(name)
  # Escaped a line earlier: still a row.
  safe = HTML.escape(name)
  "<p>#{safe}</p>" # row
end

def missed(name, io)
  # Written piece by piece.
  io << "<p>" << name << "</p>"
end
