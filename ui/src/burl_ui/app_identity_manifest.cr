require "./app"

module Burl
  module UI
    # The identity rows and dialog in the manifest. Split from
    # `app_identity.cr` for size.
    @[Part("identity")]
    class App
      # What a rule reads (`identity <key> <value>`): the two rows' state
      # always, and the walkthrough's while it is open.
      def manifest_identity(j : JSON::Builder) : Nil
        j.field "identity" do
          j.object do
            j.field "global", identity_global.try(&.name) || "off"
            j.field "file", identity_pinned? ? "pinned" : "follows"
            j.field "unreadable", identity_unreadable ? "yes" : "no"
            j.field "machines_row", manifest_machines_row
            # REVIEW 1686: the section's words, so a rule asserts what a golden
            # only photographs.
            j.field "this_line", identity_this_line
            j.field "others_line", identity_others_line
            # REVIEW 1692: the red ! of each control and what its popup says.
            j.field "bang_this", identity_bang(:this).try { |b| identity_bang_lines(b).join(" | ") } || ""
            j.field "bang_others", identity_bang(:others).try { |b| identity_bang_lines(b).join(" | ") } || ""
            if @mode == Mode::Identity
              j.field "step", @identity_step
              j.field "title", identity_title
              j.field "options", identity_options.map(&.label).join(" | ")
              j.field "notes", identity_options.map(&.sub).join(" | ")
              j.field "pick_problem", identity_pick_problem.try { |l| identity_pick_problem_text(l) } || ""
              j.field "pick_command", identity_pick_problem.try { |l| identity_pick_command(l) } || ""
              j.field "choice", identity_options[@identity_choice]?.try(&.label) || ""
              j.field "go", identity_go_label
              j.field "scope", @identity_scope_file ? "file" : "global"
              j.field "name", @identity_name_field.text
              j.field "passphrase_length", @identity_pass_field.text.size.to_s
              j.field "error", @identity_error || ""
              manifest_link(j) if @identity_step.in?("machines", "link")
            end
          end
        end
      end
    end
  end
end
