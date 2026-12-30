require "../project"

module Muta
  module Runner
    # The spec file named after a source file: the one a mutant's first,
    # cheap run uses. Its value is only in ordering. A mutant its affine
    # file does not kill still runs the whole suite, so the denominator
    # is untouched and only killed mutants get cheaper.
    module Affine
      # `src/a/b/client.cr` is `client_spec.cr` anywhere under the root's
      # spec directory, and failing that the spec named for each
      # directory above it, innermost first (`b_spec.cr`, then
      # `a_spec.cr`). Relative to the root, or nil. Burl's `serve/` and
      # `mcp/` keep one spec file for a directory of sources, and without
      # the directory rule 870 of its 4,523 mutants had no affine file
      # (2026-09-14).
      #
      # Always nil for a root whose config says `affine: false`.
      def self.for(root : Root, rel : String) : String?
        return nil unless root.affine?
        names = [File.basename(rel, ".cr")]
        dir = File.dirname(rel)
        while dir != "." && dir != "/" && !dir.empty?
          names << File.basename(dir)
          dir = File.dirname(dir)
        end
        suffix = root.spec_pattern.lchop("*")
        specs = Dir.glob(File.join(root.spec_path, "**", "*#{suffix}"))
          .select { |f| File.file?(f) }
          .map { |f| Path[f].relative_to(root.root).to_s }
          .sort!
        names.each do |name|
          if hit = specs.find { |s| File.basename(s) == name + suffix }
            return hit
          end
        end
        nil
      end
    end
  end
end
