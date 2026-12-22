# Kemal's request, as sources

A model pack: three lists of names that make the taint queries read a
value from Kemal's `env.params` as coming from an HTTP request.

    codeql database analyze DB QUERIES \
      --additional-packs=<codeql-cr/ql>:<this directory> \
      --model-packs=burl/crystal-kemal-names

**The rule ships switched off, and three rows switch it on.** The rule is
in `ql/lib/LocalFlow.qll`, which the pack for others holds, with three
empty lists in `ql/lib/ext/names.model.yml`. The rows that fill them are
here and nowhere else. This directory is not in the pack for others, and
neither CI's SARIF run (`dist/analyze.sh`) nor `just codeql-sarif` passes
it. The ground-truth bench does (`truth/run.sh`), so what the rule
reports and misses is counted there.

## What it makes a source

`<context>.params.<part>`, where:

- `<part>` is `url`, `query`, `body`, `json`, `files`, `all_files` or
  `raw_body`;
- `<context>` is the context parameter of a block given to one of Kemal's
  route words (`get`, `post`, `put`, `patch`, `delete`, `options`,
  `query`, `error`, the `before_` and `after_` filters; the second
  parameter for `ws` and `sse`), or a method parameter named `env` with
  no written type, or a method parameter of any name whose written type
  ends in `Context`.

`env.request.headers` and the other readers of `env.request` need none of
this: the library reads a call named `request` as a request already.

## Known misses

- `env.session`, `env.get` and anything a handler stored earlier: they
  hold what the program put there.
- The params kept in a local first: `params = env.params`, then
  `params.json["title"]`.
- A method that takes the context under another name with no written
  type: `def call(context)`.
- Every route block of a file is read as one scope, as all code outside a
  method is. A check in one route clears a local of the same name in a
  later route, and a local written in one route is read as reaching the
  next. `truth/cases.tsv` counts both (`check-in-other-route`,
  `local-from-other-route`).

## Known noise

`get` and `delete` are common names. A block given to some other `get`
whose parameter then has `.params.query` read on it is taken as a route.
