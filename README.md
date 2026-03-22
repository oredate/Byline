# Byline

Byline is a journalism attribution protocol deployed on the Stacks blockchain. It provides on-chain registration of article ownership, management of syndication rights, and persistent contributor credit that survives content aggregation, republication, and ownership transfers.

When an article passes through aggregators, licensors, or downstream publishers, Byline ensures the original author, all named contributors, and the full chain of custody remain permanently verifiable on-chain.

---

## Table of Contents

- [Features](#features)
- [Contract Overview](#contract-overview)
- [License Types](#license-types)
- [Syndication Statuses](#syndication-statuses)
- [Error Codes](#error-codes)
- [Contract Functions](#contract-functions)
  - [Public Functions](#public-functions)
  - [Read-Only Functions](#read-only-functions)
- [Data Structures](#data-structures)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Design Notes](#design-notes)

---

## Features

- **Article Registration** — Register an article by SHA-256 content hash with title, publication, license type, and optional license expiry. Duplicate hashes are rejected, guaranteeing unique canonical registration.
- **Immutable Original Authorship** — The original author is recorded at registration time and never overwritten, even after ownership is transferred to a new rights holder.
- **Contributor Credit** — Up to ten named contributors can be attached to an article, each with a role label (author, editor, photographer, etc.) and a basis-point revenue share weight.
- **Ownership Transfer with Provenance** — Full transfer history is written on-chain at every handoff, enabling aggregators and licensors to reconstruct the complete chain of custody.
- **Flexible Licensing** — Five license types are supported, from All Rights Reserved through Public Domain. Licenses can carry a block-height expiry or be set to perpetual.
- **Syndication Rights Workflow** — Third-party outlets request syndication rights; the current owner approves, rejects, or later revokes them. Each grant records who approved it and when.
- **Permanent Retraction** — The owner or original author can retract an article with a note. Retraction is irreversible and blocks all further modifications and syndication approvals.

---

## Contract Overview

```
contracts/byline.clar
```

The contract is written in Clarity and designed for deployment on the Stacks mainnet or testnet. All state is stored in on-chain maps and data variables. There are no off-chain dependencies.

---

## License Types

| Value | Constant | Description |
|-------|----------|-------------|
| `u1` | `LICENSE-ALL-RIGHTS-RESERVED` | All rights reserved |
| `u2` | `LICENSE-CC-BY` | Creative Commons Attribution |
| `u3` | `LICENSE-CC-BY-SA` | Creative Commons Attribution-ShareAlike |
| `u4` | `LICENSE-CC-BY-NC` | Creative Commons Attribution-NonCommercial |
| `u5` | `LICENSE-PUBLIC-DOMAIN` | Public Domain |

---

## Syndication Statuses

| Value | Constant | Description |
|-------|----------|-------------|
| `u1` | `SYNDICATION-PENDING` | Request submitted, awaiting owner decision |
| `u2` | `SYNDICATION-ACTIVE` | Approved and currently valid |
| `u3` | `SYNDICATION-REVOKED` | Rejected by owner or revoked after approval |
| `u4` | `SYNDICATION-EXPIRED` | Grant window has passed (block-height based) |

---

## Error Codes

| Code | Constant | Meaning |
|------|----------|---------|
| `u100` | `ERR-NOT-AUTHORIZED` | Caller does not have permission for this action |
| `u101` | `ERR-ARTICLE-NOT-FOUND` | No article exists with the given ID |
| `u102` | `ERR-ALREADY-REGISTERED` | Content hash is already registered |
| `u103` | `ERR-INVALID-PARAMS` | One or more parameters failed validation |
| `u104` | `ERR-CONTRIBUTOR-NOT-FOUND` | Principal is not a contributor on this article |
| `u105` | `ERR-SYNDICATION-NOT-FOUND` | No syndication record with the given ID |
| `u106` | `ERR-ALREADY-SYNDICATED` | An active or pending request already exists for this requester |
| `u107` | `ERR-LICENSE-EXPIRED` | The article license has passed its expiry block |
| `u108` | `ERR-SELF-SYNDICATION` | The article owner cannot request syndication on their own article |
| `u109` | `ERR-SHARE-OVERFLOW` | Credit share exceeds the maximum of 10000 basis points |
| `u110` | `ERR-NOT-PENDING` | Syndication is not in the expected pending or active state |
| `u111` | `ERR-ALREADY-CONTRIBUTOR` | Principal is already listed as a contributor |
| `u112` | `ERR-RETRACTION-EXISTS` | Article has already been retracted |
| `u113` | `ERR-ARTICLE-RETRACTED` | Action is blocked because the article is retracted |

---

## Contract Functions

### Public Functions

---

#### `register-article`

Registers a new article on-chain and assigns the caller as both owner and original author. The original author is also automatically added as the first contributor with the role `"author"` and a full 10000 basis-point share.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `content-hash` | `(string-ascii 64)` | SHA-256 hex digest of the canonical article text |
| `title` | `(string-ascii 200)` | Article title |
| `publication` | `(string-ascii 100)` | Name of the publishing outlet |
| `license-type` | `uint` | License type constant (1–5) |
| `license-expiry` | `uint` | Block height at which the license expires; pass `u0` for perpetual |

**Returns** `(ok uint)` — the new article ID on success.

**Errors** `ERR-INVALID-PARAMS`, `ERR-ALREADY-REGISTERED`

---

#### `add-contributor`

Adds a named contributor to an existing article. Only the current owner may call this. A single article supports a maximum of ten contributors. The owner is responsible for managing how basis-point shares are distributed across contributors; the contract does not enforce that shares sum to 10000.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `article-id` | `uint` | Target article |
| `contributor` | `principal` | Wallet address of the contributor to add |
| `role` | `(string-ascii 50)` | Descriptive role, e.g. `"editor"`, `"photographer"` |
| `credit-share` | `uint` | Basis-point share (0–10000) |

**Returns** `(ok uint)` — the zero-based contributor slot index on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-ARTICLE-NOT-FOUND`, `ERR-ARTICLE-RETRACTED`, `ERR-INVALID-PARAMS`, `ERR-SHARE-OVERFLOW`, `ERR-ALREADY-CONTRIBUTOR`

---

#### `update-contributor-share`

Updates the basis-point credit share of an existing contributor. Only the current owner may call this.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `article-id` | `uint` | Target article |
| `contributor` | `principal` | Contributor whose share will be updated |
| `new-share` | `uint` | New basis-point share (0–10000) |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-ARTICLE-NOT-FOUND`, `ERR-ARTICLE-RETRACTED`, `ERR-CONTRIBUTOR-NOT-FOUND`, `ERR-SHARE-OVERFLOW`

---

#### `transfer-ownership`

Transfers article ownership to a new principal and appends a provenance entry to the transfer history. Only the current owner may call this. Retracted articles cannot be transferred.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `article-id` | `uint` | Target article |
| `new-owner` | `principal` | Incoming rights holder |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-ARTICLE-NOT-FOUND`, `ERR-ARTICLE-RETRACTED`, `ERR-INVALID-PARAMS`

---

#### `update-license`

Updates the license type and expiry for an article. Only the current owner may call this. Retracted articles cannot be modified.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `article-id` | `uint` | Target article |
| `license-type` | `uint` | New license type constant (1–5) |
| `license-expiry` | `uint` | New expiry block height; pass `u0` for perpetual |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-ARTICLE-NOT-FOUND`, `ERR-ARTICLE-RETRACTED`, `ERR-INVALID-PARAMS`

---

#### `retract-article`

Permanently retracts an article. Either the current owner or the original author may initiate retraction. Once retracted, the article cannot be modified, transferred, or have new syndications approved. Retraction cannot be reversed.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `article-id` | `uint` | Target article |
| `retraction-note` | `(string-ascii 200)` | Reason or explanation for the retraction |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-ARTICLE-NOT-FOUND`, `ERR-RETRACTION-EXISTS`

---

#### `request-syndication`

Submits a syndication rights request for an article. Any principal except the current owner may request syndication. Only one pending or active request per requester per article is allowed at a time. A rejected request removes the index entry, allowing the requester to submit again.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `article-id` | `uint` | Article for which syndication is requested |
| `terms-note` | `(string-ascii 200)` | Proposed terms or context for the request |
| `expires-at` | `uint` | Desired grant expiry block height; pass `u0` for perpetual |

**Returns** `(ok uint)` — the new syndication ID on success.

**Errors** `ERR-ARTICLE-NOT-FOUND`, `ERR-ARTICLE-RETRACTED`, `ERR-SELF-SYNDICATION`, `ERR-ALREADY-SYNDICATED`, `ERR-INVALID-PARAMS`

---

#### `approve-syndication`

Approves a pending syndication request, setting its status to active. Only the current article owner may approve. The approver's principal and the current block height are recorded on the syndication record.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `syndication-id` | `uint` | ID of the pending syndication request |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-SYNDICATION-NOT-FOUND`, `ERR-ARTICLE-NOT-FOUND`, `ERR-ARTICLE-RETRACTED`, `ERR-NOT-PENDING`

---

#### `reject-syndication`

Rejects a pending syndication request. The index entry for this requester is removed, allowing them to submit a fresh request in the future.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `syndication-id` | `uint` | ID of the pending syndication request |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-SYNDICATION-NOT-FOUND`, `ERR-ARTICLE-NOT-FOUND`, `ERR-NOT-PENDING`

---

#### `revoke-syndication`

Revokes a previously active syndication grant. Only the current article owner may revoke. The index entry is removed so the requester may submit a new request if appropriate.

**Parameters**

| Name | Type | Description |
|------|------|-------------|
| `syndication-id` | `uint` | ID of the active syndication to revoke |

**Returns** `(ok true)` on success.

**Errors** `ERR-NOT-AUTHORIZED`, `ERR-SYNDICATION-NOT-FOUND`, `ERR-ARTICLE-NOT-FOUND`, `ERR-NOT-PENDING`

---

### Read-Only Functions

---

#### `get-article`

Returns the full article record for a given article ID, or `none` if it does not exist.

**Parameters:** `article-id (uint)`

---

#### `get-article-by-hash`

Resolves an article ID from a SHA-256 content hash. Returns `none` if the hash has not been registered.

**Parameters:** `content-hash (string-ascii 64)`

---

#### `get-contributor`

Returns the contributor record at a given zero-based slot index within an article.

**Parameters:** `article-id (uint)`, `contributor-index (uint)`

---

#### `get-contributor-info`

Checks whether a given principal is a contributor on a given article. Returns the slot index record if they are, or `none` if they are not.

**Parameters:** `article-id (uint)`, `contributor (principal)`

---

#### `get-syndication`

Returns the full syndication record for a given syndication ID, or `none` if it does not exist.

**Parameters:** `syndication-id (uint)`

---

#### `get-syndication-for-requester`

Looks up the syndication index entry for an article and requester pair. Returns the syndication ID record if one exists, or `none` if no request has been submitted.

**Parameters:** `article-id (uint)`, `requester (principal)`

---

#### `is-syndication-valid`

Returns `(ok true)` if the syndication is currently active and has not passed its expiry block height. Returns `(ok false)` otherwise.

**Parameters:** `syndication-id (uint)`

---

#### `has-syndication-rights`

Returns `(ok true)` if the given principal currently holds valid syndication rights for the given article. Combines the index lookup and validity check in a single call, suitable for use by aggregator integrations.

**Parameters:** `article-id (uint)`, `requester (principal)`

---

#### `get-transfer-history`

Returns a single entry from the ownership transfer history by article ID and zero-based transfer index. Each entry records the sender, recipient, and block height of the transfer.

**Parameters:** `article-id (uint)`, `transfer-index (uint)`

---

#### `get-transfer-count`

Returns the total number of ownership transfers recorded for an article.

**Parameters:** `article-id (uint)`

---

#### `get-article-count`

Returns the total number of articles registered on the contract.

**Parameters:** none

---

#### `get-syndication-count`

Returns the total number of syndication requests ever submitted.

**Parameters:** none

---

#### `get-original-author`

Returns `(ok principal)` with the original author of an article regardless of current ownership. Returns `ERR-ARTICLE-NOT-FOUND` if the article does not exist. Intended for use by aggregators that need to verify attribution after ownership transfers.

**Parameters:** `article-id (uint)`

---

#### `is-retracted`

Returns `(ok bool)` indicating whether an article has been retracted.

**Parameters:** `article-id (uint)`

---

#### `is-license-active`

Returns `(ok true)` if the article is not retracted and its license has not passed the expiry block height. Returns `(ok false)` if either condition is violated. Returns `ERR-ARTICLE-NOT-FOUND` if the article does not exist.

**Parameters:** `article-id (uint)`

---

## Data Structures

### articles map

| Field | Type | Description |
|-------|------|-------------|
| `owner` | `principal` | Current rights holder |
| `original-author` | `principal` | Immutable author set at registration |
| `content-hash` | `(string-ascii 64)` | SHA-256 hex of the canonical content |
| `title` | `(string-ascii 200)` | Article title |
| `publication` | `(string-ascii 100)` | Publishing outlet name |
| `published-at` | `uint` | Block height at registration |
| `license-type` | `uint` | License type (1–5) |
| `license-expiry` | `uint` | Expiry block height; 0 means perpetual |
| `is-retracted` | `bool` | Whether the article has been retracted |
| `retraction-note` | `(string-ascii 200)` | Reason for retraction |
| `contributor-count` | `uint` | Number of contributors currently listed |

### contributors map

| Field | Type | Description |
|-------|------|-------------|
| `contributor` | `principal` | Contributor wallet address |
| `role` | `(string-ascii 50)` | Descriptive role label |
| `credit-share` | `uint` | Basis-point share (0–10000) |
| `added-at` | `uint` | Block height when added |

### syndications map

| Field | Type | Description |
|-------|------|-------------|
| `article-id` | `uint` | Article this request pertains to |
| `requester` | `principal` | Outlet requesting syndication |
| `granted-by` | `principal` | Owner who approved or rejected |
| `status` | `uint` | Syndication status constant |
| `terms-note` | `(string-ascii 200)` | Proposed terms text |
| `requested-at` | `uint` | Block height of the request |
| `responded-at` | `uint` | Block height of owner response; 0 if pending |
| `expires-at` | `uint` | Grant expiry block height; 0 means perpetual |

### transfer-history map

| Field | Type | Description |
|-------|------|-------------|
| `from` | `principal` | Previous owner |
| `to` | `principal` | Incoming owner |
| `transferred-at` | `uint` | Block height of transfer |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (for test suite)
- [Git](https://git-scm.com/)

### Clone and Set Up

```bash
git clone https://github.com/your-org/byline.git
cd byline
clarinet check
```

`clarinet check` runs the Clarity type checker against all contracts in the project. A clean output with no errors confirms the contract is well-formed.

### Project Structure

```
byline/
├── contracts/
│   └── byline.clar
├── tests/
│   └── byline.test.ts
├── settings/
│   ├── Devnet.toml
│   ├── Testnet.toml
│   └── Mainnet.toml
└── Clarinet.toml
```

---

## Running Tests

```bash
clarinet test
```

To run tests with a detailed execution trace:

```bash
clarinet test --coverage
```

Coverage output is written to `./coverage/lcov.info`. You can view it with any LCOV-compatible viewer.

### Writing Tests

Tests live in `tests/byline.test.ts` and use the `@hirosystems/clarinet-sdk` package with Vitest. A minimal example:

```typescript
import { describe, it, expect } from "vitest";
import { Cl } from "@stacks/transactions";
import { initSimnet } from "@hirosystems/clarinet-sdk";

const simnet = await initSimnet();
const accounts = simnet.getAccounts();
const author = accounts.get("wallet_1")!;

describe("register-article", () => {
  it("registers an article and returns article ID 1", () => {
    const { result } = simnet.callPublicFn(
      "byline",
      "register-article",
      [
        Cl.stringAscii("a".repeat(64)),
        Cl.stringAscii("Test Article"),
        Cl.stringAscii("The Daily Chain"),
        Cl.uint(2),
        Cl.uint(0),
      ],
      author
    );
    expect(result).toBeOk(Cl.uint(1));
  });
});
```

---

## Deployment

### Devnet (local)

Start a local Stacks devnet node with Clarinet:

```bash
clarinet devnet start
```

In a separate terminal, deploy the contract to the devnet:

```bash
clarinet deployments apply --devnet
```

### Testnet

1. Fund a testnet wallet using the [Stacks Testnet Faucet](https://explorer.hiro.so/sandbox/faucet?chain=testnet).
2. Configure your deployer address in `settings/Testnet.toml`.
3. Generate the deployment plan:

```bash
clarinet deployments generate --testnet
```

4. Apply the deployment:

```bash
clarinet deployments apply --testnet
```

### Mainnet

1. Ensure your deployer wallet holds sufficient STX for deployment fees.
2. Configure your deployer address in `settings/Mainnet.toml`.
3. Generate the deployment plan:

```bash
clarinet deployments generate --mainnet
```

4. Review the generated plan in `deployments/default.mainnet-plan.yaml`.
5. Apply the deployment:

```bash
clarinet deployments apply --mainnet
```

After deployment, confirm the contract on the [Hiro Explorer](https://explorer.hiro.so/).

---

## Design Notes

**Content hash as canonical identifier.** The `content-hash` field acts as a fingerprint of the article at the moment of registration. It is indexed separately via `hash-to-article` so aggregators and downstream systems can look up registration status without knowing the internal article ID.

**Original author is immutable.** The `original-author` field is set once at registration and is never overwritten by ownership transfers. This ensures that even after an article passes through multiple rights holders, the authorship record cannot be altered.

**Basis points for credit shares.** Revenue shares are expressed in basis points (0–10000, representing 0–100%). The contract deliberately does not enforce that all contributor shares sum to 10000. This allows flexible partial-credit models where, for example, the original author retains a majority share while editors and photographers receive smaller credited portions.

**Block height for time.** All time-sensitive values (license expiry, syndication expiry, timestamps) use Stacks block height rather than wall-clock time. Block height is deterministic and manipulable by neither the contract nor any external oracle.

**Syndication index removal on rejection.** When an owner rejects or revokes a syndication, the `article-syndication-index` entry for that requester is deleted. This allows the requester to submit a revised request rather than being permanently locked out after a single rejection.

**Retraction is irreversible.** The contract has no `unretract` function by design. A retraction represents a permanent editorial or legal decision and must be treated as immutable to preserve the integrity of the attribution record.