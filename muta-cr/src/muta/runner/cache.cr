require "./refusal"

module Muta
  module Runner
    # The compiler cache a run uses must be this run's alone.
    #
    # `crystal spec` links its binary to `<cache>/crystal-run-<name>.tmp`,
    # one path per cache directory, so two trees sharing a cache share
    # that binary. A project that compiled its own tree and ran another's
    # binary reported a green suite with exit 0 (burl #541: 3 pairs of 8
    # went wrong, 1 of them silently). A mutant scored against a binary
    # that does not hold it reads as killed.
    module Cache
      # The cache directory, made if absent, or a refusal: when
      # CRYSTAL_CACHE_DIR is unset, is the compiler's default, or is one
      # of the project's `refuse_cache_dirs` (globs).
      def self.require_private(env : Hash(String, String), refuse : Array(String)) : String
        dir = env["CRYSTAL_CACHE_DIR"]? || ""
        if dir.empty?
          raise Refusal.new("CRYSTAL_CACHE_DIR is unset, so this run would share the compiler's " \
                            "default cache with every other crystal on the box", 2)
        end
        home = env["HOME"]? || Path.home.to_s
        default = File.join(env["XDG_CACHE_HOME"]? || File.join(home, ".cache"), "crystal")
        if same?(dir, default)
          raise Refusal.new("CRYSTAL_CACHE_DIR is the compiler's default (#{dir}). A mutation run " \
                            "needs a cache no other process uses", 2)
        end
        if pattern = refuse.find { |p| File.match?(p, File.expand_path(dir)) }
          raise Refusal.new("CRYSTAL_CACHE_DIR (#{dir}) is one the project's config refuses (#{pattern}): " \
                            "something else compiles there, and would share this run's spec binary", 2)
        end
        Dir.mkdir_p(dir)
        File.expand_path(dir)
      rescue ex : File::Error
        raise Refusal.new("cannot make the compiler cache #{dir}: #{ex.message}", 2)
      end

      private def self.same?(a : String, b : String) : Bool
        File.expand_path(a).chomp("/") == File.expand_path(b).chomp("/")
      end
    end
  end
end
