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
      def required: (has("if") | not) and
        ((has("continue-on-error") | not) or .["continue-on-error"] == false);
      (.jobs.build | required) and (.jobs.merge | required) and
      ([.jobs.build.steps[], .jobs.merge.steps[]] |
        map(select((.run // .uses) |
          test("qualify_release.py|docker buildx bake|actions/(upload|download)-artifact"))) |
        length == 6 and all(.[]; required)) and
      .concurrency.group == "dock-release" and .concurrency.queue == "max" and
      ([.jobs.build.steps[] | .run // .uses] |
        map(select(test("qualify_release.py (prepare|qualify)|docker buildx bake|actions/upload-artifact"))) |
        length == 4 and (.[0] | contains("prepare")) and (.[1] | contains("docker buildx bake")) and
        (.[2] | contains("qualify_release.py qualify")) and (.[3] | contains("upload-artifact"))) and
      (.jobs.merge.steps | any(.run // "" | contains("qualify_release.py promote"))) and
      (.jobs.build.steps | any((.uses // "" | startswith("actions/upload-artifact@")) and
        (.with.name | startswith("accepted-")) and (.with.overwrite != true) and
        .with["if-no-files-found"] == "error")) and
      (.jobs.merge.steps | any((.uses // "" | startswith("actions/download-artifact@")) and
        .with.pattern == "accepted-*" and .with["merge-multiple"] == true)) and
      .jobs.merge.needs == "build" and
      .jobs["release-notes"].needs == "merge" and
      (.jobs.build.env.PLATFORM_SUFFIX | startswith("-candidate-")) and
      (.jobs.build.steps[] | select(.id == "bake") |
        (.run | contains("--push --pull --no-cache")) and
        (.run | contains("--metadata-file bake-metadata.json")))
    '
}

test_digest_override_reaches_metadata_and_suite() {
    cat > "$TEST_DIR/docker" <<'STUB'
#!/usr/bin/env bash
case " $* " in
    *" $REF "*) ;;
    *) exit 1 ;;
esac
case "$*" in
    "image inspect "*) echo '0.8.0' ;;
    *"cat /etc/dock/manifest.json") echo '{"image":"core","version":"0.8.0","tools":{"yq":"4.55.1"}}' ;;
    *"yq --version") echo "4.55.1"; exit "$TOOL_STATUS" ;;
    *"bash /tests/bash_unit /tests/test_core.sh") touch "$SUITE" ;;
    *) exit 1 ;;
esac
STUB
    chmod +x "$TEST_DIR/docker"
    export PATH="$TEST_DIR:$PATH" EXPECTED_DOCK_VERSION=0.8.0 TOOL_STATUS=0
    export SUITE="$TEST_DIR/suite"
    REF="example.invalid/dock@sha256:$(printf '%064d' 1)"
    export REF
    assert "bash '$REPO_DIR/tests/run.sh' core-debian '$REF'"
    assert "test -e '$SUITE'"
    rm -f "$SUITE"
    export TOOL_STATUS=1
    assert_fails "bash '$REPO_DIR/tests/run.sh' core-debian '$REF'"
    assert "test ! -e '$SUITE'"
}
