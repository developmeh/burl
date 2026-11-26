-- Plan 1857 DECOR-BIND: the CONTEXT column's header rule is bindable.
-- Only this binding is in the file; the drift shader comes from the `edge-shader:drift` step.
INSERT INTO bindings (region, shader) VALUES ('context.header_rule', 'drift')
