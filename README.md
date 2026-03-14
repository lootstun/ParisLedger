# ParisLedger

A Clarity smart contract deployed on the Stacks blockchain that facilitates collaborative climate-policy adoption, emission-reduction target setting, and decarbonization roadmap management among member organisations and nation-states.

---

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Architecture](#architecture)
- [Contract Functions](#contract-functions)
  - [Member Management](#member-management)
  - [Emission-Reduction Targets](#emission-reduction-targets)
  - [Climate-Policy Proposals](#climate-policy-proposals)
  - [Decarbonization Roadmaps](#decarbonization-roadmaps)
  - [Emission Reporting](#emission-reporting)
  - [Read-Only Queries](#read-only-queries)
- [Governance Parameters](#governance-parameters)
- [Error Codes](#error-codes)
- [Status Values](#status-values)
- [Installation](#installation)
- [Running Tests](#running-tests)
- [Deployment](#deployment)
- [Usage Examples](#usage-examples)
- [Security Considerations](#security-considerations)
- [License](#license)

---

## Overview

ParisLedger provides an on-chain coordination layer for multilateral climate action. Member organisations and nation-states can register on the ledger, propose and vote on climate policies using token-weighted governance, submit quantified emission-reduction targets, publish decarbonization roadmaps with verifiable milestones, and file annual emission reports subject to peer verification.

All governance logic — quorum thresholds, approval thresholds, and voting windows — is enforced transparently by the contract, removing the need for a trusted intermediary to administer the process.

---

## Features

- **Token-weighted governance** — Each member holds a configurable number of representative tokens that determine their voting weight on policy proposals.
- **Structured policy lifecycle** — Policies move through defined states: Draft, Voting, Ratified, Rejected, Active, and Archived.
- **Quantified emission targets** — Members submit sector-level reduction targets expressed in kilotonnes of CO2-equivalent, with automatic derivation of the absolute target figure.
- **Decarbonization roadmaps** — Members attach step-by-step roadmaps to ratified targets, each roadmap containing time-bound milestones with expected emission reductions.
- **Peer milestone verification** — Completed milestones are self-reported by the roadmap owner and independently confirmed by a different active member acting as auditor.
- **Annual emission reporting** — Members file annual emission reports that are also subject to independent peer verification.
- **On-chain quorum and approval checks** — Read-only helpers allow clients to inspect whether a live vote has reached quorum or would pass the approval threshold in real time.
- **Remaining-reduction calculator** — A utility function computes how many additional kilotonnes must still be cut to meet a target given a current emission figure.

---

## Architecture

```
CONTRACT-OWNER (deployer)
        |
        |-- register-member / register-member-for
        |-- deactivate-member
        |-- update-rep-tokens
        |-- ratify-target
        |-- activate-policy / archive-policy
        |-- flag-milestone-missed
        |
ACTIVE MEMBERS
        |
        |-- submit-target
        |-- propose-policy / open-policy-vote / vote-on-policy / finalize-policy-vote
        |-- create-roadmap / add-milestone / complete-milestone / verify-milestone
        |-- deactivate-roadmap (owner or admin)
        |-- submit-emission-report / verify-emission-report
```

Data is stored in six primary maps (`members`, `policies`, `emission-targets`, `roadmaps`, `milestones`, `emission-reports`) plus three auxiliary count maps and a principal-to-member reverse lookup.

---

## Contract Functions

### Member Management

#### `register-member`

```clarity
(register-member (name (string-ascii 64))
                 (country-code (string-ascii 3))
                 (rep-tokens uint))
=> (response uint uint)
```

Registers the transaction sender as a new member. Only the contract owner may call this function. The `country-code` must be exactly three characters (ISO 3166-1 alpha-3). `rep-tokens` must be greater than zero and determines the member's voting weight. Returns the new member ID on success.

---

#### `register-member-for`

```clarity
(register-member-for (addr principal)
                     (name (string-ascii 64))
                     (country-code (string-ascii 3))
                     (rep-tokens uint))
=> (response uint uint)
```

Registers an arbitrary principal as a new member. Only the contract owner may call this function. Useful for onboarding members whose wallets cannot initiate the transaction directly. Returns the new member ID on success.

---

#### `deactivate-member`

```clarity
(deactivate-member (member-id uint))
=> (response bool uint)
```

Sets the `is-active` flag of the specified member to `false`, preventing them from proposing policies, voting, or performing any member-only action. Only the contract owner may call this function.

---

#### `update-rep-tokens`

```clarity
(update-rep-tokens (member-id uint) (new-tokens uint))
=> (response bool uint)
```

Updates the voting-weight token balance of the specified member. Only the contract owner may call this function. `new-tokens` must be greater than zero.

---

### Emission-Reduction Targets

#### `submit-target`

```clarity
(submit-target (base-year uint)
               (target-year uint)
               (reduction-pct uint)
               (baseline-kt-co2e uint)
               (sector (string-ascii 32)))
=> (response uint uint)
```

Submits an emission-reduction target on behalf of the calling member. `base-year` and `target-year` are encoded as plain integers (e.g., `u1990`, `u2030`). `reduction-pct` must be between 1 and 100 inclusive. The contract automatically computes `target-kt-co2e` as `baseline * (100 - reduction-pct) / 100`. Returns the new target ID on success.

---

#### `ratify-target`

```clarity
(ratify-target (target-id uint))
=> (response bool uint)
```

Marks a target as ratified and records the current block height in `ratified-block`. Only the contract owner may call this function. A target must not already be ratified. Ratification is a prerequisite for creating a roadmap against the target.

---

### Climate-Policy Proposals

#### `propose-policy`

```clarity
(propose-policy (title (string-ascii 128))
                (description (string-ascii 512))
                (category (string-ascii 32))
                (linked-target-id (optional uint)))
=> (response uint uint)
```

Creates a new climate-policy proposal in Draft status. The caller must be an active member. An optional `linked-target-id` associates the policy with an existing emission target; if provided, the target must exist. Returns the new policy ID on success.

---

#### `open-policy-vote`

```clarity
(open-policy-vote (policy-id uint))
=> (response bool uint)
```

Transitions a Draft policy to Voting status, setting `voting-opens` to the current block height and `voting-closes` to `current-block + VOTING-PERIOD-BLOCKS` (2016 blocks, approximately two weeks). Only the contract owner or the original proposer may call this function.

---

#### `vote-on-policy`

```clarity
(vote-on-policy (policy-id uint) (vote (string-ascii 8)))
=> (response bool uint)
```

Casts a vote on a policy that is currently in Voting status and within the voting window. The `vote` parameter must be exactly `"yes"`, `"no"`, or `"abstain"`. Each member may vote only once. The member's full `rep-tokens` balance is added to the appropriate weighted tally.

---

#### `finalize-policy-vote`

```clarity
(finalize-policy-vote (policy-id uint))
=> (response bool uint)
```

Closes the vote after the voting window has expired and applies the outcome. Quorum requires that at least 51 percent of registered members (by count) have voted. If quorum is met and at least 67 percent of the weighted votes cast are `"yes"`, the policy is set to Ratified; otherwise it is set to Rejected. Returns `true` if ratified, `false` if rejected. Fails if the voting window has not yet closed or quorum is not met.

---

#### `activate-policy`

```clarity
(activate-policy (policy-id uint))
=> (response bool uint)
```

Moves a Ratified policy to Active status. Only the contract owner may call this function.

---

#### `archive-policy`

```clarity
(archive-policy (policy-id uint))
=> (response bool uint)
```

Moves any policy to Archived status. Only the contract owner may call this function.

---

### Decarbonization Roadmaps

#### `create-roadmap`

```clarity
(create-roadmap (target-id uint)
                (title (string-ascii 128))
                (description (string-ascii 512)))
=> (response uint uint)
```

Creates a decarbonization roadmap linked to a previously ratified emission target. The calling member must own the target (i.e., be the member that submitted it). The target must be ratified. Returns the new roadmap ID on success.

---

#### `add-milestone`

```clarity
(add-milestone (roadmap-id uint)
               (title (string-ascii 128))
               (description (string-ascii 256))
               (due-block uint)
               (reduction-kt-co2e uint))
=> (response uint uint)
```

Appends a milestone to an active roadmap. The calling member must own the roadmap. `due-block` must be strictly in the future. `reduction-kt-co2e` represents the expected cumulative or incremental emission reduction delivered by this milestone and must be greater than zero. Returns the new milestone ID on success.

---

#### `complete-milestone`

```clarity
(complete-milestone (milestone-id uint))
=> (response bool uint)
```

Self-reports a Pending milestone as Completed and records the current block height in `completed-block`. The calling member must own the parent roadmap and the milestone must still be in Pending status.

---

#### `verify-milestone`

```clarity
(verify-milestone (milestone-id uint))
=> (response bool uint)
```

Independently confirms a Completed milestone. The calling member must be an active member and must not be the owner of the parent roadmap, enforcing third-party verification. Records the verifier's member ID in `verified-by`.

---

#### `flag-milestone-missed`

```clarity
(flag-milestone-missed (milestone-id uint))
=> (response bool uint)
```

Marks a Pending milestone as Missed. Only the contract owner may call this function, and only after the milestone's `due-block` has passed.

---

#### `deactivate-roadmap`

```clarity
(deactivate-roadmap (roadmap-id uint))
=> (response bool uint)
```

Sets a roadmap's `is-active` flag to `false`. Either the contract owner or the roadmap's owning member may call this function.

---

### Emission Reporting

#### `submit-emission-report`

```clarity
(submit-emission-report (reporting-year uint)
                        (actual-kt-co2e uint)
                        (methodology (string-ascii 64)))
=> (response uint uint)
```

Files an annual emission report for the calling member. `reporting-year` must be greater than 1900. `methodology` must be a non-empty string describing the measurement or estimation approach (e.g., `"IPCC-2006-Guidelines"`). The report is initially unverified. Returns the new report ID on success.

---

#### `verify-emission-report`

```clarity
(verify-emission-report (report-id uint))
=> (response bool uint)
```

Marks an emission report as verified. The calling member must be active and must not be the member who submitted the report. A report may be verified only once.

---

### Read-Only Queries

| Function | Parameters | Returns |
|---|---|---|
| `get-member` | `member-id uint` | `(optional member-tuple)` |
| `get-member-by-principal` | `addr principal` | `(optional member-tuple)` |
| `get-policy` | `policy-id uint` | `(optional policy-tuple)` |
| `get-policy-vote` | `policy-id uint, member-id uint` | `(optional {vote: string-ascii 8})` |
| `get-emission-target` | `target-id uint` | `(optional target-tuple)` |
| `get-roadmap` | `roadmap-id uint` | `(optional roadmap-tuple)` |
| `get-milestone` | `milestone-id uint` | `(optional milestone-tuple)` |
| `get-emission-report` | `report-id uint` | `(optional report-tuple)` |
| `get-total-members` | none | `uint` |
| `get-total-policies` | none | `uint` |
| `get-total-targets` | none | `uint` |
| `get-total-roadmaps` | none | `uint` |
| `get-total-milestones` | none | `uint` |
| `get-total-emission-reports` | none | `uint` |
| `get-roadmap-milestone-count` | `roadmap-id uint` | `{count: uint}` |
| `get-member-target-count` | `member-id uint` | `{count: uint}` |
| `get-member-roadmap-count` | `member-id uint` | `{count: uint}` |
| `policy-has-quorum` | `policy-id uint` | `bool` |
| `policy-would-pass` | `policy-id uint` | `bool` |
| `compute-remaining-reduction` | `target-id uint, current-kt uint` | `(response uint uint)` |
| `get-contract-owner` | none | `principal` |

#### `policy-has-quorum`

Returns `true` if the total number of votes cast (yes + no + abstain, each counted as one member regardless of token weight) meets or exceeds 51 percent of the current member count.

#### `policy-would-pass`

Returns `true` if the weighted yes votes meet or exceed 67 percent of the total weighted votes cast. Returns `false` if no votes have been cast.

#### `compute-remaining-reduction`

Given a target ID and a current emission figure in kilotonnes, returns the number of additional kilotonnes that must be reduced to reach the target. Returns `u0` if the current figure is already at or below the target. Returns `ERR-TARGET-NOT-FOUND` if the target does not exist.

---

## Governance Parameters

| Parameter | Value | Notes |
|---|---|---|
| `VOTING-PERIOD-BLOCKS` | `2016` | Approximately two weeks at one block per ten minutes |
| `QUORUM-THRESHOLD-PCT` | `51` | Minimum percentage of members who must cast a vote |
| `APPROVAL-THRESHOLD-PCT` | `67` | Minimum percentage of weighted votes that must be "yes" for ratification |

---

## Error Codes

| Constant | Code | Meaning |
|---|---|---|
| `ERR-NOT-AUTHORIZED` | `u100` | Caller does not have permission to perform this action |
| `ERR-ALREADY-MEMBER` | `u101` | The principal is already registered as a member |
| `ERR-NOT-MEMBER` | `u102` | The caller is not a registered or active member |
| `ERR-POLICY-NOT-FOUND` | `u103` | No policy exists with the given ID, or it is in the wrong state |
| `ERR-TARGET-NOT-FOUND` | `u104` | No emission target exists with the given ID, or it is not ratified |
| `ERR-ROADMAP-NOT-FOUND` | `u105` | No roadmap exists with the given ID, or it is inactive |
| `ERR-MILESTONE-NOT-FOUND` | `u106` | No milestone exists with the given ID, or it is not in the expected state |
| `ERR-ALREADY-VOTED` | `u107` | The member has already cast a vote on this policy |
| `ERR-VOTING-CLOSED` | `u108` | The voting window has closed or the policy is not in Voting status |
| `ERR-VOTING-STILL-OPEN` | `u109` | The voting window has not yet closed |
| `ERR-INVALID-PARAMS` | `u110` | One or more parameters failed validation |
| `ERR-QUORUM-NOT-MET` | `u111` | The required quorum of voters was not reached |
| `ERR-POLICY-ACTIVE` | `u112` | Operation is not permitted on an active policy |
| `ERR-ALREADY-RATIFIED` | `u113` | The target or report has already been ratified or verified |
| `ERR-MILESTONE-COMPLETE` | `u114` | The milestone is already completed or missed |
| `ERR-INVALID-REDUCTION-PCT` | `u115` | Reduction percentage is zero or exceeds 100 |

---

## Status Values

### Policy Status

| Constant | Value | Description |
|---|---|---|
| `STATUS-DRAFT` | `u0` | Proposal created, not yet open for voting |
| `STATUS-VOTING` | `u1` | Voting window is open |
| `STATUS-RATIFIED` | `u2` | Vote passed; awaiting activation |
| `STATUS-REJECTED` | `u3` | Vote failed to reach approval threshold |
| `STATUS-ACTIVE` | `u4` | Policy is in force |
| `STATUS-ARCHIVED` | `u5` | Policy has been archived |

### Milestone Status

| Constant | Value | Description |
|---|---|---|
| `MILESTONE-PENDING` | `u0` | Not yet completed |
| `MILESTONE-COMPLETED` | `u1` | Self-reported as complete |
| `MILESTONE-MISSED` | `u2` | Passed due date without completion |

---

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v2.0 or later
- [Node.js](https://nodejs.org/) v18 or later (optional, for test tooling)
- [Git](https://git-scm.com/)

### Clone the Repository

```bash
git clone https://github.com/your-org/paris-ledger.git
cd paris-ledger
```

### Install Clarinet

Follow the official Clarinet installation guide for your platform:

```bash
# macOS via Homebrew
brew install clarinet

# Linux via Cargo
cargo install clarinet-cli

# Verify installation
clarinet --version
```

### Initialise the Project

If the project was cloned without a pre-existing Clarinet workspace, initialise one:

```bash
clarinet new paris-ledger
cd paris-ledger
```

Copy `paris-ledger.clar` into the `contracts/` directory, then register it in `Clarinet.toml`:

```toml
[contracts.paris-ledger]
path = "contracts/paris-ledger.clar"
```

---

## Running Tests

Clarinet provides an integrated test console and a Vitest-based test runner.

### Check Contract Syntax

```bash
clarinet check
```

### Interactive Console

```bash
clarinet console
```

Within the console you can call any public or read-only function directly:

```clarity
(contract-call? .paris-ledger get-total-members)
(contract-call? .paris-ledger get-contract-owner)
```

### Run Unit Tests

Place test files in the `tests/` directory with the `.test.ts` extension, then run:

```bash
clarinet test
```

---

## Deployment

### Local Devnet

Start a local Stacks devnet with:

```bash
clarinet devnet start
```

Clarinet will deploy all contracts listed in `Clarinet.toml` automatically. The deploying address becomes the `CONTRACT-OWNER`.

### Testnet Deployment

1. Configure your deployer wallet in `settings/Testnet.toml`.
2. Ensure the wallet holds sufficient STX for transaction fees.
3. Deploy with:

```bash
clarinet deployments generate --testnet
clarinet deployments apply --testnet
```

### Mainnet Deployment

1. Configure your deployer wallet in `settings/Mainnet.toml`.
2. Perform a full audit of the contract before proceeding.
3. Deploy with:

```bash
clarinet deployments generate --mainnet
clarinet deployments apply --mainnet
```

After deployment the contract address will be of the form `SP<DEPLOYER-ADDRESS>.paris-ledger`. Record this address; it is required for all subsequent interactions.

---

## Usage Examples

The examples below use Clarinet console syntax. Replace `.paris-ledger` with the fully qualified contract principal when interacting on testnet or mainnet.

### Register a Member

```clarity
;; Admin registers a member for a specific principal
(contract-call? .paris-ledger register-member-for
  'SP2J6ZY48GV1EZ5V2V5RB9MP66SW86PYKKNRV9EJ
  "Republic of Exampleland"
  "EXL"
  u100)
```

### Submit an Emission-Reduction Target

```clarity
;; Active member submits a target
(contract-call? .paris-ledger submit-target
  u1990   ;; base year
  u2030   ;; target year
  u45     ;; 45% reduction
  u500000 ;; 500,000 kt CO2e baseline
  "energy")
```

### Propose and Vote on a Policy

```clarity
;; Member proposes a policy
(contract-call? .paris-ledger propose-policy
  "Mandatory Renewable Energy Standard"
  "All electricity generation must reach 80% renewable by 2030."
  "energy"
  (some u1))

;; Admin or proposer opens the vote
(contract-call? .paris-ledger open-policy-vote u1)

;; Member casts a vote
(contract-call? .paris-ledger vote-on-policy u1 "yes")

;; After the voting window closes, anyone finalizes the result
(contract-call? .paris-ledger finalize-policy-vote u1)
```

### Create a Roadmap and Add Milestones

```clarity
;; Member creates a roadmap against a ratified target
(contract-call? .paris-ledger create-roadmap
  u1
  "Exampleland Energy Transition Roadmap"
  "Step-by-step plan to decarbonize the power sector by 2030.")

;; Member adds a milestone
(contract-call? .paris-ledger add-milestone
  u1           ;; roadmap-id
  "Phase 1: Coal Phase-Out"
  "Retire all coal-fired generation."
  u105000      ;; due block (~2 years from now)
  u120000)     ;; expected reduction in kt CO2e
```

### Verify a Completed Milestone

```clarity
;; Roadmap owner marks the milestone complete
(contract-call? .paris-ledger complete-milestone u1)

;; A different member verifies it
(contract-call? .paris-ledger verify-milestone u1)
```

### Check Policy Status

```clarity
;; Check whether quorum has been reached
(contract-call? .paris-ledger policy-has-quorum u1)

;; Check whether the vote would pass given current tallies
(contract-call? .paris-ledger policy-would-pass u1)

;; Compute remaining reduction needed given current emissions
(contract-call? .paris-ledger compute-remaining-reduction u1 u320000)
```

---

## Security Considerations

- **Contract owner privileges** — The deploying principal holds administrative authority over member registration, target ratification, policy activation, and milestone flagging. Transfer or renounce these privileges carefully; the current implementation does not include an ownership-transfer mechanism.
- **Token-weight governance** — Voting power is proportional to `rep-tokens`. Ensure token allocations accurately reflect the intended governance structure before any live vote.
- **Integer arithmetic** — Clarity uses unsigned integer arithmetic. The `compute-target-kt` helper performs integer division, which truncates. For very small baseline values combined with very high reduction percentages, the result may be zero. Validate inputs off-chain before submission.
- **Quorum measurement** — Quorum is currently measured against the total registered member count (including inactive members). Consider this when planning member deactivation during an active vote.
- **No on-chain oracle** — Emission reports and milestone completions are self-reported and peer-verified. The contract does not validate figures against external data sources. The integrity of the data depends entirely on the honesty and diligence of participating members.
- **Voting window fixed at deployment** — `VOTING-PERIOD-BLOCKS` is a compile-time constant and cannot be changed without redeploying the contract.

---

## License

This project is released under the MIT License. See `LICENSE` for full terms.