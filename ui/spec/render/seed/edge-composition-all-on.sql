-- Plan 1857, the composition view's switch for an edge: only the divider is bound
-- (to the drift shader `edge-shader:drift` installs). The footer rule is left unbound
-- because its band, crossing the divider's last rows, would break `edge_look divider
-- straight` in the muted scenario.
INSERT INTO bindings (region, shader) VALUES ('divider', 'drift')
