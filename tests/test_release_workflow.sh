#!/usr/bin/env bash
# Host tests for Android release tag inputs. Requires mikefarah/yq v4.

setup_suite() {
    REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    WORKFLOW="${REPO_DIR}/.github/workflows/release.yml"
}

setup() {
    TEST_DIR="$(mktemp -d)"
    export GITHUB_OUTPUT="${TEST_DIR}/outputs"
    cp "${REPO_DIR}/docker-bake.hcl" "${TEST_DIR}/docker-bake.hcl"
}

teardown() {
    rm -rf "$TEST_DIR"
}

run_resolve_step() {
    local step="$1" body
    body="$(STEP_NAME="$step" yq -r \
        '.jobs.merge.steps[] | select(.name == strenv(STEP_NAME)) | .run' \
        "$WORKFLOW")"
    (cd "$TEST_DIR" && bash -e -o pipefail -c "$body")
}

test_release_resolves_decimal_android_api() {
    assert_status_code 0 'run_resolve_step "Resolve Android API level"'
    assert_equals 'api=37.2' "$(cat "$GITHUB_OUTPUT")" \
        "Release tag input must preserve the Android API minor version"
}

test_release_resolves_integer_android_api() {
    cat > "${TEST_DIR}/docker-bake.hcl" <<'HCL'
variable "ANDROID_PLATFORM_VERSION" {
  default = "37"
}
HCL
    assert_status_code 0 'run_resolve_step "Resolve Android API level"'
    assert_equals 'api=37' "$(cat "$GITHUB_OUTPUT")"
}

test_release_resolves_android_ndk_major() {
    assert_status_code 0 'run_resolve_step "Resolve Android NDK version"'
    assert_equals 'ndk=30' "$(cat "$GITHUB_OUTPUT")"
}

test_bake_forwards_version_to_every_target() {
    local config
    config="$(VERSION=0.8.0-rc.1 DENO_VERSION=2.9.8 ANDROID_PLATFORM_VERSION=37.1 \
        docker buildx bake -f "$TEST_DIR/docker-bake.hcl" --print)" || return 1
    jq -e '
        .target | length == 20 and
        all(.[]; .args.VERSION == "0.8.0-rc.1") and
        ([.deno, ."deno-debian", ."polyglot-debian"] |
            all(.[]; .args.DENO_VERSION == "2.9.8")) and
        ."android-debian".args.ANDROID_PLATFORM_VERSION == "37.1" and
        ."android-ndk-debian".args.NDK_VERSION == "30.0.16248370"
    ' <<< "$config"
}

test_bake_defaults_to_dev() {
    local config
    config="$(env -u VERSION docker buildx bake -f "$TEST_DIR/docker-bake.hcl" --print)" || return 1
    jq -e '.target | length == 20 and all(.[]; .args.VERSION == "dev")' <<< "$config"
}

test_image_version_rejects_stale_metadata() {
    cat > "$TEST_DIR/docker" <<'STUB'
#!/usr/bin/env bash
case "$1" in
    image) echo '0.8.0' ;;
    run) echo "{\"image\":\"core\",\"version\":\"$FIXTURE_VERSION\"}" ;;
    *) exit 1 ;;
esac
STUB
    chmod +x "$TEST_DIR/docker"
    export PATH="$TEST_DIR:$PATH"
    export FIXTURE_VERSION=0.8.0
    assert "bash '$REPO_DIR/tests/check-image-version.sh' local 0.8.0 core-alpine"
    export FIXTURE_VERSION=dev
    assert_fails "bash '$REPO_DIR/tests/check-image-version.sh' local 0.8.0 core-alpine"
    export EXPECTED_DOCK_VERSION=0.8.0
    assert_fails "bash '$REPO_DIR/tests/run.sh' core"
    export FIXTURE_VERSION=0.8.0
    assert "bash '$REPO_DIR/tests/run.sh' core"
}
