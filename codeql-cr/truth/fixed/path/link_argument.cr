require "uri"

# Opens the note a link on the command line names, from the notes folder.
notes = File.join(ENV["HOME"]? || "/tmp", "notes")
link = URI.parse(ARGV[0]? || "notes://open/index.md")
note = link.path.lchop("/")
puts File.read(File.join(notes, note)) if note.matches?(/\A[A-Za-z0-9_-]+\.md\z/)
