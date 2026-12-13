require "../trace"
require "./host_key_pair"

module Burl
  module Serve
    # Reports which key an asker checks home's replies with (plan 2622,
    # HK1; Work guidance, "A tool that decides reports its decisions"). The
    # rule: when home's `/host` offers a key pair's public half, every
    # proved reply must carry its signature as well as the old proof;
    # when it offers none, the old proof alone is checked, as before.
    #
    # One span per `Client.identify`, `burl.serve.host_key`, naming the
    # choice, why, and the version offered. It is emitted before the
    # check runs, so it records the choice and not whether the reply
    # passed: a reply that fails raises `Client::Unverified`, which says
    # so to the caller. No address, key or
    # fingerprint (ADR-0044 §3). How often askers meet a home that offers
    # no key is how long the old key alone is still being relied on.
    module HostKeyTrace
      def self.chose(public_key : Bytes?) : Nil
        attributes = Burl::OTel::Attributes{
          "burl.host_key.chosen" => public_key ? "signature" : "proof",
          "burl.host_key.why"    => public_key ? "offered" : "not_offered",
          "burl.host_key.route"  => "/host",
        }
        attributes["burl.host_key.version"] = HostKeyPair::VERSION if public_key
        Trace.tracer.span("burl.serve.host_key", attributes) { }
      end
    end
  end
end
