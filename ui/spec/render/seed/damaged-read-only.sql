-- REVIEW 2026 item 2 (L2): every read of a note's text raises "database
-- disk image is malformed", as a damaged page would leave the file. Not
-- SQL: `ScenarioSeed::DAMAGE_BLOCKS` runs it, on one connection.
damage-blocks
