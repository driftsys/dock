# Versioning strategy

## Tag format

```
ghcr.io/driftsys/dock:{image}-{variant}-{version}
```

- `{image}` — `core`, `rust`, `deno`, `node`, `python`, `polyglot`, `lint`,
  `pages`, `prose`, `jvm`, `android`, `android-ndk`
- `{variant}` — `alpine` or `debian`. May be omitted: the bare `:{image}` tag
  points at the recommended variant for that image (see README → "Choosing a
  variant"). Debian-only images have no `-alpine` tag.
- `{version}` — semantic release version, e.g. `0.2.7`

### Examples

```
ghcr.io/driftsys/dock:core            # recommended core (Alpine)
ghcr.io/driftsys/dock:core-alpine     # explicit Alpine core
ghcr.io/driftsys/dock:core-debian     # explicit Debian core
ghcr.io/driftsys/dock:rust            # recommended rust (Debian)
ghcr.io/driftsys/dock:rust-alpine     # explicit Alpine rust (static musl)
ghcr.io/driftsys/dock:core-0.2.7      # pinned recommended core
ghcr.io/driftsys/dock:android-37.2-debian   # pinned to API 37.2
```

## Floating tags

The unversioned tags (`:core`, `:core-alpine`, `:core-debian`, …) always point
to the latest release. Use them in prototyping; pin to a version in production.

## Android API-level tags

The `:android` image publishes an additional pinned tag per API level:

- `:android-debian` — floating, always current stable API
- `:android-37.2-debian` — pinned to API 37.2

When the API level is bumped (e.g., to 38), the old pinned tag remains in the
registry but stops receiving updates (deprecated).

## Android NDK tags

The `:android-ndk` image also uses pinned tags:

- `:android-ndk-debian` — floating, latest NDK
- `:android-ndk-30-debian` — pinned to NDK 30

## Semantic versioning

Releases follow [Semantic Versioning](https://semver.org):

| Change                                      | Bump  |
| ------------------------------------------- | ----- |
| Breaking change (tool removed, API changed) | major |
| New tool added, runtime upgrade             | minor |
| Bug fix, security patch                     | patch |

## Runtime pinning

See the [runtime selection decision](decisions/0001-runtime-selection.md). Bake
passes VERSION to each Dockerfile and its OCI label. Local builds default to
dev. Release tags supply the version without the leading v.

Runtime versions are recorded in `/etc/dock/manifest.json` inside each image —
not in the image tag. Inspect them with:

```bash
docker run --rm ghcr.io/driftsys/dock:rust \
  jq . /etc/dock/manifest.json
```

Each image's manifest also carries forward every tool resolved by the images it
inherits from — for example, `:android-ndk`'s includes the JDK, Android SDK, and
NDK versions, for example — so one `manifest.json` shows every tool it records
across the whole inheritance chain, not just what that image's own layer adds.
Not every tool an image installs is recorded — only the ones each Dockerfile
explicitly passes to `manifest.sh`.

To see every image's tool versions for a given release without pulling each
image yourself, check that release's [GitHub Release notes][releases] — the
release workflow collects each image's manifest into one table.

[releases]: https://github.com/driftsys/dock/releases

To pin a specific runtime version, use the `--build-arg` override at build time
(see [extending.md](extending.md)).

Node.js is pinned to 24.22.3 in both variants and copied from the official
Node.js images, including bundled npm. Distribution packages lag this LTS patch
release. Override `NODE_VERSION` to select another compatible LTS patch.

Deno follows the supported 2.9 LTS line using the official LTS download server.
Android NDK follows r30 LTS. Java remains on Temurin 17 for Android and JVM
compatibility; it still receives upstream maintenance updates.

## SDK and runtime update cadence

Different runtimes follow different upstream release schedules. The table below
summarizes the update policy for each:

| Runtime         | Update trigger                   | Frequency   |
| --------------- | -------------------------------- | ----------- |
| Alpine / Debian | New base image tag               | As needed   |
| Rust            | New stable release               | ~6 weeks    |
| Deno            | New supported LTS patch          | As released |
| Node.js         | New supported LTS patch          | As released |
| Python          | New stable release               | ~12 months  |
| JDK             | New LTS release (17 → 21 → …)    | ~2 years    |
| Android SDK     | New stable API level from Google | ~12 months  |

**Android SDK specifics:** The `:android-debian` image ships the latest stable
API level only (no beta/preview). Google Play Store requires apps to target the
latest stable SDK within ~1 year of release, so the image tracks that
requirement. Bumps are manual — watch the
[platform releases page](https://developer.android.com/tools/releases/platforms).

**JDK specifics:** The `:jvm-debian` image keeps JDK 17 for JVM and Android
compatibility, using Eclipse Temurin on Debian trixie. Migration to JDK 21 will
be a minor version bump with advance notice in the changelog.

## Rebuild strategy

Images are rebuilt on stable release tags (`vMAJOR.MINOR.PATCH`). The OS base
(`alpine:3.24`, `debian:trixie-slim`) is resolved at build time. All installed
packages reflect the state of the package index at release time.

Security patches to the base OS are incorporated by cutting a new release.
Dependabot is configured to notify when referenced base images have known CVEs.

## Release qualification

The release workflow accepts stable vMAJOR.MINOR.PATCH tags. It checks the
highest stable tag on origin before building and before promoting aliases. Each
native runner builds a fresh graph for its architecture with a unique candidate
suffix. The runners check both registries and run the suites by digest. The
accepted-amd64 and accepted-arm64 artifacts record the source revision and the
tested indexes and platform digests.

The merge job verifies all versioned indexes before promoting floating tags. If
a promotion fails, rerun failed jobs in the original run to reuse the accepted
artifacts. Matching versioned images are reused. Each registry skips floating
tags that already point to the verified index. Investigate any conflicting
version tag and cut a new version for a different build. Registry updates are
sequential, so an interrupted promotion can leave a mixture of old and new
aliases. Consumers can use their last verified digest throughout recovery.

Digest checks hash the exact index bytes. Formatted inspection also downloads
platform manifests and can exhaust the Docker Hub pull quota during promotion.

For 0.8.0 only, the original workflow exhausted that quota after both builds
passed. The manual Recover Dock 0.8.0 workflow on main checks the original tag,
Bake file and qualification reports from run 51548953975 before resuming
promotion. It does not publish release notes. Verify both registries before
publishing the tool table from the tagged release workflow.
