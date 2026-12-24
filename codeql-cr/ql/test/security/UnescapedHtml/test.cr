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

def appended(name, io)
  io << "<p>" << name << "</p>" # row
end

def built(note, mount, count)
  String.build do |html|
    html << "<a href=\"" << mount << "/n\">" # row
    html << note.title                       # row
    html << "</a>\n"
    html << count << '\n' # row
  end
end

def one_at_a_time(name, note)
  String.build do |io|
    io << "<ul>\n"
    io << name # row
    io << "</ul>\n"
  end
end

def pasted_into_a_buffer(name, io)
  io << "<p>"
  io << "plain #{name} text" # row
end

def branches(name, on, io)
  io << "<li" << (on ? " class=\"on\"" : "") << ">"
  io << (on ? name : "none") # row
  io << "</li>"
end

class Page
  def part
    @out << "<div>" << @title << "</div>" # row
  end
end

# A list of HTML pieces is a buffer too.
def listed(parts, name)
  parts << "<li>"
  parts << name # row
end

# Quiet: escaped, literal or constant where appended.
def appended_escaped(name, note, io)
  io << "<h1>" << HTML.escape(name) << "</h1>\n"
  io << escape_html(note.title) << STYLE << '<' << 1
  io << "<p>#{HTML.escape(name)}</p>"
  io << (name.empty? ? "<br>" : "")
end

# Quiet: no tag goes into these, so none is an HTML buffer.
def not_a_page(name, io, list)
  String.build do |kept|
    kept << name << '-' << name.size
  end
  io << "usage: tool <path> " << name
  list << name
  1 << name.size
end

# Quiet: the buffer of another method is another buffer.
def elsewhere(name, io)
  io << name
end

def missed(name, io)
  # Joined with `+`.
  io << "<p>"
  "<p>" + name + "</p>"
  # A helper that appends a value and no tag.
  add(io, name)
end

def add(io, value)
  io << value
end
