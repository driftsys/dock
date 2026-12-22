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

test_candidate_build_precedes_promotion() {
    yq -o=json '.' "$WORKFLOW" | jq -e '
      .jobs.merge.needs == "build" and
      .jobs["release-notes"].needs == "merge" and
      (.jobs.build.env.PLATFORM_SUFFIX | startswith("-candidate-")) and
      (.jobs.build.steps[] | select(.id == "bake") |
        (.run | contains("--push --pull --no-cache")) and
        (.run | contains("--metadata-file bake-metadata.json")))
    '
}
