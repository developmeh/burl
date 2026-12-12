require "./refusal"

module Muta
  module Runner
    # The file the per-mutant build compiles: exactly the spec files
    # `crystal spec` compiles, and nothing else.
    #
    # The build that decides STILLBORN is the only thing that compiles the
    # entry, so it must be the file set the spec runs load. An entry of
    # `require "./**"` also took in two non-spec files under burl's
    # `ui/spec`, did not compile, and scored every ui mutant STILLBORN
    # with exit 0 (measured at burl 331716e1).
    module Entry
      NAME = "__mut_entry.cr"

      def self.path(root : Root) : String
        File.join(root.spec_path, NAME)
      end

      # Writes the entry: one `require` per spec file, in byte order so
      # every box writes the same bytes, with hidden paths left out and
      # symlinks followed, as `crystal spec` finds them
      # (`Root#discover_specs`). A root with no spec file is refused: an entry that
      # requires nothing compiles under every mutant.
      def self.write(root : Root) : Int32
        specs = root.discover_specs
        if specs.empty?
          raise Refusal.new("#{root.spec_path} holds no #{root.spec_pattern}, so the build entry " \
                            "requires nothing and every mutant would compile", 8)
        end
        body = specs.map { |rel| %(require "./#{Path[rel].relative_to(root.spec_dir)}"\n) }.join
        File.write(path(root), body)
        specs.size
      end

      def self.remove(root : Root) : Nil
        File.delete?(path(root))
      end
    end
  end
end
