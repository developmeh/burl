module Burl
  # How burl spells a machine: its hostname's first label. Discovery
  # advertises it and every write records it (plan 411, ID1-NAMES), so the
  # discovery list, the trust chip and a line's author agree. It lives in
  # discovery's tree, which requires nothing outside itself
  # (`discovery_spec`), and requires nothing itself, so `Attribution` can
  # take this one file without the rest of discovery.
  module Machine
    # The first label of `hostname`, or nil when it has none.
    def self.name(hostname : String) : String?
      label = hostname.partition('.').first
      label.empty? ? nil : label
    end
  end
end
