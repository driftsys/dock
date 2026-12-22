# Dock image refresh implementation plan

Follow the [specification](../specs/2026-12-22-image-refresh.md) in order. Use
one reviewed commit per PR. Record exceptions and rerun affected tests.

## Release metadata (requirement 1)

- [ ] Run VERSION=0.8.0-rc.1 docker buildx bake --print and check all 20 targets
      with jq. First reproduce missing args.VERSION. Add the argument to _common
      in docker-bake.hcl and check dev, override, Deno and Android.
- [ ] In .github/workflows/ci.yml build a non-dev candidate and check the exact
      local variant using docker run --pull=never and jq -e. Check the OCI
      version and manifest against the independent expected value. Exercise a
      deliberately wrong version. Preserve existing adapter and coverage tests.

## Separate release hardening PR

- [ ] In .github/workflows/release.yml pull bases and disable layer cache for
      release builds. Capture immutable per-architecture references and compare
      the runnable platform digests across both registries. Check the OCI
      revision, version and embedded metadata. Run tests/run.sh with an explicit
      digest override and tests/run-coverage.sh on native runners.
- [ ] Gate merge on all 36 results. Merge by immutable reference, retain
      attestations and compare every versioned index with the tested platform
      set. Promote aliases from verified indexes only after the full check.
      Serialize promotion, reject stale retries and refuse conflicting version
      tags. Log the digest mapping and failed step for recovery.
- [ ] Exercise the workflow with recorder fixtures in
      tests/test_release_workflow.sh. Inject a wrong digest, dev manifest,
      failed test, missing platform and stale retry. Each must prevent floating
      promotion. Verify partial retries use the original accepted digests.

## Tool selection (requirements 2 and 3)

- [ ] Write the pinning decision and cadence. Check release asset names,
      architecture support and installation commands against the table.
- [ ] Add failing executable and manifest checks in tests/test__.sh for changed
      pins. Apply the table to images/_/Dockerfile* and synchronize Deno in
      docker-bake.hcl. Refresh scripts/rust-coverage.sha256 from release
      metadata for all eight archives. Reject corrupted and missing entries.
- [ ] Set the dated stable default for both Rust variants and Android NDK. Check
      the selected channel and compiler in a clean build. Simulate a newer
      undated stable in a fixture and reject an undated selector. Check Android
      targets, LLVM tools and the inherited polyglot compiler.
- [ ] Check inherited versions in polyglot, Android and glab. Verify new lint
      output on fixtures and update docs/images and docs/versioning.md.

## Qualification (requirement 4)

- [ ] Run just lint, just test-health, just test-npm and just test-npx. For each
      supported native target build with local output and caches disabled, run
      just test-image TARGET and run tests/run-coverage.sh for both Rust
      variants and polyglot. Retain the expected failing fixture.
- [ ] Check all 36 target/platform pairs explicitly. The current PR matrix
      covers only three arm64 targets. Run remaining native tests separately
      before release. Record both reviews and refutations against the same SHA.
- [ ] After authorized publication verify the versioned indexes and runtime
      evidence from both registries. Hold adoption until all checks pass.
