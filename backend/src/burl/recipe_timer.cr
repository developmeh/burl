require "json"
require "./paths"
require "./trace"
require "./trace_db"
require "./recipe"
require "./recipe_timer/list"
require "./recipe_timer/state"
require "./recipe_timer/service"
require "./recipe_timer/notice"
require "./recipe_timer/switch"

module Burl
  # Runs scheduled recipes while burl is closed (plan 430 RECIPE-TIMERS,
  # REVIEW 2188, ADR-0061's "D's timer units later").
  #
  # One timer per computer: a systemd user timer on Linux, a launchd agent
  # on macOS. Every 5 minutes it runs `burl-backend recipes timer run`,
  # which checks each notebook on this computer's list and runs what is
  # due, the same way burl-ui does while it is open.
  #
  # What it never does, because nobody is watching when it runs:
  #
  # - upgrade a notebook's format. An older notebook is left alone until
  #   burl opens it; an unattended one-way upgrade could lock the person's
  #   other burls out of writing it (the v33 to v34 move, 2026-11-18).
  # - write to a notebook it cannot open cleanly: newer, busy, damaged or
  #   missing. It keeps the reason on this computer and the occurrence
  #   stays due, so the next burl that can write runs it.
  # - run in a notebook burl-ui has open on this computer. burl-ui runs
  #   those itself, and knows when the person is typing.
  # - write when nothing is due. A check with nothing due only reads.
  #
  # burl-ui requires this file for its Settings row and its footer. The
  # check itself (`recipe_timer/check.cr`, `recipe_timer/run.cr`) is
  # required by `cli.cr` alone: it reaches `Burl::Instance`, which pulls
  # in `socket`, and `CLI`'s read-only open.
  module RecipeTimer
    # How often the timer checks (REVIEW 2188 item 3, Paul: every 5
    # minutes). ADR-0061 calls a run late at 5 minutes, and the timer fires
    # on the clock's 5-minute marks, so an occurrence is reached within 5
    # minutes of its time while the computer is awake.
    INTERVAL_MINUTES = 5
  end
end

module Burl
  module RecipeTimer
    # Set by a spec, so `burl-backend recipes timer` installs into a fake
    # and notifies nobody. Nothing in the program sets them.
    class_property service_override : Service? = nil
    class_property desktop_override : Notice::Desktop? = nil

    def self.service : Service
      service_override || Service.for_this_computer
    end

    def self.desktop : Notice::Desktop
      desktop_override || Notice::DESKTOP
    end
  end
end
