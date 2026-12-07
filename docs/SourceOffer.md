# GPLv3 source offer

Cairnet is distributed under the GNU General Public License v3.0 (GPLv3). The
full license text is in [`LICENSE`](../LICENSE); the upstream copyright notice
is in [`NOTICE`](../NOTICE). Upstream attribution and the change summary are in
[`ATTRIBUTION.md`](../ATTRIBUTION.md) and `RELAY.md`.

This file describes how the corresponding source is made available to anyone
who receives a Cairnet binary (TestFlight, App Store, or a direct IPA).

## Corresponding source repository

The corresponding source is this public repository:

```text
https://github.com/fisheryu3583/relay
```

- Cairnet version: `1.0.0 (11)`
- Source baseline: the `m4` release commit for `1.0.0 (11)`; the public `main`
  README records the exact SHA.
- The repository name `relay` is historical. The product name is Cairnet.

No separate source archive is required: this repository is the source offer.
If a binary is distributed from another location, link to this repository in
the TestFlight test information, the App Store support page, or the download
page.

The repository must remain publicly accessible for at least three years after
the last distribution of the corresponding binary, or for the period required
by GPLv3. Do not force-push or delete the release history.

## What the repository contains

- the app source (Swift, Xcode project, tests in `M0`–`M4`, docs)
- `LICENSE` (full GPLv3 text)
- `NOTICE` (upstream copyright notice)
- `ATTRIBUTION.md`
- `RELAY.md` (historical filename; contents describe Cairnet)
- `docs/SourceOffer.md`
- `Frameworks/Runestone` as a pinned Git submodule

It intentionally excludes build products and local/private data:

- `build/`, `evidence/`
- `Libbox.xcframework` (prebuilt binary; see corresponding source below)
- `.build/`, `idb-*`, `DerivedData`, `xcuserdata`, `.DS_Store`
- `.git/` and submodule Git metadata
- subscription URLs, node credentials, device identifiers, and IP addresses

## Corresponding source for Libbox / sing-box

`Libbox.xcframework` is a prebuilt GPLv3 component. Its corresponding source is
the upstream **sing-box** source at tag `v1.14.8`, commit `b557656`:

```text
https://github.com/SagerNet/sing-box/tree/v1.14.8
```

Build notes, gomobile version, and the Libbox build flow are in
[`docs/M0.md`](M0.md). If you rebuild Libbox yourself, keep the exact sing-box
source and any local patches alongside the Cairnet source.

The upstream Apple client source is:

```text
https://github.com/SagerNet/sing-box-for-apple
```

The Runestone submodule source is:

```text
https://github.com/nekohasekai/Runestone
```

## Building the app from source

Requirements and exact commands are in:

- [`docs/M0.md`](M0.md) — Xcode, Libbox, signing, first build
- [`docs/M4.md`](M4.md) — M4 app flow, DNS/TUN config, self-test
- [`docs/TestFlight.md`](TestFlight.md) — archive/export and TestFlight
  delivery
- `Frameworks/Runestone` — pinned editor dependency

The app project expects a `Libbox.xcframework` at the repository root. Build it
from the sing-box v1.14.8 source using the steps in `docs/M0.md`, or use the
prebuilt framework from the same upstream version.

## What recipients may do

Under GPLv3, recipients of a Cairnet binary may:

- run the program for any purpose
- study and modify the source
- redistribute copies
- distribute modified versions under GPLv3

Cairnet does not add restrictions beyond GPLv3 for the GPL-covered code. The
Cairnet name and any branding are not granted as trademarks; redistributions
should make clear which changes they made.

## No user data in the source offer

This repository contains no subscription URLs, tokens, node passwords, UUIDs,
device identifiers, or real user data. Test fixtures use fake credentials. The
app stores user subscription data in the App Group on the user's device; it is
not part of the source repository.
