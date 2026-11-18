require "../../src/burl_ui/settings"
require "../../src/burl_ui/shader_trust"

# The spec binary, run again as a child by an example, with one of these
# variables set, does one thing and exits before any example runs. Each
# example's comment says what its child is for; the `write_text`
# reopenings its child relies on stay in that example's file, because
# they take effect at compile time.
#
# The handlers live here, not in their spec files, because spec_helper
# runs before any spec file's own code, whatever order the files load in.
# `crystal spec` loads them in directory order, which differs between
# machines. With the handlers in their spec files, a child whose file
# loaded late ran other files' code first, and a box build failed
# settings_atomic_spec.cr:65 every time (plan 285,
# SETTINGSATOMIC-HANDSHAKE).

# F_GETLK and F_WRLCK, for the LOCK_PROBE handler below and
# svg_refs_open_notebook_spec.cr. They are here so that a run of any one
# spec file compiles this file.
{% if flag?(:darwin) %}
  UI_SPEC_F_GETLK = 7
  UI_SPEC_F_WRLCK = 3
{% else %}
  UI_SPEC_F_GETLK = 5
  UI_SPEC_F_WRLCK = 1
{% end %}

# A handler, or a write_text reopening that stops a child, acts only in a
# child this suite started for that one job. Two things say so. The
# variable BURL_UI_SPEC_PARENT, inherited from the spec process that ran
# this one, names this process's parent; every spec process then sets it
# to its own pid. And BURL_UI_SPEC_MODE, which each example passes to its
# child, names the job. Any other process ignores the per-job variables:
# one left in a shell, or inherited from a shell by an unrelated child,
# would otherwise make a run do a save at that path and skip its
# examples, or answer a probe with the wrong output.
module UISpecChild
  class_property? active = false

  def self.mode?(name : String) : Bool
    active? && ENV["BURL_UI_SPEC_MODE"]? == name
  end
end

inherited_parent = ENV["BURL_UI_SPEC_PARENT"]?
ENV["BURL_UI_SPEC_PARENT"] = Process.pid.to_s
UISpecChild.active = inherited_parent == Process.ppid.to_s

if UISpecChild.mode?("bad") && (bad_path = ENV["BURL_UI_SPEC_SETTINGS_BAD"]?)
  settings = Burl::UI::Settings.load(bad_path)
  settings.increase_font!
  STDOUT.puts settings.save(bad_path)
  STDOUT.flush
  LibC._exit(0)
end

if UISpecChild.mode?("pause") && (pause_path = ENV["BURL_UI_SPEC_SETTINGS_PAUSE"]?)
  settings = Burl::UI::Settings.load(pause_path)
  settings.increase_font!
  STDOUT.puts settings.save(pause_path)
  STDOUT.flush
  LibC._exit(0)
end

if UISpecChild.mode?("half") && (half_path = ENV["BURL_UI_SPEC_SETTINGS_HALF"]?)
  settings = Burl::UI::Settings.load(half_path)
  settings.increase_font!
  settings.save(half_path)
  LibC._exit(0)
end

if UISpecChild.mode?("resid") && (resid_path = ENV["BURL_UI_SPEC_SETTINGS_RESID"]?)
  settings = Burl::UI::Settings.load(resid_path)
  settings.increase_font!
  STDOUT.puts settings.save(resid_path)
  STDOUT.flush
  LibC._exit(0)
end

if UISpecChild.mode?("lock_probe") && (probe_path = ENV["BURL_UI_SPEC_LOCK_PROBE"]?)
  File.open(probe_path) do |file|
    lock = LibC::Flock.new
    lock.l_type = UI_SPEC_F_WRLCK.to_i16
    lock.l_whence = IO::Seek::Set.value.to_i16
    lock.l_start = 0x40000002_i64
    lock.l_len = 510_i64
    LibC._exit(3) unless LibC.fcntl(file.fd, UI_SPEC_F_GETLK, pointerof(lock)).zero?
    STDOUT.print(lock.l_type == 2 ? 0 : lock.l_pid)
    STDOUT.flush
  end
  LibC._exit(0)
end

# shader_trust_merge_spec.cr's second burl (plan 186, TR2): loads the trust
# store, revokes one notebook's record, saves, and says so. It runs while
# the parent holds its own store, loaded before this revoke.
if UISpecChild.mode?("trust_revoke") && (trust_path = ENV["BURL_UI_SPEC_TRUST_PATH"]?)
  store = Burl::UI::ShaderTrust::Store.load(trust_path)
  store.revoke!(ENV["BURL_UI_SPEC_TRUST_KEY"])
  store.save(trust_path)
  STDOUT.puts "revoked"
  STDOUT.flush
  LibC._exit(0)
end
