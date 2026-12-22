# Archer C5 v4 — automatic firmware updates

This branch is the dedicated automation track for the TP-Link Archer C5 v4.

## Protected reference builds

- **Known-good build #38**: firmware source commit `8fc08f2568e7cadf51eb295d3bf331a47d341a3c` from `Jon-Smou/padavan-ng`, branch `feature/tgwsproxy-native-ui`.
- **Personal fallback build #11**: builder branch `build/tl-c5-v4-nfqws2-lean`, source commit `2d16f9c0ff307db6ab6ef61d4605c67f68df6c37`.

Do not rewrite, delete, or use either reference as a work branch. All automatic-update work belongs here.

## Intended automation

1. Poll stable releases of TG WS Proxy and the NFQWS2/zapret2 source used by this firmware.
2. Resolve each release tag to an immutable commit and record both versions and hashes.
3. Verify that the Padavan integration patches apply cleanly and that packaging/configuration tests pass.
4. Build the Archer C5 v4 image from the pinned #38 firmware source, incorporating only validated component updates.
5. Publish the firmware image, SHA-256 checksum, and a build-info manifest only after every required job succeeds.

The workflow must never flash a router. Installation remains a manual download and firmware flash.

## Safety rule

A newer upstream version is not automatically considered compatible. If the NFQWS2 patch no longer applies cleanly, upstream build inputs changed unexpectedly, or any test fails, stop the pipeline and do not publish a firmware release.
