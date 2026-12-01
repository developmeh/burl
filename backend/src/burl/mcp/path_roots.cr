module Burl
  module MCP
    # The directories a path named by a tool call must lie under.
    #
    # A model calls `burl_attachment_add`, `burl_merge_report` and
    # `burl_database_create` with a path of its own choosing, and it acts
    # on text anyone with write access to a notebook can put there. Without
    # a rule, one of those tools reads (or creates) a file anywhere the
    # server's user can, and an attachment then travels with the notebook.
    # The rule: a path is accepted only when its resolved location lies
    # under the notebook's own directory or under a directory given with
    # `--attach-root DIR` when burl-mcp started.
    #
    # Resolution is by `File.realpath`, so `..` and symlinks are followed
    # before the comparison and cannot carry a path past a root.
    class PathRoots
      FLAG = "--attach-root"

      getter roots : Array(String)

      # `notebook_path`'s directory is always a root; `extra` adds more.
      # A root that does not exist is dropped: it can contain nothing.
      def initialize(notebook_path : String, extra : Array(String) = [] of String)
        dirs = [File.dirname(File.expand_path(notebook_path))] + extra
        @roots = dirs.compact_map { |dir| real(dir) }.tap(&.uniq!)
      end

      # `--attach-root DIR` (repeatable) taken out of `argv`: the
      # directories, and what is left. Nil when the flag has no value.
      def self.split(argv : Array(String)) : {Array(String), Array(String)}?
        roots = [] of String
        rest = [] of String
        i = 0
        while i < argv.size
          if argv[i] == FLAG
            value = argv[i + 1]?
            return nil if value.nil? || value.empty?
            roots << value
            i += 2
          else
            rest << argv[i]
            i += 1
          end
        end
        {roots, rest}
      end

      # The resolved path of an existing file when it lies under a root,
      # else nil. The caller reads the returned path, so what is read is
      # what was checked and not what was named.
      def resolve_existing(path : String) : String?
        resolved = real(path) || return nil
        within?(resolved) ? resolved : nil
      end

      # For a file that does not exist yet: the directory is resolved and
      # must lie under a root, and the name must not be a symlink (a
      # dangling one would be written through).
      def resolve_new(path : String) : String?
        return nil if File.symlink?(path)
        dir = real(File.dirname(path)) || return nil
        return nil unless within?(dir)
        File.join(dir, File.basename(path))
      end

      def within?(resolved : String) : Bool
        @roots.any? { |root| resolved == root || resolved.starts_with?(root.chomp('/') + "/") }
      end

      # One sentence naming the roots, for a refusal.
      def refusal(path : String) : String
        "#{path} is outside the places burl-mcp may read or write: " \
        "#{@roots.join(", ")}. Start burl-mcp with #{FLAG} DIR to allow another directory"
      end

      private def real(path : String) : String?
        File.realpath(path)
      rescue File::Error
        nil
      end
    end
  end
end
