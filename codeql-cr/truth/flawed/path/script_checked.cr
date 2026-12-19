# Prints the note a command line names, from the notes folder, after checking its name.
notes = File.join(ENV["HOME"]? || "/tmp", "notes")
note = ARGV[0]? || "index.md"
raise ArgumentError.new("not a note name") unless note.matches?(/\A[A-Za-z0-9_-]+\.md\z/)
puts File.read(File.join(notes, note))
