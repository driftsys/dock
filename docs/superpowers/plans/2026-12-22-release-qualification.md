# Release qualification plan

- [ ] In release.yml enable fresh pulls and uncached Bake builds. Pass build
      metadata and architecture to scripts/qualify_release.py. Test missing
      targets, wrong platforms, wrong digests and failed suites with fixtures.
- [ ] In tests/run.sh allow an explicit digest for a single target. Check the
      version, revision and architecture before running the native suites.
      Capture successful results in per-architecture Actions artifacts.
- [ ] In the merge job read both artifacts, derive aliases from Bake, require
      matching source and version, and publish versioned indexes by digest.
      Check each platform before promoting aliases. Refuse stale releases.
- [ ] Exercise the promotion sequence with fake registry responses including
      partial retry, stale inputs and mismatches. Run lint, workflow checks and
      independent review. Verify hosted publication on an authorized tag.
- [ ] Replace the Android resolver tests with real Bake alias checks for integer
      and decimal APIs and NDK major tags. Reject partial versions.
- [ ] Test offline coverage by immutable digest for rust, rust-debian and
      polyglot-debian on each architecture. Check remote tag ordering even when
      the newest tag lacks release notes.
