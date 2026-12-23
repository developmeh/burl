module Burl
  module MCP
    # `--recipes` (note 2872, Paul, 2026-12-23): without it burl-mcp offers
    # and says exactly what it did before the flag existed.
    module RecipeFlag
      NAME = "--recipes"

      # Whether `args` hold the flag, and the rest of them.
      def self.split(args : Array(String)) : {Bool, Array(String)}
        {args.includes?(NAME), args.reject(NAME)}
      end
    end

    # The arguments a newer build is given when it takes a session over.
    # The path comes first, so a build that knows no `--recipes` ignores it.
    def self.exec_args(path : String, as_name : String?, attach_roots : Array(String),
                       recipes : Bool) : Array(String)
      args = [File.expand_path(path)]
      as_name.try { |name| args.concat(["--as", name]) }
      attach_roots.each { |root| args.concat(["--attach-root", File.expand_path(root)]) }
      args << RecipeFlag::NAME if recipes
      args
    end
  end
end
