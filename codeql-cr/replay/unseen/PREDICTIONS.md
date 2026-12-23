# Predictions, written before any port was run

2026-12-23. Queries at `fd5663b5`. Ports as in `ports.sha256`, plus type corrections by their porters (C1 `src/main.cr`, H1 the two `io_encrypter.cr` files, T2 and T3 `compute.cr`, Q1 `form_builder.cr`); no flaw line moved.

**What counts.** A hit is one of the eight alert queries (`measured.qls`) on the porter's flaw line. Table queries are run and listed, and count for nothing. Each tree is run twice, with the shipped pack alone and with Kemal's names added; the predictions below are the same for both. "Fixed" is the statement the flaw line became.

A pair whose weakness number an alert query claims is counted as a miss when nothing reports, even where the query was never built for that shape. "Cannot see" is kept for a pair with no port.

Line numbers are under `before/`.

| # | Flaw line | Predicted before | Predicted on fixed | Why |
|---|---|---|---|---|
| P1 | rack/directory.cr:57 | nothing | silent | `Dir.each_child` is no path sink; the value crosses objects. UncheckedPathJoin may report the join on another line |
| P2 | guard/livereload/websocket.cr:29 | RemoteTaint | silent | request path to `File.open` through two calls in one class |
| P3 | yard/server/static_caching.cr:15 | nothing | silent | the taint queries stop at a join; UncheckedPathJoin reports the join at line 11, not this line |
| P4 | fluent/plugin/out_file.cr:50 | nothing | silent | a socket read is no source |
| P5 | view_components_system_test_controller.cr:26 | nothing | silent | the path is kept in an instance variable, which flow does not follow |
| Q1 | organization_controller.cr:21 | nothing | silent | `order` is no SQL sink |
| Q2 | cvt_model.cr:65 | nothing | silent | the piece added does not start like SQL; the value crosses objects |
| Q3 | host_bootc_images_controller.cr:57 | nothing | not counted: no fixed version to compare with | `order` is no SQL sink |
| Q4 | arjdbc/jdbc/adapter.cr:48 | nothing | silent | a hand-written substitution; no request |
| Q5 | paper_trail_version.cr:17 | nothing | silent | `where` is no SQL sink |
| C1 | rubyipmi.cr:83 | nothing | silent | the command arrives in a local built elsewhere, across objects |
| C2 | no port | - | - | cannot see: the original sends a method by name, which Crystal has not |
| C3 | renderer/scope/macros/transpilers.cr:8 | nothing | not counted: no fixed version to compare with | the process starts in another class |
| C4 | logstash/outputs/zabbix.cr:69 | nothing | silent | `shell: true` with a local: the shell query reads only a string built in place, and the value crosses objects |
| C5 | file_bucket_file/file.cr:15 | ShellInterpolation | still reported | backticks with `.inspect` pasted in; the line is the same after the fix |
| S1 | oauth/consumer.cr:121 | nothing | silent | the value is from a response, and the line is no `HTTP::Client` call |
| S2 | carrierwave/downloader/base.cr:13 | nothing | silent | `OpenURI` is no sink |
| S3 | async_upnp_client/client_factory.cr:51 | nothing | silent | from a device's answer; no sink on the line |
| S4 | potato/web_proxy.cr:135 | nothing | silent | the client on the line is not `HTTP::Client` |
| S5 | core/utils.cr:200 | nothing | silent | the client on the line is not `HTTP::Client` |
| T1 | css_parser/parser.cr:310 | TlsValidationOff | silent (the line is gone) | `verify_mode = NONE` on a client context that is used |
| T2 | foreman_kubevirt/kubevirt.cr:81 | nothing | silent | the line passes a boolean |
| T3 | fog/kubevirt/compute/compute.cr:74 | nothing | silent | `VerifyMode::NONE` given as an option, not set on a context |
| T4 | openssl/ssl.cr:11 | nothing | silent | a default of nil in a table |
| T5 | elastic_apm/transport/connection.cr:120 | TlsValidationOff | still reported | `Context::Client.insecure`; the mode is set after it and the query does not read that |
| H1 | encryptionV2/default_cipher_provider.cr:15 | nothing | silent | a choice of cipher mode |
| H2 | action_dispatch/cookies.cr:59 | nothing | silent | a key derivation; no digest of a secret-named value |
| H3 | motioneye/config.cr:60 | WeakSecretHash | silent | SHA-1 of `password` |
| H4 | mlflow/data/digest_utils.cr:61 | nothing | not counted: no fixed version to compare with | MD5 of data with no secret name |
| H5 | streamlit/runtime/caching/hashing.cr:171 | nothing | silent | data left out of a hash |

**In total:** 5 of 29 predicted found (P2, C5, T1, T5, H3), 24 missed, 1 with no port. Of the found, 2 are predicted to stay reported at the fix (C5, T5).
