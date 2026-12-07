# Attribution and GPLv3 notice

Cairnet is a modified GPLv3 derivative of **sing-box-for-apple** and uses the
**sing-box** core through Libbox.

## Upstream projects

- **sing-box-for-apple** (Apple client source)
  - Repository: https://github.com/SagerNet/sing-box-for-apple
  - Baseline used by this fork: commit `1f7f6b9` (the sing-box 1.14.8 app
    baseline; see `docs/M0.md`)
  - License: GNU General Public License v3.0
- **sing-box** (core and Libbox)
  - Repository: https://github.com/SagerNet/sing-box
  - Version: tag `v1.14.8`, commit `b557656`
  - License: GNU General Public License v3.0
- **Runestone** (source editor dependency)
  - Repository: https://github.com/nekohasekai/Runestone
  - Submodule commit: `baeb3cb`
  - License: see the Runestone repository and the bundled license notices

The full GPLv3 text is in [`LICENSE`](LICENSE); the upstream copyright notice
is in `NOTICE`. Copyright notices of the upstream projects remain in their
source files and repositories.

## Modifications in this fork

This fork adds the Cairnet product layer on top of the upstream client:

- **M0**: restored a buildable/signable iOS target set, trimmed unavailable
  entitlements (iCloud, multicast, etc.), and documented the development and
  signing setup.
- **M1**: subscription URL import, Base64/Clash/sing-box parsing, node
  filtering, sidecar metadata, and generated sing-box configs.
- **M2**: Shadowrocket-style global route modes (Rules / Global / Direct),
  mode persistence, and rule conversion.
- **M3**: App Store-facing settings cleanup and GPL/upstream attribution in
  the About screen.
- **M4**: one-URL import and connect flow; DNS hijack/DoH and sniff routing;
  TUN inbound with `auto_route`; home external-network self-test with
  domain/IP/exit-IP probes; diagnostic log export; node-selection and
  subscription refresh fixes.
- **1.0.0 (11)**: rebranded the app from Relay to Cairnet (display name, UI
  copy, widget/share/file-provider names, service identifiers, user agent,
  and About text). Bundle ID remains `com.fjck375b5k.sfibox`.

Detailed change notes are in `docs/M0.md` through `docs/M4.md`.

## Source offer

The complete corresponding source is at
<https://github.com/fisheryu3583/relay>, with build notes in
[`docs/SourceOffer.md`](docs/SourceOffer.md). No user subscription URLs,
tokens, node credentials, or real device data are part of the source offer.
