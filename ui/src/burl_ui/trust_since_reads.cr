module Burl
  module UI
    # Whether the window reads whose trust changed since Identity was last
    # opened (`app_trust_since.cr`). True in burl. The ui spec suite sets it
    # false for the examples that are not about this, so that an app with a
    # key leaves no read running and no file in the state folder when its
    # example ends. No setting, key or environment variable reaches it.
    module TrustSinceReads
      IN_BURL = true

      class_property? on : Bool = IN_BURL
    end
  end
end
