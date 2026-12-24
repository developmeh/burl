module Burl
  module MCP
    # `--attach-root DIR`, which no tool asks about any more:
    # `burl_attachment_add` takes a file from any folder (Paul, 2026-12-21),
    # and so do `burl_merge_report` and `burl_database_create` (Paul,
    # 2026-12-24). The flag is still taken, so a client configured with it
    # starts as before.
    module PathRoots
      FLAG = "--attach-root"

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

      # `path` with every link and `..` followed, or nil when nothing is
      # there or a folder on the way cannot be entered.
      def self.resolve(path : String) : String?
        File.realpath(path)
      rescue File::Error
        nil
      end
    end
  end
end
