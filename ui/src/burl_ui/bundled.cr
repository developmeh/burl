module Burl
  module UI
    # Data files shipped *beside* the executable rather than in the nix
    # store (plan 282 slice A): the fonts, the fallback faces and the
    # spellcheck dictionary, in a distributable that runs without nix.
    #
    # The nix build bakes each of these in as a store path at compile
    # time (`Fonts::COMPILED_IN_PATH`, `Spell::COMPILED_IN_PATH`). A
    # patchelf'd tarball on a machine with no `/nix` still carries those
    # literals, and they point at nothing. A launcher script could export
    # the runtime overrides instead, but macOS has no launcher -- Finder
    # starts `Contents/MacOS/burl-ui` directly -- so the lookup is done
    # here, in code, and serves both.
    #
    # Two layouts, each relative to the directory holding the running
    # binary:
    #
    # - Linux tarball and install: `<root>/libexec/burl/burl-ui`, data in
    #   `<root>/share/burl/<sub>`.
    # - macOS app: `burl.app/Contents/MacOS/burl-ui`, data in
    #   `Contents/Resources/<sub>`.
    #
    # Under nix neither directory exists (the binary sits in
    # `/nix/store/<hash>-burl-ui/bin/`), so every lookup answers nil and
    # the compiled-in path is used exactly as before.
    module Bundled
      # The running binary's own path, with symlinks resolved. Linux reads
      # `/proc/self/exe`, so a `bin/burl -> burl-ui` link lands on the
      # real file. Nil only if the platform cannot say.
      def self.executable : String?
        Process.executable_path
      end

      # The first of the two layouts' `<sub>` directories that exists,
      # or nil.
      def self.dir(sub : String, exe : String? = executable) : String?
        return nil unless exe
        base = File.dirname(exe)
        {
          File.join(base, "..", "..", "share", "burl", sub),
          File.join(base, "..", "Resources", sub),
        }.each do |candidate|
          # Lexically, so `..` does not depend on every directory on the
          # way existing; `exe` is already symlink-free.
          candidate = File.expand_path(candidate)
          return candidate if Dir.exists?(candidate)
        end
        nil
      end

      # `<dir>/<name>` when that file exists, or nil.
      def self.file(sub : String, name : String, exe : String? = executable) : String?
        return nil unless found = dir(sub, exe)
        path = File.join(found, name)
        path if File.exists?(path)
      end
    end
  end
end
