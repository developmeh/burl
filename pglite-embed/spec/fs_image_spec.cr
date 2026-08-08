require "./spec_helper"

include PGlite

private def tiny_manifest : Array(FsImage::ManifestEntry)
  FsImage.parse_manifest(<<-TSV)
    # a comment, as the generated file carries
    /pglite/bin/initdb\t0\t4
    /pglite/share/postgresql/postgres.bki\t4\t10
    TSV
end

describe PGlite::FsImage do
  describe "parse_manifest" do
    it "reads path, start and end, ignoring comments" do
      entries = tiny_manifest
      entries.size.should eq(2)
      entries[0].path.should eq("/pglite/bin/initdb")
      entries[0].size.should eq(4)
      entries[1].size.should eq(6)
    end

    it "rejects a malformed line rather than mounting a truncated install" do
      expect_raises(FsImage::Error, /malformed/) do
        FsImage.parse_manifest("/pglite/bin/initdb\t0\n")
      end
    end

    it "rejects an empty manifest" do
      expect_raises(FsImage::Error, /empty/) { FsImage.parse_manifest("# nothing\n") }
    end
  end

  describe "mount" do
    it "places each file at its manifest offset" do
      fs = new_vfs
      FsImage.mount(fs, "STUBHEADER".to_slice, tiny_manifest).should eq(2)
      String.new(fs.read_file("/pglite/bin/initdb")).should eq("STUB")
      String.new(fs.read_file("/pglite/share/postgresql/postgres.bki")).should eq("HEADER")
    end

    it "marks the bin/ stubs executable, which initdb checks for" do
      fs = new_vfs
      FsImage.mount(fs, "STUBHEADER".to_slice, tiny_manifest)
      (fs.lookup("/pglite/bin/initdb").mode & 0o777).should eq(0o755)
      (fs.lookup("/pglite/share/postgresql/postgres.bki").mode & 0o777).should eq(0o644)
    end

    it "refuses an image whose size disagrees with its manifest" do
      expect_raises(FsImage::Error, /out of step/) do
        FsImage.mount(new_vfs, "TOOSHORT".to_slice, tiny_manifest)
      end
    end
  end

  describe "prepare_runtime_dirs" do
    it "creates the data directory private to its owner" do
      fs = new_vfs
      FsImage.prepare_runtime_dirs(fs)
      (fs.lookup(Paths::DATA).mode & 0o777).should eq(0o700)
      fs.lookup("/tmp").dir?.should be_true
      fs.lookup("/dev/shm/tmp").dir?.should be_true
    end
  end

  # The one spec that touches the real 6 MB artifact. Skipped rather than
  # failed when the path isn't set, so `crystal spec` still works in a plain
  # checkout; the nix-built spec runner always sets it.
  describe "the real pglite.data" do
    data_path = ENV["PGLITE_DATA_PATH"]?
    manifest_path = ENV["PGLITE_FS_MANIFEST_PATH"]?

    pending "mounts ElectricSQL's shipped installation" unless data_path && manifest_path

    if data_path && manifest_path
      it "mounts ElectricSQL's shipped installation" do
        fs = new_vfs
        image = File.read(data_path).to_slice
        manifest = FsImage.parse_manifest(File.read(manifest_path))
        count = FsImage.mount(fs, image, manifest)
        count.should eq(699)

        # The pieces initdb and postgres actually look for.
        fs.exists?("/pglite/bin/initdb").should be_true
        fs.exists?("/pglite/share/postgresql/postgres.bki").should be_true
        fs.exists?("/pglite/share/postgresql/extension/plpgsql--1.0.sql").should be_true
        fs.exists?("/home/postgres/.pgpass").should be_true

        # postgres.bki is what initdb reads to build the catalog; if the
        # offsets were wrong this is where it would show up first.
        bki = fs.read_file("/pglite/share/postgresql/postgres.bki")
        String.new(bki[0, 40]).should contain("create")
      end

      it "confirms C0: core large objects yes, contrib no" do
        fs = new_vfs
        image = File.read(data_path).to_slice
        FsImage.mount(fs, image, FsImage.parse_manifest(File.read(manifest_path)))
        extensions = fs.readdir("/pglite/share/postgresql/extension").sort
        # plpgsql and its control file, and nothing else — every contrib
        # module (`lo` included) ships as a separate side-module bundle burl
        # cannot load. backend/db/schema.sql depends on this staying true.
        extensions.should eq(["plpgsql--1.0.sql", "plpgsql.control"])
      end
    end
  end
end
