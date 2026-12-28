# Google's Cast certificates

What the cast agent checks a device against. Read by `../device_auth.rs` and
`../revocation.rs`.

| File | What it is | From |
| --- | --- | --- |
| `cast_root_ca.crt` | Cast Root CA | [Open Screen](https://chromium.googlesource.com/openscreen), `cast/common/certificate/cast_root_ca_cert_der-inc.h` |
| `eureka_root_ca.crt` | Eureka Root CA, for older devices | Open Screen, `cast/common/certificate/eureka_root_ca_der-inc.h` |
| `cast_crl_root_ca.crt` | Cast CRL Root CA, which signs the revocation lists | Open Screen, `cast/common/certificate/cast_crl_root_ca_cert_der-inc.h` |
| `revoked.crl` | The revocation list Chromium bundles (August 2023) | [Chromium](https://source.chromium.org/), `components/media_router/common/providers/cast/certificate/cast_fallback_crl.h` |

The bytes are Google's, only taken out of the C headers. Those are under the
BSD-3-Clause license in [`LICENSE`](LICENSE).

The roots' SHA-256 digests are written down in
[docs/design/cast-agent.md](../../../../../docs/design/cast-agent.md) and
checked by `the_pinned_roots_are_google_s` in `../device_auth_test.rs`. A
change here changes which devices Linthra trusts, so it needs the new digests
in all of those and a source for them that isn't the same download.
