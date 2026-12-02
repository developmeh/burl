module Burl
  module UI
    # **The Tasks view is turned off.** This constant is the whole switch.
    # Paul turned the view off on 2026-12-02 (plan 2052 S1, REVIEW 2055
    # item 8): *"on that note I think tasks can be deprecated and turned
    # off until I come up with something better or its replaced with a
    # search view template"*. The code stays, so setting this to `true`
    # brings the view back.
    #
    # It is a constant, like `ShaderFeature::ENABLED`, so no setting or
    # environment variable can turn the view on.
    #
    # ## What it gates
    #
    # The ways into the view that lists every task in the file:
    # - the File menu's "Tasks" row (`app_file_menu.cr`);
    # - the `tasks` action, which Ctrl/Cmd+T fires (`App#open_tasks!`);
    # - the "Tasks" row in the Key bindings view
    #   (`KeyBindings.rows_of`).
    #
    # - the task list's own reference, which `#open_tasks!` and
    #   `#refresh_references!` make and SEARCHES lists as "TASKS".
    #
    # ## What it does not gate
    #
    # `Mode::Tasks` is also the mode that shows search results and saved
    # views, so the results pane, its keys and the "tasks" footer chip
    # all stay. The per-note TASKS section in CONTEXT, the task tools in
    # burl-mcp and `burl-backend tasks` stay as well.
    module TasksFeature
      # False since plan 2052 S1.
      ENABLED = false

      @@forced = false

      # Whether the view can be opened: `ENABLED`, or a harness forcing it.
      def self.on? : Bool
        ENABLED || @@forced
      end

      # For the render harness's `tasks-feature-on` step and for specs.
      # It is a step and not an action, so no person can arm it.
      def self.force! : Nil
        @@forced = true
      end

      def self.unforce! : Nil
        @@forced = false
      end
    end
  end
end
