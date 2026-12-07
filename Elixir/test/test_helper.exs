# Test bootstrap.
#
# `seed: 0` keeps the definition order: several test modules drive process
# wide native state (prepare/shutdown), so a deterministic order is easier to
# reason about than a shuffled one. Every module still prepares what it needs
# in `setup_all`, so any single file can be run on its own.
ExUnit.start(seed: 0, timeout: 180_000, assert_receive_timeout: 1_000)

# Fail fast and loudly when the shared library is missing: the NIF reports
# that as an error tuple at call time, which is much harder to diagnose than
# the exception raised here.
LingoFuse.ensure_loaded!()
