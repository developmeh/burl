module Burl
  module UI
    # The words of "Sign this computer's key", Paul's (FRAME note 2731's
    # question; no agent and a silent agent as he ruled them in plan note
    # 2740). Burl-ui's Serve panel (SIGNBTN) and the router window's
    # notebook page (plan 2745, HK6e) both show them. They live here, apart
    # from `App`, because the router window must not require the
    # application (ADR-0058).
    module SignKeyWords
      LABEL      = "Sign this computer's key"
      BUSY_LABEL = "Signing..."

      NOT_SIGNED = "This computer's key is not signed yet. Phones and computers cannot pair, and paired ones cannot sync, until it is."
      WAITING    = "Waiting for your key. If it asks you to confirm, answer it there."
      SIGNED     = "This computer's key is signed."
      NO         = "Your key did not sign. Nothing changed."
      # No agent, or one that answered nothing: the person was asked nothing,
      # so these say what to do and not "did not sign".
      NO_AGENT = "No ssh-agent is running. Start one and add your key, then press Sign again."
      SILENT   = "ssh-agent did not answer. If it is asking for a passphrase, answer it, then press Sign again."
    end
  end
end
