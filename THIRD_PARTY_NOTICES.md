# Third-Party Notices & Licensing

## AfuDesk Licensing Model

- **Original AfuDesk source files** (`rust/src/**`, `app/lib/**`, etc.): Licensed under the MIT License (see [`LICENSE-MIT`](./LICENSE-MIT)).
- **Distributed Game Mode binaries** (`AfuDesk-android.apk`, `AfuDesk-windows-x64.zip` once GPL-3.0 Game Mode components are embedded in Aşama 2.1–2.3): Distributed as a whole under the **GNU General Public License v3.0 (GPL-3.0)** in accordance with GPL-3.0 Sections 4, 5, and 6.
- **Corresponding Source (GPL-3.0 §6):** Each GitHub Release (`vX.Y.Z`) incorporating GPL-3.0 components will publish the complete corresponding source archives (AfuDesk source, packaged Sunshine and Moonlight Qt sources, patches, and build instructions) directly as release assets.
- **Proprietary SDK removal (Aşama 2.0):** `com.google.android.gms:play-services-auth`, `androidx.credentials:credentials-play-services-auth`, and `com.google.android.libraries.identity.googleid:googleid` were removed from the Android build in Aşama 2.0 and replaced with open-source OAuth 2.0 + PKCE (`S256`) using `androidx.browser:browser` (Custom Tabs).

---

## Active Core & Android Components

| Component | Version / Ref | License | Source / URL |
|---|---|---|---|
| Flutter SDK | 3.44.9 | BSD-3-Clause | https://github.com/flutter/flutter |
| AndroidX Browser (Custom Tabs) | 1.8.0 | Apache-2.0 | https://developer.android.com/jetpack/androidx/releases/browser |
| iroh | (see `rust/Cargo.lock`) | MIT OR Apache-2.0 | https://github.com/n0-computer/iroh |
| tokio | (see `rust/Cargo.lock`) | MIT | https://github.com/tokio-rs/tokio |
| ring | (see `rust/Cargo.lock`) | ISC / OpenSSL-style | https://github.com/briansmith/ring |
| rustls | (see `rust/Cargo.lock`) | Apache-2.0 OR ISC OR MIT | https://github.com/rustls/rustls |
| webpki-roots | (see `rust/Cargo.lock`) | MPL-2.0 / CDLA-Permissive-2.0 (per Cargo.lock) | https://github.com/rustls/webpki-roots |
| vigem-client | (see `rust/Cargo.lock`) | MIT | https://github.com/ViGEm/vigem-client-rs |
| ViGEmBus Driver (optional Windows runtime install) | v1.22.0 | BSD-3-Clause | https://github.com/nefarius/ViGEmBus |

---

## Planned Game Mode Components (Aşama 2.1 – 2.3)

The following third-party components are scheduled for embedding in subsequent Game Mode stages (2.1 Android client, 2.2 Windows host, 2.3 Windows client) and are documented here as part of the Aşama 2.0 licensing baseline:

| Component | Planned Version / Tag | License | Source / URL |
|---|---|---|---|
| Moonlight Android (streaming / JNI / MediaCodec / virtual controller layer) | `v12.2` | GPL-3.0 | https://github.com/moonlight-stream/moonlight-android |
| Moonlight Common C | `v12.2` submodule commit | GPL-3.0 | https://github.com/moonlight-stream/moonlight-common-c |
| Moonlight Qt (Windows embedded client) | `v6.2.0` | GPL-3.0 | https://github.com/moonlight-stream/moonlight-qt |
| LizardByte Sunshine (Windows embedded host) | `v2026.914.233613` | GPL-3.0 | https://github.com/LizardByte/Sunshine |
| FFmpeg (via Sunshine / Moonlight Qt) | Bundled with upstream release | LGPL-2.1+ / GPL-2.0+ (GPL-3.0 combined) | https://ffmpeg.org/ |
| Opus (via Moonlight / Sunshine) | Bundled with upstream release | BSD-3-Clause | https://opus-codec.org/ |
| ENet (via moonlight-common-c) | Bundled with upstream release | MIT | http://enet.bespin.org/ |
| OpenSSL | 3.x (via Moonlight / Sunshine) | Apache-2.0 | https://www.openssl.org/ |
| BouncyCastle (`bcprov-jdk18on`, `bcpkix-jdk18on`) | 1.85.2 / 1.85 | MIT | https://www.bouncycastle.org/ |
| OkHttp | 5.5.0 | Apache-2.0 | https://square.github.io/okhttp/ |
| jcodec | 0.2.5 | BSD-2-Clause | https://github.com/jcodec/jcodec |
