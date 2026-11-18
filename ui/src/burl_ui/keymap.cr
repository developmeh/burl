require "burl-backend/burl/keymap"

module Burl
  module UI
    # The key table lives in the backend (`backend/src/burl/keymap.cr`),
    # because every program that drains a notebook fixes its key rows
    # against it, and the command line and the serve host do not load the
    # UI (ADR-0057, 2026-11-18 amendment). The UI reads it under its old
    # name, so no call site changed when it moved.
    alias Keys = ::Burl::Keys
  end
end
