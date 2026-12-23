# Qualify release images before promotion

The release must test the actual image digests produced by a fresh native Bake
graph for each architecture. Retain the 20 amd64 and 16 arm64 variants, the
existing aliases and attestations. Run the image suite and metadata check
against each platform digest, plus offline Rust coverage where applicable. Both
registries must expose identical runnable platform digests.

For the build jobs, use PLATFORM_SUFFIX to append -candidate-RUN-ATTEMPT-ARCH to
every Bake tag in both registries. Verify the resolved tag list before push.
Generate the public alias list separately from the unmodified Bake definition.
Restrict retries to failed jobs and persist accepted references across attempts
in the same run.

Use the Bake metadata file as the source of immutable index references. Store
the verified index and platform digests in one artifact per architecture. Only
after both jobs pass may the merge job create versioned indexes. Reject
conflicting version tags. Verify every versioned index before updating any
floating alias. Check for newer releases before promotion and serialize tag
workflows. Retry a failed promotion by rerunning failed jobs with the original
artifacts. A partial failure may leave some tags published. Reuse matching tags
and stop on conflicts. Require a new version after a conflicting rebuild.

Accept stable vMAJOR.MINOR.PATCH tags only. Reject partial versions such as v30
and v37.2 before pushing. Require disjoint versioned and floating aliases. Under
workflow serialization, check the highest stable tag on origin before promotion.
This protects a newer promotion even if release notes failed.
