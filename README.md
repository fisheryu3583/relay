# Cairnet

Cairnet is a personal iOS client fork of
[SagerNet/sing-box-for-apple](https://github.com/SagerNet/sing-box-for-apple),
built on the **sing-box** core. It is licensed under **GPL-3.0**; the full
license text is in [`LICENSE`](LICENSE) and the upstream copyright notice is in
[`NOTICE`](NOTICE).

- App version: `1.0.0 (16)`
- App Store / TestFlight app record: `Cairnet VPN`
- Phone home-screen display name: `Cairnet`
- Source baseline: commit `bbe5e40e2e06f72507dff2fe291af7b912d33a8c`
- This repository is the corresponding source for Cairnet `1.0.0 (16)`:
  <https://github.com/fisheryu3583/relay>
- Build and archive instructions: [`docs/TestFlight.md`](docs/TestFlight.md),
  [`docs/M0.md`](docs/M0.md)
- `Frameworks/Runestone` is a Git submodule; clone with `--recursive` or run
  `git submodule update --init --recursive`
- Modification overview: [`RELAY.md`](RELAY.md) (filename retained from the
  historical repository name)
- Upstream attribution: [`ATTRIBUTION.md`](ATTRIBUTION.md), [`NOTICE`](NOTICE)
- Source offer: [`docs/SourceOffer.md`](docs/SourceOffer.md)

The repository name `relay` is historical. The product was renamed from Relay
to Cairnet in `1.0.0 (11)`; the Bundle ID remains
`com.fjck375b5k.sfibox`.

Cairnet adds a one-URL import and connect flow, subscription/node management,
subscription QR sharing and camera scanning, 11-language switching with RTL,
Shadowrocket-style route modes, DNS/TUN handling, an external-network
self-test, and App Store-facing settings on top of the upstream client. The
app does not ship subscription URLs, node credentials, or user data; users
configure their own subscriptions. The repository contains no build products,
device identifiers, or real subscription data.

---

# sing-box-for-apple

Experimental iOS/macOS/tvOS client for sing-box, the universal proxy platform.

## Documentation

[SFI](https://sing-box.sagernet.org/installation/clients/sfi/) | [SFM](https://sing-box.sagernet.org/installation/clients/sfm/)

## License

```
Copyright (C) 2022 by nekohasekai <contact-sagernet@sekai.icu>

This program is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

This program is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with this program. If not, see <http://www.gnu.org/licenses/>.
```
