#!/usr/bin/env bash
# Exercise failure paths without installing toolchains or downloading archives.
setup() {
    REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
    TEST_DIR="$(mktemp -d)"
    export PATH="$TEST_DIR:$PATH"
}

teardown() {
    rm -rf "$TEST_DIR"
}

test_reject_undated_stable() {
    cat > "$TEST_DIR/docker" <<'STUB'
#!/usr/bin/env bash
case "$*" in
    "image inspect"*) echo 0.8.0 ;;
    *"cat /etc/dock/manifest.json") echo '{"image":"rust","version":"0.8.0","tools":{"rustc":"1.100.1","cargo-nextest":"0.9.154","cargo-llvm-cov":"0.9.4","cargo-deny":"0.22.3","cargo-audit":"0.22.2"}}' ;;
    *"rustc --version") echo 'rustc 1.100.1' ;;
    *"rustup show active-toolchain") echo "$CHANNEL-x86_64-unknown-linux-musl (default)" ;;
    *"cargo nextest --version") echo 0.9.154 ;;
    *"cargo llvm-cov --version") echo 0.9.4 ;;
    *"cargo-deny --version") echo 0.22.3 ;;
    *"cargo-audit --version") echo 0.22.2 ;;
    *) exit 1 ;;
esac
STUB
    chmod +x "$TEST_DIR/docker"
    export CHANNEL=stable-2026-11-27
    assert "bash '$REPO_DIR/tests/check-image-version.sh' local 0.8.0 rust-alpine"
    export CHANNEL=stable
    assert_fails "bash '$REPO_DIR/tests/check-image-version.sh' local 0.8.0 rust-alpine"
}

test_coverage_checksums_before_extraction() {
    if command -v gsha256sum >/dev/null; then
        ln -s "$(command -v gsha256sum)" "$TEST_DIR/sha256sum"
    fi
    export CARGO_HOME="$TEST_DIR"
    export TMPDIR="$TEST_DIR"
    cat > "$TEST_DIR/rustc" <<'STUB'
#!/usr/bin/env bash
echo 'host: x86_64-unknown-linux-musl'
STUB
    cat > "$TEST_DIR/curl" <<'STUB'
#!/usr/bin/env bash
printf fixture > "${!#}"
STUB
    cat > "$TEST_DIR/tar" <<'STUB'
#!/usr/bin/env bash
touch "$CARGO_HOME/extracted"
STUB
    cp "$TEST_DIR/tar" "$TEST_DIR/cargo"
    chmod +x "$TEST_DIR"/{cargo,rustc,curl,tar}
    local install hash
    install="bash '$REPO_DIR/scripts/install-rust-coverage.sh' 1 2 '$TEST_DIR/checksums'"
    hash="$(printf fixture | sha256sum | cut -d' ' -f1)"
    echo "$hash  cargo-nextest-1-x86_64-unknown-linux-musl.tar.gz" > "$TEST_DIR/checksums"
    assert_fails "$install"
    assert_fails "test -e '$TEST_DIR/extracted'"
    echo "$hash  cargo-llvm-cov-2-x86_64-unknown-linux-musl.tar.gz" >> "$TEST_DIR/checksums"
    assert "$install"
    assert "test -e '$TEST_DIR/extracted'"
    rm "$TEST_DIR/extracted"
    local corrupt
    for corrupt in nextest llvm-cov; do
        sed "/cargo-$corrupt-/s/^$hash/$(printf '%064d' 0)/" "$TEST_DIR/checksums" > "$TEST_DIR/wrong"
        assert_fails "bash '$REPO_DIR/scripts/install-rust-coverage.sh' 1 2 '$TEST_DIR/wrong'"
        assert_fails "test -e '$TEST_DIR/extracted'"
    done
}
