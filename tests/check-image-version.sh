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
    output="$(docker run --rm --pull=never "$image" "$@" 2>&1)"
    if [[ "$output" =~ [0-9]+(\.[0-9]+)+ ]]; then
        actual="${BASH_REMATCH[0]}"
    else
        echo "Cannot read $tool version from $output" >&2
        exit 1
    fi
    if [[ "$actual" != "$expected" ]]; then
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
    android-ndk) check_tool cargo-ndk 4.1.2 cargo ndk --version ;;
    node) check_tool node 24.22.3 node --version ;;
    lint) check_tool git-std 0.12.2 git-std --version ;;
    glab) check_tool reviewdog 0.21.3 reviewdog -version ;;
    prose)
        check_tool vale 3.28.1 vale --version
        check_tool typos 1.52.2 typos --version
        ;;
esac
case "$family" in
    deno|glab|polyglot) check_tool deno 2.9.9 deno --version ;;
esac
case "$family" in
    python|polyglot)
        check_tool uv 0.13.17 uv --version
        check_tool ruff 0.17.8 ruff --version
        ;;
esac
