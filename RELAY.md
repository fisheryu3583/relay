# Cairnet modifications

Cairnet is a personal iOS client fork of
[SagerNet/sing-box-for-apple](https://github.com/SagerNet/sing-box-for-apple).
This file summarizes the changes in Cairnet `1.0.0 (16)`, whose source baseline
is commit `215c29bfe00052651f1d603a335314a5415b8c0c`. The file name and repository name `relay` are
retained from the project's historical name.

## License

Cairnet is distributed under the **GNU General Public License v3.0**. See
[`LICENSE`](LICENSE) for the full license text and [`NOTICE`](NOTICE) for the
upstream copyright notice. Upstream copyright notices remain in their source
files and repositories.

## What Cairnet adds

- **M0 — build and signing**: restored a buildable/signable iOS target set,
  trimmed unavailable entitlements (iCloud, multicast, and similar), and
  documented the development, Libbox, and signing setup.
- **M1 — subscriptions**: one-URL subscription import; Base64, Clash, and
  sing-box parsing; node filtering; sidecar metadata; generated sing-box
  configurations.
- **M2 — route modes**: Shadowrocket-style Rules / Global / Direct modes,
  mode persistence, and rule conversion.
- **M3 — settings**: App Store-facing settings cleanup and GPL/upstream
  attribution in the About screen.
- **M4 — connection flow**: one-URL import and connect; DNS hijack/DoH and
  sniff routing; TUN inbound with `auto_route`; home external-network
  self-test with domain, IP, and exit-IP probes; diagnostic log export;
  node-selection and subscription refresh fixes.
- **1.0.0 (11) — Cairnet rebrand**: renamed the product from Relay to
  Cairnet across the display name, UI copy, extensions, widget, share sheet,
  file provider, service identifiers, user agent, and About text. The Bundle
  ID remains `com.fjck375b5k.sfibox`; `CFBundleName` remains `sing-box`.
- **1.0.0 (14) — validation fix**: removed the non-displaying
  ActionExtension from the app bundle, kept the target in the project, and
  unified the main app plus all five embedded extensions at iOS 16.0. The
  archive/IPA contain Intents, Extension, FileProvider, Share, and Widget
  only.
- **1.0.0 (15) — subscription QR**: added subscription URL QR sharing
  (CoreImage, correction level M, white background), copy/system share, a
  camera scanner on the import page, `cairnet://`/`relay://`/`sing-box://`
  URL extraction, and camera permission localization.
- **1.0.0 (16) — language switching**: added a Settings language picker with
  Follow System plus English, Simplified/Traditional Chinese, Spanish,
  Brazilian Portuguese, French, German, Italian, Russian, Arabic, and Persian;
  the choice is stored in `AppleLanguages`. Localized 705 keys across 10
  translated languages, including the 1.0.0 (15) QR/scan copy, with RTL-safe
  layouts and a localized camera permission string.

Detailed change notes are in [`docs/M0.md`](docs/M0.md) through
[`docs/M4.md`](docs/M4.md). Build and archive instructions are in
[`docs/M0.md`](docs/M0.md) and [`docs/TestFlight.md`](docs/TestFlight.md).

## Upstream components

- **sing-box-for-apple** — upstream Apple client baseline commit `1f7f6b9`
  (sing-box 1.14.8). GPLv3.
- **sing-box / Libbox** — tag `v1.14.8`, commit `b557656`. GPLv3. The
  `Libbox.xcframework` binary is not committed; build it from the upstream
  source using [`docs/M0.md`](docs/M0.md).
- **Runestone** — pinned Git submodule at commit `baeb3cb`. See
  [`Frameworks/Runestone`](Frameworks/Runestone) and its license.

## Corresponding source

This public repository is the corresponding source for Cairnet binaries:

```text
https://github.com/fisheryu3583/relay
```

It must remain publicly accessible for at least three years after the last
distribution of the corresponding binary, or for the period required by
GPLv3. See [`docs/SourceOffer.md`](docs/SourceOffer.md).

## User data

The repository contains no subscription URLs, tokens, node credentials,
device identifiers, or real user data. Test fixtures use fake credentials.
The app stores user subscription data in the App Group on the user's device;
it is not part of this repository.
