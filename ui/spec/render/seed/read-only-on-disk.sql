-- RO-CRASH (plan 2320): the notebook's file loses write permission, as
-- `chmod 444` takes it, with its folder still writable. Not SQL:
-- `ScenarioSeed::READ_ONLY_FILE` runs it.
read-only-file
