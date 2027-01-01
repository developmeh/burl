require "./app"

module Burl
  module UI
    # A key file others can read (plan 2542, ATREST L3). burl does not use
    # one, and ssh-add does not load one, so where a key cannot sign for
    # that reason, every place that says why says it in one sentence, and
    # the command it offers is chmod. Split from `app_identity.cr` for size.
    @[Part("identity")]
    class App
      private def identity_wide_said(path : String) : String
        "Others can read #{tilde(path)}, so burl is not allowed to sign with it."
      end

      private def identity_wide_run(path : String) : String
        "chmod 600 #{tilde(path)}"
      end

      # Whether the ! for `bang` is about its key file's mode: a key no
      # agent signs for whose file others can read.
      private def identity_bang_wide?(bang : IdentityBang) : Bool
        (bang.state.no_agent? || bang.state.not_holding?) && Burl::KeyMode.wide_file?(bang.root.key_path)
      end

      private def identity_wide_bang_lines(bang : IdentityBang) : Array(String)
        path = bang.root.key_path
        [identity_wide_said(path), "Run: #{identity_wide_run(path)}", "Click the ! to copy the command."]
      end

      # Whether a refusal to sign was one whose key file others can read:
      # one look at the file's mode bits, never its contents.
      private def identity_refusal_wide?(refusal : Burl::Identity::SignRefused) : Bool
        case refusal
        when Burl::Identity::KeyNotInAgent, Burl::Identity::NoAgent
          Burl::KeyMode.wide_file?(refusal.key_path)
        else
          false
        end
      end

      # The words for a refusal to sign. `wide` is `#identity_refusal_wide?`
      # as the caller already read it (the footer, each frame); a caller that
      # has not (a one-off press) has it read here.
      private def sign_refusal_line(refusal : Burl::Identity::SignRefused, wide : Bool? = nil) : String?
        case refusal
        when Burl::Identity::KeyNotInAgent, Burl::Identity::NoAgent
          key = tilde(refusal.key_path)
          if wide.nil? ? identity_refusal_wide?(refusal) : wide
            Footer.key_file_wide(key)
          elsif refusal.is_a?(Burl::Identity::KeyNotInAgent)
            Footer.key_not_in_agent(key)
          else
            Footer.no_agent(key)
          end
        when Burl::Identity::AgentSilent then Footer::AGENT_SILENT
        end
      end

      # The command under step 1's problem block, which Copy command copies.
      def identity_pick_command(local : Burl::Identity::LocalKey) : String
        local.file_wide ? identity_wide_run(local.root.key_path) : "ssh-add #{tilde(local.root.key_path)}"
      end
    end
  end
end
