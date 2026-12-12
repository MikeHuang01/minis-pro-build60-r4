# Minis Pro 1.8.0 build 60 — original r2 package and clean source snapshot

This source snapshot is the public OpenMinis/minis-ci-build build-60 source state **without** the separately developed msgIdx/blockIdx correction and without the ActionBar patch. The Swift `ToolDocCatalog` condition is intentionally left as present in the build-60 CI feature patch. This bundle is paired with the original `v1.8.0-build60-r2` IPA, not the r2+workfix derivative.

## What is included

- Complete public OpenMinis 1.15 source tree, patched with the build-60 `minis-ci-build` feature patch.
- The CI App Group fallback and iSH JIT patch/source inputs, with the corresponding iSH ARM64 and proot source snapshots.
- The original r2 release binary patcher, verifier, icons, entitlements, and reverse-engineering notes under `r2-original-release-patches/`.
- Source/provenance record in `SOURCE-MANIFEST.json`.

## Explicit exclusions

- No `work-index-msgidx.patch` or `apply_work_index_fix.py`.
- No ActionBarReborn paste recovery patch.
- No r2+workfix output IPA.

## Source/binary boundary

The full app source is the available OpenMinis/build-60 CI source tree. The r2-specific folder-delete and AirDrop changes were released as machine-code patches and code caves; the r2 project does not provide the matching full Swift/Xcode source. The included r2 patcher documents those binary edits. The IPA paired with this snapshot is the original r2 release asset, byte-for-byte, not a newly compiled IPA from this source tree.

## Build/version

The source project reports `CFBundleShortVersionString=1.8.0`, `CFBundleVersion=7`. The external r2 release is named build60-r2, but its IPA metadata is 1.8.0 (7); see the manifest for the exact asset hash.
