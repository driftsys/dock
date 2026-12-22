#!/usr/bin/env bash
# tests/run.sh — bash_unit test runner for driftsys/dock images.
#
# Usage:
#   bash tests/run.sh           # run tests for all built images
#   bash tests/run.sh core      # run tests for the core image only
#
# Images must be built locally first (just build).
# Tests mount into containers — images contain no test code.

set -euo pipefail

REGISTRY="${REGISTRY:-ghcr.io/driftsys/dock}"
TEST_TIMEOUT="${TEST_TIMEOUT:-300}" # 5 minutes per image
TESTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
FIXTURES_DIR="${TESTS_DIR}/fixtures"
# Pass -f tap via BASH_UNIT_FLAGS to get TAP output (used by CI for reports).
BASH_UNIT_FLAGS="${BASH_UNIT_FLAGS:-}"

# Map image name → test script
declare -A TEST_SCRIPTS=(
    [core]="test_core.sh"
    [rust]="test_rust.sh"
    [deno]="test_deno.sh"
    [glab]="test_glab.sh"
    [glab-debian]="test_glab.sh"
    [node]="test_node.sh"
    [lint]="test_lint.sh"
    [lint-debian]="test_lint.sh"
    [pages]="test_pages.sh"
    [prose-debian]="test_prose.sh"
    [core-debian]="test_core.sh"
    [rust-debian]="test_rust.sh"
    [deno-debian]="test_deno.sh"
    [node-debian]="test_node.sh"
    [python-debian]="test_python.sh"
    [polyglot-debian]="test_polyglot.sh"
    [pages-debian]="test_pages.sh"
    [jvm-debian]="test_jvm.sh"
    [android-debian]="test_android.sh"
    [android-ndk-debian]="test_android_ndk.sh"
)

run_image_tests() {
    local image="$1"
    local script="${TEST_SCRIPTS[$image]:-}"

    if [[ -z "$script" ]]; then
        echo "ERROR: unknown image: ${image}" >&2
        return 1
    fi

    # Alpine targets (core, rust, …) publish the variant-suffixed :image-alpine
    # tag; Debian targets are already named :image-debian.
    local tag
    case "$image" in
      *-debian) tag="${REGISTRY}:${image}" ;;
      *)        tag="${REGISTRY}:${image}-alpine" ;;
    esac
    local variant="${tag##*:}"
    if [[ -n "${2:-}" ]]; then
        [[ "$2" =~ @sha256:[a-f0-9]{64}$ ]] || return 1
        tag="$2"
    fi
    if [[ -n "${EXPECTED_DOCK_VERSION:-}" ]]; then
        bash "$TESTS_DIR/check-image-version.sh" "$tag" "$EXPECTED_DOCK_VERSION" "$variant" >&2
    fi
    echo "=== Testing ${tag} ==="

    # shellcheck disable=SC2086
    timeout "${TEST_TIMEOUT}" \
      docker run --rm \
        -v "${TESTS_DIR}:/tests:ro" \
        -v "${FIXTURES_DIR}:/fixtures:ro" \
        -v "${TESTS_DIR}/../scripts:/scripts:ro" \
        "${tag}" \
        bash /tests/bash_unit ${BASH_UNIT_FLAGS} "/tests/${script}"

    case "$image" in
      python-debian|polyglot-debian)
        local ca_dir status=0
        ca_dir="$(mktemp -d "$TESTS_DIR/.ca-store.XXXXXX")"
        docker run --rm "$tag" tar -C /etc/ssl/certs -cf - . | tar -C "$ca_dir" -xf -
        timeout "$TEST_TIMEOUT" docker run --rm \
          -v "$TESTS_DIR:/tests:ro" \
          -v "$FIXTURES_DIR:/fixtures:ro" \
          -v "$ca_dir:/etc/ssl/certs:ro" \
          -e DOCK_TEST_READONLY_CA=1 "$tag" \
          bash /tests/bash_unit -p test_uv_corporate_ca "/tests/$script" || status=$?
        rm -rf "$ca_dir"
        return "$status"
        ;;
    esac
}

# If an image name is passed, run only that image; otherwise run all.
if [[ $# -gt 0 ]]; then
    run_image_tests "$1" "${2:-}"
else
    for image in core rust deno glab node lint pages \
                 python-debian prose-debian polyglot-debian; do
        run_image_tests "$image"
    done
fi
