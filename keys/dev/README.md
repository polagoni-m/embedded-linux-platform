# DEV KEYS, NOT SECRET

**Every private key in this directory is published on purpose. They are
development keys for the QEMU demo only. Anyone can sign images with them,
so they provide no security. Never use them for anything else.**

| File | Purpose |
|---|---|
| `elp-dev.key`, `elp-dev.crt` | RSA-2048 key that signs the FIT configuration (`sha256,rsa2048`). `mkimage -K` copies the public half into U-Boot's control DTB with `required = "conf"`. |
| `ota/ca.cert.pem` | OTA keyring installed on the target as `/etc/elp-ota/keyring.pem`. |
| `ota/ca.key.pem` | Key of that dev CA (kept only so the signer certificate can be reissued). |
| `ota/dev.cert.pem`, `ota/dev.key.pem` | Signer certificate and key for OTA bundle manifests (CMS), issued by the dev CA. |

They were generated with `openssl` (see `scripts/gen_dev_keys.sh`).
A real product keeps signing keys in an HSM or a signing service, never in
the source tree, and burns a hash of the verification key into OTP/ROM.
