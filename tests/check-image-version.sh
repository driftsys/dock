#!/usr/bin/env bash
# Check the locally built or pulled image without fetching a replacement.
set -euo pipefail

image="${1:?image reference required}"
version="${2:?expected version required}"
label="$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.version" }}' "$image")"
if [[ "$label" != "$version" ]]; then
    echo "$image has OCI version $label, expected $version" >&2
    exit 1
fi
variant="${3:?expected variant required}"
family="${variant%-debian}"
family="${family%-alpine}"
manifest="$(docker run --rm --pull=never "$image" cat /etc/dock/manifest.json)"
jq -e --arg version "$version" --arg family "$family" \
    '.version == $version and .image == $family' <<< "$manifest"

# Check the default builds in CI. Custom toolchain overrides use their own pins.
check_tool() {
    local tool="$1" expected="$2"
    shift 2
    local output actual
    if ! output="$(docker run --rm --pull=never "$image" "$@" 2>&1)"; then
        echo "$image failed to run $tool: $output" >&2
        exit 1
    fi
    if [[ "$output" =~ [0-9]+(\.[0-9]+)+ ]]; then
        actual="${BASH_REMATCH[0]}"
    else
        echo "Cannot read $tool version from $output" >&2
        exit 1
    fi
    if [[ -n "$expected" && "$actual" != "$expected" ]]; then
        echo "$image has $tool $actual, expected $expected" >&2
        exit 1
    fi
    jq -e --arg key "$tool" --arg value "$actual" '.tools[$key] == $value' <<< "$manifest"
}

if [[ "$variant" == *-debian ]]; then
    check_tool yq 4.55.1 yq --version
fi
case "$family" in
    rust|polyglot|android-ndk)
        check_tool rustc 1.100.1 rustc --version
        docker run --rm --pull=never "$image" rustup show active-toolchain |
            grep '^stable-2026-11-27-'
        ;;
esac
case "$family" in
    rust|polyglot)
        check_tool cargo-nextest 0.9.154 cargo nextest --version
        check_tool cargo-llvm-cov 0.9.4 cargo llvm-cov --version
        check_tool cargo-deny 0.22.3 cargo-deny --version
        check_tool cargo-audit 0.22.2 cargo-audit --version
        ;;
    android-ndk)
        check_tool cargo-ndk 4.1.2 cargo ndk --version
        check_tool cmake 4.1.2 cmake --version
        jq -e '.tools.ndk == "30.0.16248370"' <<< "$manifest"
        docker run --rm --pull=never "$image" sh -ec \
            'grep -Fx "Pkg.Revision = 30.0.16248370" "$ANDROID_NDK_HOME/source.properties"'
        ;;
    node)
        check_tool node 24.22.3 node --version
        check_tool npm "" npm --version
        ;;
    lint)
        check_tool git-std 0.12.2 git-std --version
        check_tool prim 0.9.1 prim --version
        check_tool hadolint 2.15.1 hadolint --version
        check_tool gitleaks 8.30.1 gitleaks version
        if [[ "$variant" == lint-debian ]]; then
            check_tool shfmt 3.14.1 shfmt --version
        fi
        ;;
    glab)
        check_tool glab 1.120.0 glab version
        check_tool reviewdog 0.21.3 reviewdog -version
        ;;
    pages)
        check_tool mdbook 0.5.4 mdbook --version
        check_tool typst 0.15.1 typst --version
        check_tool lychee 0.24.2 lychee --version
        check_tool tera 0.5.1 tera --version
        check_tool mdbook-katex 0.10.0 mdbook-katex --version
        ;;
    prose)
        check_tool harper-cli 2.12.0 harper-cli --version
        check_tool vale 3.28.1 vale --version
        check_tool typos 1.52.2 typos --version
        ;;
esac
case "$family" in
    deno|glab|polyglot) check_tool deno 2.9.9 deno --version ;;
esac
case "$family" in
    python|polyglot)
        check_tool python3 "" python3 --version
        check_tool pip3 "" pip3 --version
        check_tool uv 0.13.17 uv --version
        check_tool ruff 0.17.8 ruff --version
        ;;
esac

case "$family" in
    android|android-ndk)
        jq -e '.tools.platform == "37.2" and .tools["build-tools"] == "37.0.0"' <<< "$manifest"
        docker run --rm --pull=never "$image" sh -ec \
            'test -f "$ANDROID_HOME/platforms/android-37.2/android.jar"
             test -x "$ANDROID_HOME/build-tools/37.0.0/aapt2"'
        ;;
esac
