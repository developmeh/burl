# Hosting ElectricSQL's shipped PGlite WASM modules from Crystal, via
# wasmer-crystal instead of their own JS runtime.
# See docs/adr/0009-wasm-embedded-postgres.md and HANDOFF.md's B track.
#
# Two things this binary does, in order, each reporting what it proved:
#
#   startup   Instantiate pglite.wasm with real relocation globals derived
#             from its own dylink.0 section, apply data relocations, run the
#             C constructors, and check the memory layout held (B1 — done).
#
#   initdb    Mount the pinned pglite.data installation into an in-memory
#             VFS, then run initdb.wasm's main() against it with the syscall
#             layer wired up, and report how far it got (B2/B3 — in
#             progress). This is the milestone ADR-0009 says de-risks the
#             whole storage decision.
require "wasmer"
require "./instance"
require "./initdb"
require "./side_module"
require "./dylink"
require "./fs_image"
require "./burl_file"
require "./paths"
require "./vfs"

module PGliteEmbed
  extend self

  def wasm_path(variable : String, fallback : String) : String
    ENV[variable]? || fallback
  end

  def load(path : String) : Bytes
    File.read(path).to_slice
  end

  def rule(title : String) : Nil
    puts
    puts "── #{title} #{"─" * Math.max(0, 66 - title.size)}"
  end
end

include PGliteEmbed

pglite_path = wasm_path("PGLITE_WASM_PATH", "pglite.wasm")
initdb_path = wasm_path("INITDB_WASM_PATH", "initdb.wasm")
data_path = wasm_path("PGLITE_DATA_PATH", "pglite.data")
manifest_path = wasm_path("PGLITE_FS_MANIFEST_PATH", "pglite-fs-manifest.tsv")

failures = [] of String
engine = Wasmer::Engine.new
store = Wasmer::Store.new(engine)

# --------------------------------------------------------------- startup

rule "pglite.wasm startup (B1)"

pglite_bytes = load(pglite_path)
puts "#{pglite_path}: #{pglite_bytes.bytesize} bytes"

pglite_dylink = PGlite::Dylink.parse(pglite_bytes)
puts "dylink.0: mem_size=#{pglite_dylink.mem_size} mem_p2align=#{pglite_dylink.mem_p2align} " \
     "table_size=#{pglite_dylink.table_size} table_p2align=#{pglite_dylink.table_p2align}"

pglite_layout = PGlite::Layout.new(
  pglite_dylink,
  expect_stack_high: PGlite::Layout::PGLITE_STACK_HIGH)
puts "layout:   #{pglite_layout}"

vfs = PGlite::VFS.new(Time.utc.to_unix)
trace = ENV["PGLITE_TRACE"]? ? STDOUT : nil
pglite = PGlite::Instance.new(store, pglite_bytes, vfs, pglite_layout, name: pglite_path, log: trace)
puts "instantiated: #{pglite.stub_count} imported functions bound"

memory = pglite.machine.bytes

# The Data segment is emitted at `global.get __memory_base`, so static data
# must start exactly at memory_base and the bytes below it stay untouched.
unless memory[0, pglite_layout.memory_base].all?(&.zero?)
  failures << "bytes below memory_base are not zero — static data landed too low"
end
static = memory[pglite_layout.memory_base, pglite_dylink.mem_size]
if static.all?(&.zero?)
  failures << "static data region is all zero — the Data segment did not land at memory_base"
end
puts "static data at #{pglite_layout.memory_base}: #{static[0, 8].map { |b| "%02x" % b }.join(" ")} ..."

# The Start section computes Postgres' own global addresses as
# `__memory_base + constant`. If __memory_base reached the module intact,
# every one of these lands inside the static data region.
{"TopMemoryContext", "CurrentMemoryContext", "error_context_stack"}.each do |name|
  global = pglite.instance.exports.global(name)
  unless global
    failures << "expected exported global #{name} is missing"
    next
  end
  address = global.value.to_i64
  in_range = address >= pglite_layout.memory_base && address < pglite_layout.data_end
  puts "global #{name} = #{address} #{in_range ? "(in static data)" : "(OUT OF RANGE)"}"
  unless in_range
    failures << "#{name} = #{address}, outside static data [#{pglite_layout.memory_base}, #{pglite_layout.data_end})"
  end
end

begin
  pglite.start
  puts "data relocations + C constructors: OK"
rescue error
  failures << "pglite.wasm startup failed: #{error.message}"
end

pointer = pglite.stack_pointer.value.to_i64
unless pointer == pglite_layout.stack_pointer
  failures << "__stack_pointer ended at #{pointer}, expected #{pglite_layout.stack_pointer}"
end

puts "imports reached during startup that are not implemented:"
pglite.report_gaps(STDOUT)

# ---------------------------------------------------------------- initdb

rule "filesystem (B2)"

image = load(data_path)
manifest = PGlite::FsImage.parse_manifest(File.read(manifest_path))
mounted = PGlite::FsImage.mount(vfs, image, manifest)
PGlite::FsImage.prepare_runtime_dirs(vfs)
PGlite::FsImage.mount_devices(vfs)
PGlite::FsImage.attach_standard_streams(vfs)
vfs.cwd = PGlite::Paths::ROOT

# Postgres loads WASM side modules — `dict_snowball` during initdb's own setup
# SQL, before any database exists. The linker is attached here rather than
# inside Instance so that `instance.cr` need not know about it.
pglite.syscalls.linker = PGlite::DynamicLinker.new(store, pglite, vfs, log: trace || STDOUT)
puts "mounted #{mounted} files from #{data_path} (#{image.size} bytes)"
puts "install: #{vfs.readdir(PGlite::Paths::ROOT).sort.join(", ")}"

rule "initdb.wasm (B3 — expected to be incomplete)"

initdb_bytes = load(initdb_path)
initdb_dylink = PGlite::Dylink.parse(initdb_bytes)
puts "#{initdb_path}: #{initdb_bytes.bytesize} bytes"
puts "dylink.0: mem_size=#{initdb_dylink.mem_size} table_size=#{initdb_dylink.table_size}"

# No cross-check value for initdb.wasm: PGlite instantiates it from a
# different JS chunk with its own Emscripten settings, and its stack size has
# not been read out of that chunk. The derivation is the same either way.
initdb_layout = PGlite::Layout.new(initdb_dylink)
puts "layout:   #{initdb_layout}"

initdb = PGlite::Instance.new(store, initdb_bytes, vfs, initdb_layout,
  name: initdb_path, program: PGlite::Paths::INITDB, log: trace)

begin
  initdb.start
  puts "data relocations + C constructors: OK"

  runner = PGlite::Initdb.new(store, initdb, pglite, vfs, log: STDOUT)
  status = runner.run
  puts "initdb exited #{status}"

  # PG_VERSION alone is not success: initdb writes the directory skeleton
  # before it bootstraps anything. pg_control is written by the bootstrap
  # itself, so it is the honest test that a real catalog exists.
  control = "#{PGlite::Paths::DATA}/global/pg_control"
  if status == 0 && vfs.exists?(control)
    version = String.new(vfs.read_file("#{PGlite::Paths::DATA}/PG_VERSION")).strip
    entries = 0
    vfs.walk_tree(PGlite::Paths::DATA) { |_, _| entries += 1 }
    puts "INITDB SUCCEEDED: PG_VERSION=#{version}, #{entries} entries, " \
         "pg_control #{vfs.read_file(control).size} bytes"

    archive = IO::Memory.new
    PGlite::BurlFile.save(vfs, archive)
    puts "saved a .burl file: #{archive.size} bytes"

    reloaded = PGlite::VFS.new(Time.utc.to_unix)
    archive.rewind
    meta = PGlite::BurlFile.load(reloaded, archive)
    puts "reloaded it: pg_version=#{meta.pg_version}, " \
         "pg_control matches=#{reloaded.read_file(control) == vfs.read_file(control)}"
  else
    puts "initdb did not produce a bootstrapped data directory (no global/pg_control)"
  end
rescue error
  puts "initdb.wasm stopped: #{error.class}: #{error.message}"
end

puts "imports initdb reached that are not implemented:"
initdb.report_gaps(STDOUT)

# ---------------------------------------------------------------- verdict

rule "verdict"

if failures.empty?
  puts "STARTUP VERIFIED: layout, relocation globals, data relocations and C constructors"
else
  puts "STARTUP VERIFICATION FAILED:"
  failures.each { |failure| puts "  - #{failure}" }
end

exit(failures.empty? ? 0 : 1)
