require "./spec_helper"

private BURL_LIKE = <<-YAML
  version: 1
  roots:
    - name: backend
      dir: backend
      toolchain: [nix, develop, "{project}", -c]
    - name: ui
      dir: ui
      toolchain: [nix, develop, "{project}#ui", -c]
      link_flags: [-lraygui]
      prepare: [sh, -c, "make-help {project}"]
      population:
        from: linked
        exclude: ["src/burl_ui/app*.cr"]
  macro_flags:
    set: [linux]
    unset: [darwin]
  runner_paths: [mutation/]
  refuse_cache_dirs: ["~/.cache/burl-crystal/*"]
  survivors_header: "# burl mutation survivors -- #532"
  coverage:
    map_command: [nix, build, "{project}#muta-cr-coverage-map", --print-out-paths]
  YAML

private def parse(yaml : String) : Muta::Project
  Muta::Project.parse(yaml, "/p")
end

describe Muta::Project do
  describe ".parse" do
    it "reads every root and project setting" do
      p = parse(BURL_LIKE)
      p.dir.should eq("/p")
      p.roots.map(&.name).should eq(["backend", "ui"])

      backend = p.root("backend")
      backend.root.should eq("/p/backend")
      backend.src_path.should eq("/p/backend/src")
      backend.spec_path.should eq("/p/backend/spec")
      backend.spec_pattern.should eq("*_spec.cr")
      backend.link_flags.should be_empty
      backend.prepare.should be_empty
      backend.population.from.linked?.should be_true

      ui = p.root("ui")
      ui.toolchain.should eq(["nix", "develop", "/p#ui", "-c"])
      ui.command(["crystal", "build"]).should eq(["nix", "develop", "/p#ui", "-c", "crystal", "build"])
      ui.link_flags.should eq(["-lraygui"])
      ui.prepare.should eq(["sh", "-c", "make-help /p"])
      ui.population.keeps?("src/burl_ui/app_actions.cr").should be_false
      ui.population.keeps?("src/burl_ui/reflow.cr").should be_true

      p.macro_flags_set.should eq(["linux"])
      p.macro_flags_unset.should eq(["darwin"])
      p.runner_paths.should eq(["mutation/"])
      p.refuse_cache_dirs.should eq([File.join(Path.home.to_s, ".cache/burl-crystal/*")])
      p.survivors_header.should eq("# burl mutation survivors -- #532")
      p.map_command.should eq(["nix", "build", "/p#muta-cr-coverage-map", "--print-out-paths"])
    end

    it "refuses a misspelled key rather than leaving its setting at the default" do
      expect_raises(Muta::ConfigError, /roots\[0\]: unknown key "link_flag"/) do
        parse("version: 1\nroots:\n  - {name: a, dir: a, link_flag: [-lx]}\n")
      end
      expect_raises(Muta::ConfigError, /unknown key "root"/) do
        parse("version: 1\nroot:\n  - {name: a, dir: a}\n")
      end
    end

    it "reads `affine: false`, and refuses anything but true or false" do
      p = parse("version: 1\nroots:\n  - {name: a, dir: a}\n  - {name: b, dir: b, affine: false}\n")
      p.root("a").affine?.should be_true
      p.root("b").affine?.should be_false
      expect_raises(Muta::ConfigError, /roots\[0\]\.affine: must be true or false/) do
        parse("version: 1\nroots:\n  - {name: a, dir: a, affine: named}\n")
      end
    end

    it "refuses a config with no version, no roots, or two roots alike" do
      expect_raises(Muta::ConfigError, /`version: 1` is required/) { parse("roots:\n  - {name: a, dir: a}\n") }
      expect_raises(Muta::ConfigError, /`roots` must be a list/) { parse("version: 1\nroots: []\n") }
      expect_raises(Muta::ConfigError, /two roots are named "a"/) do
        parse("version: 1\nroots:\n  - {name: a, dir: a}\n  - {name: a, dir: b}\n")
      end
      expect_raises(Muta::ConfigError, /share the directory "a"/) do
        parse("version: 1\nroots:\n  - {name: a, dir: a}\n  - {name: b, dir: a/}\n")
      end
    end

    it "refuses a root outside the project and a flag both set and unset" do
      expect_raises(Muta::ConfigError, /must be inside the project/) do
        parse("version: 1\nroots:\n  - {name: a, dir: ../a}\n")
      end
      expect_raises(Muta::ConfigError, /"darwin" is both set and unset/) do
        parse("version: 1\nroots:\n  - {name: a, dir: a}\nmacro_flags: {set: [darwin], unset: [darwin]}\n")
      end
    end

    it "refuses globs without `from: globs`, and `from: globs` without globs" do
      expect_raises(Muta::ConfigError, /`globs` is read only with `from: globs`/) do
        parse("version: 1\nroots:\n  - {name: a, dir: a, population: {globs: [src/x.cr]}}\n")
      end
      expect_raises(Muta::ConfigError, /`from: globs` needs `globs`/) do
        parse("version: 1\nroots:\n  - {name: a, dir: a, population: {from: globs}}\n")
      end
    end
  end

  describe "#root_for" do
    it "picks a file's root by the config, not by a path prefix with a fallback" do
      p = parse(BURL_LIKE)
      root, rel = p.root_for("/p/ui/src/burl_ui/reflow.cr")
      root.name.should eq("ui")
      rel.should eq("ui/src/burl_ui/reflow.cr")

      root, rel = p.root_for("backend/src/burl/notes.cr", from: "/p")
      root.name.should eq("backend")
      rel.should eq("backend/src/burl/notes.cr")
    end

    it "refuses a file under no root, where a two-way prefix test would have said ui" do
      p = parse(BURL_LIKE)
      expect_raises(Muta::ConfigError, /todotxt\/src\/x\.cr is under no root \(roots: backend, ui\)/) do
        p.root_for("/p/todotxt/src/x.cr")
      end
    end

    it "refuses a file outside the root's source directory, and outside the project" do
      p = parse(BURL_LIKE)
      expect_raises(Muta::ConfigError, /not under backend's source directory \(backend\/src\)/) do
        p.root_for("/p/backend/spec/notes_spec.cr")
      end
      expect_raises(Muta::ConfigError, /is outside the project/) do
        p.root_for("/elsewhere/backend/src/x.cr")
      end
    end

    it "takes the deepest root when one root's directory holds another's" do
      p = parse("version: 1\nroots:\n  - {name: top, dir: .}\n  - {name: inner, dir: lib/inner}\n")
      p.root_for("/p/lib/inner/src/a.cr")[0].name.should eq("inner")
      p.root_for("/p/src/a.cr")[0].name.should eq("top")
    end
  end

  describe ".find_config" do
    it "finds the nearest muta-cr.yml above a directory" do
      SpecSupport.with_fixture("calc") do |root|
        File.write(File.join(root, "muta-cr.yml"), "version: 1\n")
        Muta::Project.find_config(File.join(root, "src")).should eq(File.join(root, "muta-cr.yml"))
      end
    end
  end
end
