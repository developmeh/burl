# A prototype `_burl._tcp` responder and browser, and the answer to how
# discovery gets tested (ticket #397, epic #323, ADR-0034 §8).
#
# ## This is a prototype, and the thing that makes it one is at the top
#
# **Nothing requires this file.** Not `src/burl.cr`, which is what `ui/`
# links; not `src/burl/serve.cr`, which is the serve tree; not
# `src/burl/cli.cr`, which owns the `serve` verb. It is reached by its
# own spec and by `prototype/discovery397.cr`, and by nothing else --
# `discovery_spec.cr` asserts all four of those in the shape
# `serve_spec.cr` already asserts the serve tree's absence from
# `burl.cr`, because "not wired in" is a property a single `require`
# undoes silently.
#
# That absence is doing the same job here that it does one directory
# over, and one job more. ADR-0034 §6 makes "nothing listens by default"
# a fact about which code is in which binary rather than a setting whose
# default is off, and a **responder is a second listening socket** -- a
# UDP one, joined to a multicast group, answering strangers. Advertising
# is part of serving, not part of running: whatever ships must be started
# by the same act that starts the HTTP host, and it must not be
# constructible from a binary that never typed `serve`.
#
# ## What is here, split the way the ticket asked it to be split
#
# #397 proposed a split and asked for it to be confirmed rather than
# assumed. Confirmed, with one correction that turned out to matter:
#
#   - **Records: pure, and larger than it looks.** Not just "what is
#     advertised". A responder and a browser both have to *parse DNS
#     wire format off a multicast group*, which is the most hostile
#     input burl has ever read -- unauthenticated, unsolicited, from
#     anyone on the segment, before any code has been typed. That parser
#     is where the security-relevant bugs live, it needs no network to
#     exercise, and `name.cr` and `message.cr` are it. See ADR-0039: a
#     parser refuses rather than guesses.
#
#   - **Sockets: smaller than it looks, and NOT untestable.** ADR-0034
#     §8 measured a `nix` build sandbox and found only `lo`, with
#     `IP_ADD_MEMBERSHIP` on `224.0.0.251` failing `ENODEV` and a
#     datagram to the group failing `ENETUNREACH`, and concluded a
#     responder is "structurally untestable by this project's gate".
#     **The measurement is exactly reproducible and the conclusion is
#     wrong**, because the thing that was not tried is nesting: a build
#     runs as an unprivileged `nixbld` with an empty capability set, but
#     `unshare(CLONE_NEWUSER|CLONE_NEWNET)` *succeeds* inside the
#     sandbox, and inside that nested namespace the process is root with
#     `CAP_NET_ADMIN` over a network stack of its own. Measured
#     2026-09-06, in a real `nix build`:
#
#         nested userns+netns                      -> ok
#         ip link set lo multicast on              -> ok
#         ip route add 224.0.0.0/4 dev lo          -> ok
#         join + send + receive on 224.0.0.251     -> ok
#         veth pair between two nested netns,
#           sender with IP_MULTICAST_LOOP = 0,
#           receiver in the other namespace        -> delivered
#
#     So the sandbox has only `lo` *as given*, and a check may build
#     itself two interfaces and two independent stacks. `spec/discovery/
#     netns397.sh` is that world, and the strongest form of the
#     measurement is that **that exact script, running this tree's own
#     responder and browser, exits 0 inside a real `nix build`** -- not a
#     socat stand-in and not a hand-run approximation of one. See its
#     header for what it costs and what it still cannot answer.
#
# ## What only a real LAN can answer, and it is a short list
#
# Three things, and none of them is "does the socket work":
#
#   - **Coexistence with the Avahi that already owns UDP 5353.** Two
#     processes bound to 5353 with `SO_REUSEADDR|SO_REUSEPORT` both see
#     the traffic, which is how this can work at all -- but whether
#     Avahi answers *for* us, contradicts us, or defends a name against
#     us is a property of a daemon a namespace does not have.
#   - **What a switch, an access point and a phone actually do** with
#     IGMP snooping, multicast-to-unicast conversion, power-save
#     buffering and guest-network filtering. A veth pair has none of it
#     and never will.
#   - **Name conflict in the wild** -- two machines called `paul` on one
#     segment. Probing and defence (RFC 6762 §8) is the part of mDNS
#     that is real work, and it is deliberately *not* implemented here:
#     `Responder` announces and answers, and does not probe. That is the
#     single largest gap between this prototype and a shippable
#     responder, and it is written here rather than left to be found.
#
# ## What would have to happen for this to become real
#
# Six things, in order, and the first two are decisions rather than code:
#
#   1. **ADR-0034 §8 gets amended**, because it says a responder is
#      untestable by this gate and that is now false. The amendment
#      should say what the nested-namespace harness costs: it depends on
#      unprivileged user namespaces being enabled on whatever machine
#      runs the check, which is host policy, not flake input. A check
#      that *skips* when they are off is #205's disease; a check that
#      *refuses* is the only acceptable shape.
#   2. **Somebody decides whether to hand-roll or take a shard.** This
#      tree is the hand-rolled answer at prototype depth and it is
#      missing probing, defence, cache-flush discipline, known-answer
#      suppression and TTL refresh. ADR-0034 §8 says a survey would have
#      decided nothing while the untestable finding stood; it no longer
#      stands, so the survey is now worth doing against ADR-0015's bar.
#   3. `Responder` gets probing and conflict defence, or it gets a
#      documented refusal to run when the name is already claimed.
#   4. The responder is bound to the *host*: constructed by
#      `Burl::Serve::Host`, started when it binds a non-loopback
#      address, stopped when it closes. Never by `burl.cr`, never by a
#      setting.
#   5. `require "./discovery"` appears in `serve.cr` -- one line, and the
#      spec that forbids it today changes to require it, the way
#      `serve_spec.cr` asserts `cli.cr` *does* require the serve tree.
#   6. The manual-address path stays the product (ADR-0034 §8). Nothing
#      here is allowed to become the only way to find a host.
#
# ## Identity: what a record may carry, and it is not what #323 guessed
#
# See `advert.cr`. The short version, because it is the answer to a
# constraint rather than a detail: **a discovery record must carry
# machine identity and nothing about the file.** #323 asks whether
# pairing can carry enough to answer "which side is this" before phase 2
# needs it. It cannot, and ADR-0034 §2 already explains why -- a claim a
# file makes about its own side is the shape that produced four bugs,
# and an *unauthenticated multicast* claim is that shape shouted at
# strangers. Relatedness is `merkle_roots` intersected behind the gate.
# What discovery can usefully carry is the host key fingerprint, which
# is about a machine, is minted outside the `.burl`, and is a hash of a
# secret rather than the secret.
require "./discovery/name"
require "./discovery/message"
require "./discovery/advert"
require "./discovery/responder"
require "./discovery/browser"

module Burl
  module Discovery
    # Everything a refusal raises. One class, because every caller here
    # does the same thing with it -- drops the packet and counts it --
    # and a hierarchy would invite somebody to rescue half of it.
    class Refused < Exception
    end

    # RFC 6762's group and port. `224.0.0.251` is link-local by
    # construction: TTL 1 and a `224.0.0.0/24` address that routers are
    # required not to forward, which is the whole reason mDNS is a LAN
    # mechanism and not an internet one.
    GROUP_V4 = "224.0.0.251"
    PORT     = 5353

    # ADR-0034 §8 reserved this, and reserving it is what makes this file
    # additive rather than a renegotiation.
    SERVICE_TYPE = "_burl._tcp"
    DOMAIN       = "local"

    def self.service_name : String
      "#{SERVICE_TYPE}.#{DOMAIN}"
    end
  end
end
