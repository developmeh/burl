module Pingnote
  # Notes are plain files in one directory.
  class Files
    def initialize(dir : String)
      @dir = File.expand_path(dir)
    end

    # UNSAFE: "../" in the name walks out of the notes directory.
    def read_note(name : String) : String
      File.read(File.join(@dir, name)) # DEMO path found
    end

    # Safe: the joined path is resolved and must stay under the directory.
    def read_checked(name : String) : String
      path = File.expand_path(File.join(@dir, name)) # DEMO path safe
      unless path.starts_with?(@dir + "/")
        raise ArgumentError.new("not in the notes directory: #{name}")
      end
      File.read(path)
    end

    # UNSAFE, and the query misses it: starts_with? is called, but on the
    # name, to hide drafts, not on the joined path.
    def read_visible(name : String) : String
      return "(draft)" if name.starts_with?("_")
      File.read(File.join(@dir, name)) # DEMO path missed
    end
  end
end
