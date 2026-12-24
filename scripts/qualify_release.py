"""Qualify native Bake outputs and promote only verified image indexes."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

REGISTRIES = ("ghcr.io/driftsys/dock", "docker.io/driftsys/dock")
INSPECT = ("docker", "buildx", "imagetools", "inspect")
CREATE = ("docker", "buildx", "imagetools", "create")
SINGLE_ARCH = {"lint", "lint-debian", "pages", "pages-debian"}


def output(*args, **env):
    return subprocess.check_output(args, text=True, env={**os.environ, **env}).strip()


def run(*args, **env):
    subprocess.run(args, check=True, env={**os.environ, **env})


STABLE = re.compile(r"(?:0|[1-9][0-9]*)(?:\.(?:0|[1-9][0-9]*)){2}")


def version_key(version):
    if not STABLE.fullmatch(version):
        raise ValueError(f"Expected a stable release version, got {version}")
    return tuple(map(int, version.split(".")))


def check_latest(version):
    current = version_key(version)
    refs = output("git", "ls-remote", "--tags", "--refs", "origin", "v*")
    tags = [line.split()[1].removeprefix("refs/tags/v") for line in refs.splitlines()]
    stable = [version_key(tag) for tag in tags if STABLE.fullmatch(tag)]
    if not stable or max(stable) != current:
        raise RuntimeError(f"Refusing stale or missing release {version}")


def bake(version, arch, suffix):
    version_key(version)
    groups = ["default"] if arch == "amd64" else ["multiarch", "debian"]
    config = output("docker", "buildx", "bake", "--print", *groups,
                    VERSION=version, PLATFORMS=f"linux/{arch}", PLATFORM_SUFFIX=suffix)
    targets = json.loads(config)["target"]
    if len(targets) != {"amd64": 20, "arm64": 16}[arch]:
        raise RuntimeError("Unexpected Bake target count")
    for name, target in targets.items():
        tags = target["tags"]
        if not tags or any(not tag.endswith(suffix) for tag in tags):
            raise RuntimeError(f"Unexpected candidate tag for {name}")
        if target["platforms"] != [f"linux/{arch}"]:
            raise RuntimeError(f"Wrong platform for {name}")
    return targets


def aliases(version):
    result = {}
    seen = set()
    for name, target in bake(version, "amd64", "").items():
        tags = set(target["tags"])
        names = {tag.split(":")[1] for tag in tags if not tag.endswith("-" + version)}
        expected = {f"{registry}:{alias}{suffix}" for registry in REGISTRIES
                    for alias in names for suffix in ("", "-" + version)}
        if not names or tags != expected or seen.intersection(tags):
            raise RuntimeError(f"Missing or conflicting aliases for {name}")
        seen.update(tags)
        result[name] = sorted(names)
    return result


def digest(value):
    if not re.fullmatch(r"sha256:[0-9a-f]{64}", value):
        raise ValueError(f"Invalid digest {value}")
    return value


def platforms(ref):
    index = json.loads(output(*INSPECT, "--raw", ref))
    found = {}
    attested = {}
    for item in index["manifests"]:
        platform = item["platform"]
        if item.get("annotations", {}).get("vnd.docker.reference.type") == "attestation-manifest":
            subject = digest(item["annotations"]["vnd.docker.reference.digest"])
            if subject in attested:
                raise RuntimeError(f"Duplicate attestation in {ref}")
            attested[subject] = digest(item["digest"])
            continue
        arch = platform["architecture"]
        if platform["os"] != "linux" or arch in found:
            raise RuntimeError(f"Unexpected platform in {ref}")
        found[arch] = digest(item["digest"])
    if not found or set(found.values()) != set(attested):
        raise RuntimeError(f"Missing or unexpected attestations in {ref}")
    return {arch: (child, attested[child]) for arch, child in found.items()}


def require_platforms(actual, expected):
    if actual != expected:
        raise RuntimeError(f"Platform mismatch: {actual} expected {expected}")


def suites(target, ref, version):
    run("bash", "tests/run.sh", target, ref, EXPECTED_DOCK_VERSION=version)
    if target in {"rust", "rust-debian", "polyglot-debian"}:
        run("bash", "tests/run-coverage.sh", ref)


def qualify(version, arch):
    metadata = json.loads(Path("bake-metadata.json").read_text())
    accepted = {}
    for target in bake(version, arch, os.environ["PLATFORM_SUFFIX"]):
        index = digest(metadata[target]["containerimage.digest"])
        source = f"{REGISTRIES[0]}@{index}"
        native = platforms(source)
        child, attestation = native[arch]
        require_platforms(native, {arch: (child, attestation)})
        require_platforms(platforms(f"{REGISTRIES[1]}@{index}"), native)
        ref = f"{REGISTRIES[0]}@{child}"
        run("docker", "pull", "--platform", f"linux/{arch}", ref)
        label = output("docker", "image", "inspect", "--format",
                       '{{ index .Config.Labels "org.opencontainers.image.revision" }}', ref)
        if label != os.environ["GITHUB_SHA"]:
            raise RuntimeError(f"Source mismatch on {target}")
        suites(target, ref, version)
        run("docker", "image", "rm", ref)
        accepted[target] = {"index": index, "child": child, "attestation": attestation}
    record = dict(version=version, revision=os.environ["GITHUB_SHA"], targets=accepted)
    Path(f"accepted-{arch}.json").write_text(json.dumps(record, indent=2))


def existing(ref):
    # Formatted inspection also downloads platform manifests on Docker Hub.
    result = subprocess.run([*INSPECT, "--raw", ref], capture_output=True)
    if result.returncode == 0:
        return "sha256:" + hashlib.sha256(result.stdout).hexdigest()
    error = result.stderr.decode(errors="replace")
    if "manifest unknown" in error.lower() or ref + ": not found" in error:
        return None
    raise RuntimeError(error)


def promote(version):
    check_latest(version)
    groups = aliases(version)
    records = {}
    for arch in ("amd64", "arm64"):
        data = json.loads(Path(f"accepted-{arch}.json").read_text())
        if data["version"] != version or data["revision"] != os.environ["GITHUB_SHA"]:
            raise RuntimeError("Unexpected qualification artifact")
        expected = set(groups) if arch == "amd64" else set(groups) - SINGLE_ARCH
        if set(data["targets"]) != expected:
            raise RuntimeError(f"Incomplete {arch} qualification")
        records[arch] = data["targets"]

    pending = []
    promotions = []
    for target, names in groups.items():
        tested = {arch: rows[target] for arch, rows in records.items() if target in rows}
        expected = {arch: (digest(row["child"]), digest(row["attestation"]))
                    for arch, row in tested.items()}
        for registry in REGISTRIES:
            sources = [registry + "@" + digest(row["index"]) for row in tested.values()]
            for name in names:
                alias = f"{registry}:{name}"
                tag = f"{alias}-{version}"
                index = existing(tag)
                if index:
                    require_platforms(platforms(f"{registry}@{index}"), expected)
                pending.append((alias, tag, registry, sources, expected, index))

    # Check every existing version before filling any gaps on a retry.
    for alias, tag, registry, sources, expected, previous in pending:
        if previous is None and existing(tag) is None:
            run(*CREATE, "-t", tag, *sources)
        index = existing(tag)
        if not index or (previous and previous != index):
            raise RuntimeError(f"Missing or changed {tag}")
        pinned = f"{registry}@{index}"
        require_platforms(platforms(pinned), expected)
        print(tag, pinned, flush=True)
        promotions.append((alias, pinned))
    check_latest(version)
    for alias, pinned in promotions:
        expected_index = pinned.split("@")[1]
        if existing(alias) == expected_index:
            continue
        run(*CREATE, "-t", alias, pinned)
        if existing(alias) != expected_index:
            raise RuntimeError(f"Promotion failed for {alias}")


if __name__ == "__main__":
    release = os.environ["VERSION"]
    mode = sys.argv[1]
    if mode == "prepare":
        check_latest(release)
        bake(release, sys.argv[2], os.environ["PLATFORM_SUFFIX"])
    elif mode == "qualify":
        qualify(release, sys.argv[2])
    elif mode == "promote":
        promote(release)
    else:
        raise ValueError(mode)
