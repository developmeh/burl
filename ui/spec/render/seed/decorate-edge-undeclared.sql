-- Review 2045 item 3 B: a shader with no "// burl: for" line, as every
-- shader written before the line is. It is offered to an edge. One line:
-- the seed runs a statement per line, so the newlines are char(10).
INSERT INTO shaders (name, source) VALUES ('old-fire', '#version 330' || char(10) || 'in vec2 fragTexCoord;' || char(10) || 'in vec4 fragColor;' || char(10) || 'out vec4 finalColor;' || char(10) || 'void main() { finalColor = fragColor; }' || char(10))
