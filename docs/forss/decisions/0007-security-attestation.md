# 0007 - Security and attestation baseline

Status: proposed for the FORSS adaptation.

## Decision

Define a minimum security baseline for managed FORSS nodes without claiming
production-grade secure boot.

The baseline is:

- every loadable personality has a manifest with a SHA-256 content hash;
- Tier 1/2 BMS verifies the hash before activation;
- the running manifest identity is readable through telemetry/attestation;
- managed mode refuses a bitstream whose manifest is missing or whose hash does
  not match.

Signatures, key custody, and measured boot are staged capabilities. They are not
required for the first bring-up, but the manifest and wire format must reserve
space for them.

## Why

FORSS allows remote personality loading. Without a hash/manifest check, a node
could run an untracked image. Without attestation, the BMS cannot prove what is
running. The baseline makes image identity explicit before stronger cryptographic
claims are made.

## Baseline requirements

| Requirement | Tier 1 | Tier 2 | Tier 3 |
| --- | --- | --- | --- |
| Manifest present | required | required | required |
| SHA-256 hash verified before activate | required | required | required |
| Running manifest identity readable | required | required | required |
| Signature verification | optional (target) | target | required before managed fleet use |
| Key revocation policy | out of scope | target | required |
| Measured boot / TPM-class attestation | out of scope | out of scope | target |

## Manifest fields

The manifest schema (`docs/forss/manifests/schema.json`) carries `sha256`,
`provenance`, and `license`. A future signature block will add:

- `signature.algorithm`
- `signature.signer`
- `signature.value`
- `signature.key_id`

Unsigned manifests may be used only in local development when the operator
explicitly enables unmanaged mode.

## Threats (v0)

In scope for the baseline:

- accidental load of wrong/corrupt bitstream (hash mismatch);
- operator confusion about running personality (attestation identity);
- rollback to unknown image (known-good manifest hash retained).

Not in scope for v0:

- malicious board-level attacker with physical debug access;
- side-channel analysis;
- supply-chain compromise of FPGA vendor tools;
- production key management.

## Open items

- Signature format and key custody.
- Whether class S open-flow builds can be reproducibly signed.
- Recovery-image policy per board class.
- Attestation transport (local register read vs signed report).
- Managed-mode policy for development unsigned bitstreams.