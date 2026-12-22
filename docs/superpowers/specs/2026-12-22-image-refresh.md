# Dock runtime refresh

This proposal covers driftsys/board#27 and driftsys/dock#59 and #113. The
baseline is 24672a8. A minor release refreshes tools across 20 variants.
Consumers need trustworthy release metadata before selecting new digests.

## Acceptance

1. Every Bake target passes VERSION to its final Dockerfile stage. Local builds
   default to dev. A release uses its tag without the leading v for the OCI
   version and /etc/dock/manifest.json. Preserve Deno and Android arguments.
   Reject a missing or different version on built and published images.
2. Keep Alpine 3.24 and Debian trixie. Refresh distribution packages from their
   existing repositories. Keep Python and pip distribution managed and Temurin
   on signed apt packages for Java 17. Record observed patch versions on each
   architecture. A release digest freezes these moving inputs.
3. Review upstream releases manually at each stable Rust release and before
   tagging. Apply the epic's patch policy to new explicit tool selections. Keep
   the installed version when a suitable patch or asset is unavailable. Record
   the reason and test the retained version. Install the dated Rust channel
   stable-2026-11-27 via rustup for Rust and Android NDK. Verify rustc 1.100.1
   and the active dated stable channel. Polyglot inherits Debian Rust. The dated
   channel permits clean rebuilds after stable advances. Record the decision
   under docs/decisions and update docs/versioning.md.
4. Preserve tag aliases, corporate CA support, offline Rust coverage, Deno
   adapters, Android API 37.2, NDK 30.0.16248370 and CMake 4.1.2. Test all 20
   amd64 variants and the 16 arm64 variants on native runners. Lint and pages on
   both distributions are amd64 only. Compare installed versions with the
   manifest and the selected pins. A missing tool, wrong version or failed suite
   blocks adoption. Record source SHA, run links, registry digests and
   per-platform results before downstream use.

## Release qualification in a separate PR

Build each native candidate once with fresh bases and disabled layer reuse.
Publish architecture-specific candidates to GHCR and Docker Hub. Verify the same
runnable platform digest on both registries. Run the suites by digest on the
native runner before merging indexes. Derive bare and Android aliases from the
same tested variant. Verify the versioned indexes before promoting floating
tags. Preserve the existing tag scheme. Record any partial promotion and resume
from the verified digests after a failure. Serialize releases so a retry cannot
overwrite a newer release.

## Candidates

Use existing artifact sources and installation methods in each Dockerfile. Check
availability on all supported platforms before accepting a change.

| Family      | Selection and source                                                                                                         |
| ----------- | ---------------------------------------------------------------------------------------------------------------------------- |
| core        | Debian mikefarah/yq 4.55.1, Alpine distribution yq                                                                           |
| rust        | Rust 1.100.1 via rustup, crates.io cargo-deny 0.22.3 and cargo-audit 0.22.2, GitHub nextest 0.9.154 and cargo-llvm-cov 0.9.4 |
| deno        | dl.deno.land 2.9.9 and matching Alpine image                                                                                 |
| glab        | GitHub Reviewdog 0.21.3, retain glab 1.120.0 pending an eligible patch                                                       |
| node        | Official 24.22.3 LTS images with bundled npm                                                                                 |
| python      | Astral GHCR uv 0.13.17 and Ruff 0.17.8                                                                                       |
| polyglot    | Debian Rust plus the same Deno, uv and Ruff selections                                                                       |
| lint        | GitHub git-std 0.12.2, retain Prim, Hadolint and shfmt pending eligible patches                                              |
| pages       | Rebuild with refreshed core, retain existing documentation tools                                                             |
| prose       | GitHub Vale 3.28.1 and Typos 1.52.2, retain Harper pending compatibility review                                              |
| jvm         | Qualify Temurin 17.0.21.1 if available through apt                                                                           |
| android     | Inherit JVM maintenance updates and preserve SDK inputs                                                                      |
| android-ndk | Apply the same stable compiler check and retain cargo-ndk 4.1.2                                                              |

Release tags and publication require separate authorization. A failed candidate
leaves consumers on their previously verified digests.
