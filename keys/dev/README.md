# Development keys (generated locally, not in git)

This directory holds the development signing keys for the QEMU demo. They are
**not committed**: `scripts/gen_dev_keys.sh` creates them on first use (the
Buildroot post-build script and `scripts/mkbundle.sh` call it when a key is
missing), and `.gitignore` keeps them out of the repository. Each clone gets
its own keys.

| File (generated) | Purpose |
|---|---|
| `elp-dev.key`, `elp-dev.crt` | RSA-2048 key that signs the FIT configuration (`sha256,rsa2048`). `mkimage -K` copies the public half into U-Boot's control DTB with `required = "conf"`. |
| `ota/ca.cert.pem` | OTA keyring installed on the target as `/etc/elp-ota/keyring.pem`. |
| `ota/ca.key.pem` | Key of the dev CA (kept so the signer certificate can be reissued). |
| `ota/dev.cert.pem`, `ota/dev.key.pem` | Signer certificate and key for OTA bundle manifests (CMS), issued by the dev CA. |

These are development keys for an emulated target only. A real product keeps
signing keys in an HSM or a signing service, never in the source tree, and
burns a hash of the verification key into OTP/ROM.

Earlier commits of this repository contained a published set of these dev
keys. They were demo-only keys and are no longer used: the build now generates
fresh ones locally.
