-- Plan 1857 DECOR-BIND: binding `panel` decorates every panel at once (#250, 2026-09-25).
-- Only this binding is in the file; the drift shader comes from the `edge-shader:drift` step.
INSERT INTO bindings (region, shader) VALUES ('panel', 'drift')
