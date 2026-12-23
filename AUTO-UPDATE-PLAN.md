# Archer C5 v4 — automatic NFQWS2 and zapret2 updates

This branch is the dedicated automation track for the TP-Link Archer C5 v4.

## Protected reference firmware

- **Known-good Build #90**: source commit `b5fc54d1f9fbdd63a297136aaf3dd8a4c3caf133` from `Jon-Smou/padavan-ng`, branch `feature/archer-c5-v4-russia-doh-dot`.
- Build #90 is a protected reference. Automation must never rewrite or modify its source branch or firmware artifact.

## Scope

The automation tracks and updates only:
1. **zapret2** — stable upstream release version.
2. **NFQWS2-Keenetic** — stable upstream release version and immutable source commit used for runtime blobs.

TG WS Proxy is explicitly out of scope. The workflow must not download, compile, package, configure, publish, or track TG WS Proxy in any form.

## Update process

1. The scheduled watcher on the default branch checks stable releases of zapret2 and NFQWS2-Keenetic.
2. It resolves the NFQWS2 release tag to an immutable 40-character commit and compares both components with `upstream.lock`.
3. If either component changes, it dispatches the firmware workflow on this branch with the candidate versions and pinned NFQWS2 commit.
4. The build starts from the exact Build #90 Padavan source commit and the pinned toolchain.
5. The preparation script updates the zapret2 source version, applies the maintained NFQWS2 integration patch, and downloads the required runtime blobs from the immutable NFQWS2 commit.
6. The full Archer C5 v4 firmware build and flash-partition size check must pass before publishing firmware, SHA-256 checksum, and build manifest.
7. Only after a successful build does the workflow advance `upstream.lock`.

## Safety rules

- Never flash a router automatically. Firmware installation remains a manual user action.
- Never change the protected Build #90 source branch or its commit.
- Never publish if the NFQWS2 patch is missing, a runtime blob fails its size check, the firmware build fails, or the image exceeds the flash partition.
- A release update is a build candidate, not an automatic assertion of runtime compatibility. Test the resulting firmware on the router before treating it as a new known-good baseline.
- Do not include TG WS Proxy or any updater related to it.

## Files

- `variables`: exact Padavan Build #90 source commit and toolchain URL.
- `upstream.lock`: last successfully built zapret2 and NFQWS2 versions/commit.
- `pre-build.sh`: only NFQWS2 and zapret2 preparation.
- `.github/workflows/archer-c5-build.yml`: manual/automated firmware build and release.
- `.github/workflows/watch-upstream.yml` on `main`: scheduled upstream release watcher.
