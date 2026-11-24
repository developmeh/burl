-- Plan 186 slice 13: three edges bound to the drift shader the
-- `edge-shader:drift` step installs. A binding row is all Decorate mode
-- writes; this is the file as it would look after three Binds.
INSERT INTO bindings (region, shader) VALUES ('divider', 'drift'), ('footer.rule', 'drift'), ('context.rule', 'drift')
