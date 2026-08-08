# Spike: does ElectricSQL's actual shipped pglite.wasm instantiate at all
# outside its own JS runtime, hosted via wasmer-crystal instead?
#
# This does NOT run Postgres. wasm_instance_new only checks that every
# import exists with a matching *type* — it never calls anything, so every
# import here is a zero-value/no-op stub. Getting past instantiation proves
# the WASM module itself, wasmer-crystal, and the nix packaging are all
# sound; it says nothing about whether the memory layout (heap_base,
# stack_pointer, __table_base — all stubbed at 0 below, which is wrong for
# real execution) or any of the ~60 real syscalls behind the stubs would
# actually work if called. See docs/adr/0009-wasm-embedded-postgres.md.
require "wasmer"

module Wasmer
  class Table
    # wasmer-crystal has no public host-side Table constructor (Memory and
    # Global both do) — reopening to add one via the raw C binding. Null
    # funcref for every slot, same as a freshly allocated indirect function
    # table would start with.
    def self.new(store : Store, type : TableType) : Table
      ptr = LibWasmer.wasm_table_new(store, type, Pointer(Void).null.as(LibWasmer::WasmRefT))
      raise WasmerError.new("wasm_table_new failed") if ptr.null?
      new(ptr)
    end
  end
end

wasm_path = ENV["PGLITE_WASM_PATH"]? || "pglite.wasm"

engine = Wasmer::Engine.new
store = Wasmer::Store.new(engine)

wasm_bytes = File.read(wasm_path)
puts "#{wasm_path}: #{wasm_bytes.bytesize} bytes"

mod = Wasmer::Module.new(store, wasm_bytes)
puts "compiled OK"

imports = Wasmer::ImportObject.new
by_kind = Hash(String, Int32).new(0)

mod.imports.each do |imp|
  ns = imp.mod_name
  name = imp.name
  extern_type = imp.type

  extern = case extern_type.kind
           when .func?
             by_kind["func"] += 1
             ft = extern_type.to_functiontype.not_nil!
             results = ft.results
             Wasmer::Function.new(store, ft) do |_args|
               results.map { |r| Wasmer::Value.new(0, r.kind) }
             end.as(Wasmer::WithExtern)
           when .global?
             by_kind["global"] += 1
             gt = extern_type.to_globaltype.not_nil!
             zero = Wasmer::Value.new(0, gt.value_type.kind)
             Wasmer::Global.new(store, gt, zero).as(Wasmer::WithExtern)
           when .table?
             by_kind["table"] += 1
             tt = extern_type.to_tabletype.not_nil!
             Wasmer::Table.new(store, tt).as(Wasmer::WithExtern)
           when .memory?
             by_kind["memory"] += 1
             mt = extern_type.to_memorytype.not_nil!
             Wasmer::Memory.new(store, mt).as(Wasmer::WithExtern)
           else
             raise "unhandled extern kind: #{extern_type.kind}"
           end

  imports.register(ns, {name => extern})
end

puts "stubbed imports: #{by_kind}"

instance = Wasmer::Instance.new(mod, imports)
puts "INSTANTIATION SUCCEEDED"
