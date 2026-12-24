"""Release qualification controls using real Bake definitions and fake registries."""
import hashlib
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import qualify_release as release


class QualificationTests(unittest.TestCase):
    def test_recovery_requires_original_release_inputs(self):
        workflow = Path(__file__).resolve().parents[1] / ".github/workflows/recover-080.yml"
        config = json.loads(subprocess.check_output(["yq", "-o=json", ".", workflow]))
        self.assertEqual(list(config["on"]), ["workflow_dispatch"])
        self.assertEqual(config["concurrency"]["group"], "dock-release")
        job = config["jobs"]["recover"]
        self.assertEqual(job["if"], "github.ref == 'refs/heads/main'")
        revision = "95fa44d16c4429e20020570d42e331e0b7677e86"
        self.assertEqual(job["env"], {"REVISION": revision, "VERSION": "0.8.0"})
        _, download, gate, _, _, promote = job["steps"]
        self.assertEqual(download["with"]["run-id"], 51548953975)
        self.assertEqual(download["with"]["artifact-ids"], "17755405259,17754163044")
        self.assertEqual(promote["run"], 'GITHUB_SHA="$REVISION" python3 scripts/qualify_release.py promote')
        # Both steps must retain the default success condition and fail on errors.
        for step in (gate, promote):
            self.assertEqual(set(step), {"name", "run"})
        script = gate["run"]
        # Substitute small fixtures for the two exact report hashes.
        reports = {
            "amd64": "388caae4abad93732698a24cb7079a91a47a5f4d87b4b1917167f806b949e2b7",
            "arm64": "8245e383fb48c8028ca211e1601093bf51feb98486afb14e68eff0f1a70a2e65",
        }
        for arch, checksum in reports.items():
            self.assertIn(checksum, script)
            script = script.replace(checksum, hashlib.sha256(arch.encode()).hexdigest())
        stub = """
git() {
    case "$*" in
        'ls-remote origin refs/tags/v0.8.0^{}') echo "$TAG" ;;
        'rev-parse HEAD:docker-bake.hcl') echo "$BLOB" ;;
        *) return 1 ;;
    esac
}
sha256sum() { shasum -a 256 "$@"; }
python3() { echo "$GITHUB_SHA $*" >> calls; }
"""
        for case in ("valid", "tag", "bake", "amd64", "arm64"):
            with self.subTest(case=case), tempfile.TemporaryDirectory() as tmp:
                inputs = Path(tmp) / download["with"]["path"]
                inputs.mkdir()
                for arch in reports:
                    (inputs / f"accepted-{arch}.json").write_text("wrong" if case == arch else arch)
                env = dict(os.environ, **job["env"], TAG="wrong" if case == "tag" else revision,
                           BLOB="wrong" if case == "bake" else "21604d32145f563be4416caba6619057cd98c6bd")
                commands = stub + script + "\n" + promote["run"]
                result = subprocess.run(["bash", "-ec", commands], cwd=tmp, env=env,
                                        capture_output=True, text=True)
                self.assertEqual(result.returncode == 0, case == "valid", result.stderr)
                calls = Path(tmp) / "calls"
                if case == "valid":
                    self.assertEqual(calls.read_text(), f"{revision} scripts/qualify_release.py promote\n")
                else:
                    self.assertFalse(calls.exists())

    def test_lookup_hashes_unmodified_index_bytes_without_platform_downloads(self):
        ref = "docker.io/driftsys/dock:core"
        raw = b'{ "schemaVersion": 2, "manifests": [] }\n'
        with patch.object(subprocess, "run") as call:
            call.return_value = subprocess.CompletedProcess([], 0, raw, b"")
            self.assertEqual(release.existing(ref), "sha256:" + hashlib.sha256(raw).hexdigest())
            call.assert_called_once_with([*release.INSPECT, "--raw", ref], capture_output=True)
            call.return_value = subprocess.CompletedProcess([], 1, b"", b"429 Too Many Requests")
            with self.assertRaisesRegex(RuntimeError, "429"):
                release.existing(ref)
            call.return_value = subprocess.CompletedProcess([], 1, b"", (ref + ": not found").encode())
            self.assertIsNone(release.existing(ref))

    def test_partial_versions_cannot_collide_with_android_aliases(self):
        for version in ("30", "37.2", "01.2.3", "1.2.3-dev"):
            with self.assertRaises(ValueError):
                release.version_key(version)

    def test_remote_tag_blocks_stale_retry_without_release_notes(self):
        with patch.object(release, "output", return_value="abc refs/tags/v1.10.0"):
            with self.assertRaises(RuntimeError):
                release.check_latest("1.9.9")

    def test_bake_isolates_both_architectures(self):
        for arch, count in (("amd64", 20), ("arm64", 16)):
            suffix = f"-candidate-1-2-{arch}"
            targets = release.bake("0.8.0", arch, suffix)
            self.assertEqual(len(targets), count)
            for target in targets.values():
                self.assertTrue(all(tag.endswith(suffix) for tag in target["tags"]))

    def test_android_aliases(self):
        for api in ("37", "37.2"):
            with patch.dict(os.environ, ANDROID_PLATFORM_VERSION=api):
                groups = release.aliases("0.8.0")
                self.assertIn(f"android-{api}", groups["android-debian"])
                self.assertIn("android-ndk-30", groups["android-ndk-debian"])

    def test_duplicate_alias_rejected(self):
        tags = [repo + ":core" + suffix for repo in release.REGISTRIES for suffix in ("", "-1.2.3")]
        with patch.object(release, "bake", return_value={"core": {"tags": tags}, "other": {"tags": tags}}):
            with self.assertRaisesRegex(RuntimeError, "conflicting aliases"):
                release.aliases("1.2.3")

    def test_platform_mismatch(self):
        expected = {"amd64": "sha256:" + "1" * 64}
        for actual in ({}, {"arm64": expected["amd64"]}, {"amd64": "sha256:" + "2" * 64}):
            with self.assertRaises(RuntimeError):
                release.require_platforms(actual, expected)

    def test_coverage_uses_tested_digest(self):
        ref = "example.invalid/dock@sha256:" + "a" * 64
        for target in ("rust", "rust-debian", "polyglot-debian"):
            with patch.object(release, "run") as run:
                release.suites(target, ref, "0.8.0")
                run.assert_any_call("bash", "tests/run-coverage.sh", ref)
                self.assertEqual(run.call_args_list[0].args[-1], ref)


    def test_partial_retry_promotes_only_after_all_indexes_match(self):
        child, index, proof, arm, arm_index, arm_proof = ["sha256:" + letter * 64 for letter in "abcdef"]
        records = {
            "accepted-amd64.json": dict(index=index, child=child, attestation=proof),
            "accepted-arm64.json": dict(index=arm_index, child=arm, attestation=arm_proof),
        }

        def read(path):
            return release.json.dumps(dict(version="1.2.3", revision="head",
                                           targets={"core": records[path.name]}))

        with (patch.dict(os.environ, GITHUB_SHA="head"),
              patch.object(release, "check_latest"),
              patch.object(release, "aliases", return_value={"core": ["core"]}),
              patch.object(release.Path, "read_text", autospec=True, side_effect=read),
              patch.object(release, "existing", return_value=index) as existing,
              patch.object(release, "platforms") as platforms,
              patch.object(release, "run") as run):
            valid = {"amd64": (child, proof), "arm64": (arm, arm_proof)}
            platforms.side_effect = [valid, {"amd64": child}]
            with self.assertRaises(RuntimeError):
                release.promote("1.2.3")
            run.assert_not_called()
            existing.side_effect = [None, index]
            platforms.side_effect = [dict(valid, arm64=(arm, proof))]
            with self.assertRaises(RuntimeError):
                release.promote("1.2.3")
            run.assert_not_called()
            primary, mirror = "sha256:" + "7" * 64, "sha256:" + "8" * 64
            existing.side_effect = [None, mirror, None, primary, mirror, None, primary, index, mirror]
            platforms.side_effect = [valid, valid, valid]
            release.promote("1.2.3")
            self.assertEqual(run.call_count, 3)
            repo = release.REGISTRIES[0]
            self.assertEqual(run.call_args_list[0].args, (
                *release.CREATE, "-t", repo + ":core-1.2.3", repo + "@" + index, repo + "@" + arm_index))
            self.assertEqual([call.args for call in run.call_args_list[1:]], [
                (*release.CREATE, "-t", registry + ":core", registry + "@" + verified)
                for registry, verified in zip(release.REGISTRIES, (primary, mirror))])

            existing.side_effect = [index, index, index, index, child, child]
            platforms.side_effect = [valid] * 4
            with self.assertRaisesRegex(RuntimeError, "Promotion failed"):
                release.promote("1.2.3")

    def test_retry_skips_only_matching_aliases_in_each_registry(self):
        primary, mirror = release.REGISTRIES
        first, second, proof, index, mirror_index = ["sha256:" + letter * 64 for letter in "abcde"]
        records = [json.dumps(dict(version="1.2.3", revision="head",
                   targets={"core": dict(index=index, child=child, attestation=proof)}))
                   for child in (first, second)]
        valid = {"amd64": (first, proof), "arm64": (second, proof)}
        stale = mirror + ":core-alpine"
        refs = {repo + ":" + name + suffix: digest
                for repo, digest in ((primary, index), (mirror, mirror_index))
                for name in ("core", "core-alpine") for suffix in ("", "-1.2.3")}
        refs[stale] = index

        def publish(*args):
            self.assertEqual(args, (*release.CREATE, "-t", stale, mirror + "@" + mirror_index))
            refs[stale] = mirror_index

        with (patch.dict(os.environ, GITHUB_SHA="head"),
              patch.object(release, "check_latest"),
              patch.object(release, "aliases", return_value={"core": ["core", "core-alpine"]}),
              patch.object(Path, "read_text", side_effect=records * 3),
              patch.object(release, "existing", side_effect=refs.__getitem__) as lookup,
              patch.object(release, "platforms", return_value=valid),
              patch.object(release, "run", side_effect=publish) as run):
            release.promote("1.2.3")
            run.assert_called_once()
            self.assertEqual({call.args[0] for call in lookup.call_args_list}, set(refs))
            run.reset_mock()
            release.promote("1.2.3")
            run.assert_not_called()

            refs[stale] = index
            run.side_effect = None
            with self.assertRaisesRegex(RuntimeError, "Promotion failed"):
                release.promote("1.2.3")
            run.assert_called_once_with(*release.CREATE, "-t", stale, mirror + "@" + mirror_index)

    def test_candidate_suffix_required_before_push(self):
        targets = {str(i): {"tags": ["repo:test-candidate-1-2-amd64"], "platforms": ["linux/amd64"]}
                   for i in range(20)}
        targets["19"]["tags"].append("repo:public")
        with patch.object(release, "output", side_effect=lambda *args, **kwargs: release.json.dumps(dict(target=targets))):
            with self.assertRaisesRegex(RuntimeError, "Unexpected candidate tag"):
                release.bake("1.2.3", "amd64", "-candidate-1-2-amd64")

            targets["19"]["tags"].clear()
            with self.assertRaisesRegex(RuntimeError, "Unexpected candidate tag"):
                release.bake("1.2.3", "amd64", "-candidate-1-2-amd64")
            targets["19"]["tags"] = ["repo:test-candidate-1-2-amd64"]
            targets["1"]["platforms"] = ["linux/arm64"]
            with self.assertRaisesRegex(RuntimeError, "Wrong platform"):
                release.bake("1.2.3", "amd64", "-candidate-1-2-amd64")
            del targets["1"]
            with self.assertRaisesRegex(RuntimeError, "Unexpected Bake target count"):
                release.bake("1.2.3", "amd64", "-candidate-1-2-amd64")

    def test_qualify_binds_mirror_revision_and_suites_to_child(self):
        index, child, attestation = ["sha256:" + letter * 64 for letter in "abc"]
        metadata = release.json.dumps({"core": {"containerimage.digest": index}})
        native = {"amd64": (child, attestation)}
        ref = release.REGISTRIES[0] + "@" + child
        with (patch.dict(os.environ, GITHUB_SHA="head", PLATFORM_SUFFIX="-candidate-1-2-amd64"),
              patch.object(release, "bake", return_value={"core": {}}),
              patch.object(release.Path, "read_text", return_value=metadata),
              patch.object(release, "platforms") as platforms,
              patch.object(release, "output", side_effect=["old", "head"]) as inspect,
              patch.object(release, "run") as run,
              patch.object(release, "suites") as suites,
              patch.object(release.Path, "write_text", autospec=True) as write):
            platforms.side_effect = [dict(native, arm64=(index, attestation))]
            with self.assertRaisesRegex(RuntimeError, "Platform mismatch"):
                release.qualify("1.2.3", "amd64")
            for mismatch in ((index, attestation), (child, index)):
                platforms.side_effect = [native, {"amd64": mismatch}]
                with self.assertRaisesRegex(RuntimeError, "Platform mismatch"):
                    release.qualify("1.2.3", "amd64")
            run.assert_not_called()
            platforms.side_effect = [native] * 4
            with self.assertRaisesRegex(RuntimeError, "Source mismatch"):
                release.qualify("1.2.3", "amd64")
            suites.assert_not_called()
            write.assert_not_called()
            release.qualify("1.2.3", "amd64")
            self.assertEqual([call.args[0] for call in platforms.call_args_list[-2:]], [
                "ghcr.io/driftsys/dock@" + index, "docker.io/driftsys/dock@" + index])
            run.assert_any_call("docker", "pull", "--platform", "linux/amd64", ref)
            self.assertEqual(inspect.call_args.args[-1], ref)
            suites.assert_called_once_with("core", ref, "1.2.3")
            self.assertEqual(str(write.call_args.args[0]), "accepted-amd64.json")
            self.assertEqual(release.json.loads(write.call_args.args[1]), {
                "version": "1.2.3", "revision": "head", "targets": {"core": {
                    "index": index, "child": child, "attestation": attestation}}})

    def test_newer_tag_stops_aliases_after_version_verification(self):
        first, second, proof, index, arm_index = ["sha256:" + letter * 64 for letter in "abcde"]

        def artifact(child, source):
            return release.json.dumps(dict(version="1.2.3", revision="head",
                targets={"core": dict(index=source, child=child, attestation=proof)}))

        valid = {"amd64": (first, proof), "arm64": (second, proof)}
        records = [artifact(first, index), artifact(second, arm_index)]
        with (patch.dict(os.environ, GITHUB_SHA="head"),
              patch.object(release, "check_latest", side_effect=[None, RuntimeError("stale")]),
              patch.object(release, "aliases", return_value={"core": ["core"]}),
              patch.object(release.Path, "read_text", side_effect=records),
              patch.object(release, "existing", side_effect=[None, None, None, index, None, arm_index]),
              patch.object(release, "platforms", return_value=valid) as platforms,
              patch.object(release, "run") as run):
            with self.assertRaisesRegex(RuntimeError, "stale"):
                release.promote("1.2.3")
            self.assertEqual([call.args for call in run.call_args_list], [
                (*release.CREATE, "-t", repo + ":core-1.2.3", repo + "@" + index, repo + "@" + arm_index)
                for repo in release.REGISTRIES])
            self.assertEqual([call.args[0] for call in platforms.call_args_list], [
                release.REGISTRIES[0] + "@" + index, release.REGISTRIES[1] + "@" + arm_index])

    def test_artifact_mismatch_blocks_writes(self):
        digest = "sha256:" + "1" * 64
        targets = {"core": dict(index=digest, child=digest, attestation=digest)}
        valid = dict(version="1.2.3", revision="head", targets=targets)
        for arch in ("amd64", "arm64"):
            for change in (dict(version="1.0.0"), dict(revision="old"), dict(targets={})):
                bad = dict(valid, **change)
                expected = f"Incomplete {arch}" if "targets" in change else "Unexpected qualification artifact"
                records = [bad, valid] if arch == "amd64" else [valid, bad]
                with (patch.dict(os.environ, GITHUB_SHA="head"),
                      patch.object(release, "check_latest"),
                      patch.object(release, "aliases", return_value={"core": ["core"]}),
                      patch.object(release.Path, "read_text", side_effect=list(map(release.json.dumps, records))),
                      patch.object(release, "existing", side_effect=AssertionError("unexpected registry access")),
                      patch.object(release, "run") as run):
                    with self.assertRaisesRegex(RuntimeError, expected):
                        release.promote("1.2.3")
                    run.assert_not_called()

    def test_registry_absence_requires_explicit_response(self):
        with patch.object(release.subprocess, "run") as run:
            run.return_value.returncode = 1
            run.return_value.stderr = b"ERROR: repo:tag: not found"
            self.assertIsNone(release.existing("repo:tag"))
            for error in ("unauthorized", "connection reset", "other: not found"):
                run.return_value.stderr = error.encode()
                with self.assertRaises(RuntimeError):
                    release.existing("repo:tag")

    def test_attestation_must_reference_tested_child(self):
        child = "sha256:" + "1" * 64
        proof = "sha256:" + "2" * 64
        items = [dict(platform=dict(os="linux", architecture="amd64"), digest=child)]
        with patch.object(release, "output", side_effect=lambda *args: release.json.dumps(
                dict(manifests=items))):
            with self.assertRaises(RuntimeError):
                release.platforms("ref")
            annotations = {"vnd.docker.reference.type": "attestation-manifest",
                           "vnd.docker.reference.digest": proof}
            items.append(dict(platform={}, annotations=annotations, digest=proof))
            with self.assertRaises(RuntimeError):
                release.platforms("ref")
            annotations["vnd.docker.reference.digest"] = child
            self.assertEqual(release.platforms("ref"), {"amd64": (child, proof)})

    def test_malformed_remote_tag_is_ignored(self):
        refs = "abc refs/tags/v01.2.3\ndef refs/tags/v1.2.3"
        with patch.object(release, "output", return_value=refs):
            release.check_latest("1.2.3")

    def test_invalid_build_inputs_stop_before_pull(self):
        index = "sha256:" + "a" * 64
        env = dict(GITHUB_SHA="head", PLATFORM_SUFFIX="-candidate-1-2-amd64")
        for metadata, error in (({}, KeyError), ({"containerimage.digest": "bad"}, ValueError),
                                ({"containerimage.digest": index}, KeyError)):
            with (patch.dict(os.environ, env),
                  patch.object(release, "bake", return_value={"core": {}}),
                  patch.object(release.Path, "read_text",
                               return_value=release.json.dumps({"core": metadata})),
                  patch.object(release, "platforms", return_value={"arm64": (index, index)}),
                  patch.object(release, "run") as run):
                with self.assertRaises(error):
                    release.qualify("1.2.3", "amd64")
                run.assert_not_called()

    def test_failed_suite_cannot_produce_acceptance(self):
        index = "sha256:" + "a" * 64
        env = dict(GITHUB_SHA="head", PLATFORM_SUFFIX="-candidate-1-2-amd64")
        metadata = release.json.dumps({"core": {"containerimage.digest": index}})
        with (patch.dict(os.environ, env),
              patch.object(release, "bake", return_value={"core": {}}),
              patch.object(release.Path, "read_text", return_value=metadata),
              patch.object(release, "platforms", return_value={"amd64": (index, index)}),
              patch.object(release, "output", return_value="head"),
              patch.object(release, "run"),
              patch.object(release, "suites", side_effect=RuntimeError("test failed")),
              patch.object(release.Path, "write_text", autospec=True) as write):
            with self.assertRaisesRegex(RuntimeError, "test failed"):
                release.qualify("1.2.3", "amd64")
            write.assert_not_called()


if __name__ == "__main__":
    unittest.main()
