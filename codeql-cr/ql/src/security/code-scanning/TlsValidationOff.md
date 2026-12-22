# TLS certificate validation turned off

A client's TLS context that accepts any certificate. Whoever is on the network between the program and the server can then answer in the server's place, read what is sent and change what comes back.

It is reported at the line that turns validation off:

- `OpenSSL::SSL::Context::Client.insecure`;
- `ctx.verify_mode = OpenSSL::SSL::VerifyMode::NONE`, or `= :none`, where `ctx` is a client's context: one made in the same class or module, or a parameter or instance variable whose written type is `OpenSSL::SSL::Context::Client`;
- `OpenSSL::SSL::Context::Client.from_hash(...)` with `"verify_mode" => "none"`.

A context kept in a local that nothing uses is not reported. Neither is a mode that a later line beside it sets back.

## Recommendation

Leave the default context as it is: it checks the certificate and the host name. For a server with a private certificate authority, load that authority with `ctx.ca_certificates = path`, and keep validation on.

## Limits

This is a review heuristic. It reads how the code is written and knows no types.

- A mode picked when the program runs, as in `ctx.verify_mode = insecure ? NONE : PEER`, is not reported. That is an option someone has to turn on; read who can.
- A context whose type is not written, and that is made in another file, is not known to be a client's, and is not reported.
- A server's context is never reported. It asks clients for no certificate by default.
- `tls: false`, which sends plain HTTP, is another flaw and is not looked for.
