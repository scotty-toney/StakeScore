# StakeScore

A staking behavior reputation oracle built on the Stacks blockchain. StakeScore tracks commitment duration, early withdrawal penalties, and compound participation to generate time-lock weighted reputation scores for stakers.

## Table of Contents

- [Overview](#overview)
- [Features](#features)
- [Technical Specifications](#technical-specifications)
- [Installation](#installation)
- [Usage Examples](#usage-examples)
- [Contract Functions](#contract-functions)
- [Deployment Guide](#deployment-guide)
- [Security Notes](#security-notes)

## Overview

StakeScore is a Clarity smart contract that serves as a reputation oracle for staking behavior. It incentivizes long-term commitment by rewarding users who stake for extended periods while penalizing early withdrawals. The system maintains comprehensive reputation scores that can be used by other protocols to assess user reliability and commitment.

### Key Concepts

- **Time-Lock Weighted Scoring**: Longer lock periods earn higher score multipliers
- **Compound Participation**: Users receive bonus reputation for compounding their stakes
- **Early Withdrawal Penalties**: 25% penalty on early withdrawals discourages short-term behavior
- **Oracle Integration**: Authorized oracles can adjust scores for external reputation data

## Features

### Tiered Lock Periods
Five lock period tiers with increasing score multipliers:

| Tier | Duration | Blocks | Score Multiplier |
|------|----------|--------|------------------|
| 1 | 1 week | 1,008 | 1.0x |
| 2 | 1 month | 4,320 | 1.25x |
| 3 | 3 months | 12,960 | 1.5x |
| 4 | 6 months | 25,920 | 2.0x |
| 5 | 1 year | 52,560 | 3.0x |

### Reputation System
- Base score accumulation based on staked amounts and lock durations
- Compound bonus: 5% added to score per compound action
- Score reduction for early withdrawals
- Maximum score cap of 1,000,000

### Stake Management
- Single active stake per user
- Ability to compound additional amounts to existing stakes
- Lock period extension functionality
- Full withdrawal with automatic penalty calculation

### Administrative Controls
- Contract pause/unpause capability
- Authorized oracle management
- Penalty fund withdrawal by owner

## Technical Specifications

- **Blockchain**: Stacks
- **Language**: Clarity
- **Version**: 1.0.0
- **Block Time Assumption**: ~10 minutes per block
- **Blocks Per Day**: 144
- **Blocks Per Year**: 52,560

### Error Codes

| Code | Constant | Description |
|------|----------|-------------|
| u100 | ERR-NOT-AUTHORIZED | Caller lacks required permissions |
| u101 | ERR-INVALID-AMOUNT | Invalid stake amount provided |
| u102 | ERR-NO-STAKE-FOUND | No active stake exists for user |
| u103 | ERR-STAKE-STILL-LOCKED | Attempted action on locked stake |
| u104 | ERR-INVALID-LOCK-PERIOD | Lock period outside valid range |
| u105 | ERR-INSUFFICIENT-BALANCE | Insufficient funds for operation |
| u106 | ERR-ALREADY-STAKED | User already has an active stake |
| u107 | ERR-NOTHING-TO-COMPOUND | No stake available for compounding |
| u108 | ERR-ZERO-AMOUNT | Zero amount not allowed |

### Data Structures

**Stakes Map**
```clarity
{
    amount: uint,
    start-block: uint,
    lock-end-block: uint,
    lock-period: uint,
    compound-count: uint,
    last-compound-block: uint
}
```

**Reputation Scores Map**
```clarity
{
    base-score: uint,
    penalty-count: uint,
    total-penalties-paid: uint,
    successful-completions: uint,
    compound-participations: uint,
    last-updated-block: uint
}
```

**Stake History Map**
```clarity
{
    total-staked-all-time: uint,
    total-withdrawn: uint,
    early-withdrawals: uint,
    completed-stakes: uint
}
```

## Installation

### Prerequisites

- [Clarinet](https://github.com/hirosystems/clarinet) v1.0.0 or higher
- [Node.js](https://nodejs.org/) v16 or higher (for testing)

### Setup

1. Clone the repository:
```bash
git clone https://github.com/your-username/StakeScore.git
cd StakeScore
```

2. Install dependencies:
```bash
cd StakeScore_contract
npm install
```

3. Verify the installation:
```bash
clarinet check
```

### Running Tests

Execute the test suite using Vitest:
```bash
npm test
```

Or run tests with Clarinet:
```bash
clarinet test
```

## Usage Examples

### Staking STX

Stake 1000 STX for 1 month (Tier 2):
```clarity
(contract-call? .StakeScore stake u1000000000 u4320)
```

Stake 5000 STX for 1 year (Tier 5):
```clarity
(contract-call? .StakeScore stake u5000000000 u52560)
```

### Compounding Stakes

Add 500 STX to an existing stake:
```clarity
(contract-call? .StakeScore compound u500000000)
```

### Extending Lock Period

Extend lock by 1 month:
```clarity
(contract-call? .StakeScore extend-lock u4320)
```

### Withdrawing Stakes

Withdraw stake (applies penalty if early):
```clarity
(contract-call? .StakeScore withdraw)
```

### Querying Reputation

Get user reputation score:
```clarity
(contract-call? .StakeScore get-reputation 'SP123...)
```

Get computed score with bonuses:
```clarity
(contract-call? .StakeScore get-computed-score 'SP123...)
```

Check remaining lock time:
```clarity
(contract-call? .StakeScore get-remaining-lock-time 'SP123...)
```

## Contract Functions

### Public Functions

#### `stake (amount uint) (lock-period uint)`
Stakes STX tokens with a specified lock period.
- **Parameters**:
  - `amount`: Amount of STX to stake (in micro-STX)
  - `lock-period`: Lock duration in blocks (minimum 1,008, maximum 52,560)
- **Returns**: Tuple with staked amount, lock end block, and multiplier
- **Errors**: ERR-ZERO-AMOUNT, ERR-ALREADY-STAKED, ERR-INVALID-LOCK-PERIOD

#### `compound (additional-amount uint)`
Adds more STX to an existing stake and increments compound count.
- **Parameters**:
  - `additional-amount`: Additional STX to add (in micro-STX)
- **Returns**: Tuple with new total amount and compound count
- **Errors**: ERR-NO-STAKE-FOUND, ERR-ZERO-AMOUNT

#### `withdraw`
Withdraws entire stake. Applies 25% penalty if lock period incomplete.
- **Returns**: Tuple with withdrawn amount, penalty paid, and early withdrawal flag
- **Errors**: ERR-NO-STAKE-FOUND, ERR-INVALID-AMOUNT

#### `extend-lock (additional-blocks uint)`
Extends the lock period for an existing stake.
- **Parameters**:
  - `additional-blocks`: Additional blocks to add to lock period
- **Returns**: Tuple with new lock end block and new multiplier
- **Errors**: ERR-NO-STAKE-FOUND, ERR-INVALID-LOCK-PERIOD

### Admin Functions

#### `add-oracle (oracle-address principal)`
Adds an address as an authorized oracle (owner only).

#### `remove-oracle (oracle-address principal)`
Removes an address from authorized oracles (owner only).

#### `pause-contract`
Pauses all staking operations (owner only).

#### `unpause-contract`
Resumes staking operations (owner only).

#### `withdraw-penalties (recipient principal)`
Transfers collected penalty funds to recipient (owner only).

#### `oracle-adjust-score (user principal) (adjustment int)`
Manually adjusts a user's reputation score (owner or oracle only).

### Read-Only Functions

| Function | Description |
|----------|-------------|
| `get-stake (user principal)` | Returns stake information for a user |
| `get-reputation (user principal)` | Returns reputation score data for a user |
| `get-stake-history (user principal)` | Returns historical staking data for a user |
| `get-computed-score (user principal)` | Returns calculated score with all bonuses |
| `is-stake-locked (user principal)` | Returns true if stake is currently locked |
| `get-remaining-lock-time (user principal)` | Returns blocks remaining in lock period |
| `get-early-withdrawal-penalty (user principal)` | Returns penalty amount if withdrawn now |
| `get-total-staked` | Returns total STX staked across all users |
| `get-total-penalties` | Returns total penalties collected |
| `is-paused` | Returns contract pause state |
| `get-lock-tier-info (tier uint)` | Returns tier details (blocks, multiplier, description) |
| `is-oracle (address principal)` | Returns true if address is authorized oracle |
| `get-user-tier (user principal)` | Returns the tier number for user's stake |

## Deployment Guide

### Local Development

1. Start a local Clarinet console:
```bash
clarinet console
```

2. Deploy and interact with the contract in the REPL.

### Testnet Deployment

1. Configure your deployment in `Clarinet.toml`:
```toml
[project]
name = "StakeScore"

[[project.contracts]]
name = "StakeScore"
path = "contracts/StakeScore.clar"
```

2. Generate deployment plan:
```bash
clarinet deployment generate --testnet
```

3. Deploy to testnet:
```bash
clarinet deployment apply --testnet
```

### Mainnet Deployment

1. Generate mainnet deployment plan:
```bash
clarinet deployment generate --mainnet
```

2. Review the deployment plan carefully.

3. Deploy to mainnet:
```bash
clarinet deployment apply --mainnet
```

### Post-Deployment

1. Verify the contract is deployed by querying contract state
2. Add authorized oracles if needed:
```clarity
(contract-call? .StakeScore add-oracle 'SP_ORACLE_ADDRESS)
```

3. Monitor contract activity through Stacks Explorer

## Security Notes

### Access Control
- Contract owner is set at deployment (tx-sender) and cannot be changed
- Only the owner can pause/unpause the contract
- Only the owner can add/remove authorized oracles
- Only the owner or authorized oracles can manually adjust reputation scores

### Stake Security
- Users can only have one active stake at a time
- Lock periods are enforced at the block level
- Early withdrawal penalty (25%) is automatically calculated and retained

### Known Considerations

1. **Front-running**: Block-based timing may be susceptible to miner ordering
2. **Oracle Trust**: Manual score adjustments require trust in oracle operators
3. **Penalty Accumulation**: Collected penalties remain in contract until admin withdrawal
4. **Score Cap**: Maximum score of 1,000,000 prevents overflow but may limit very large stakers
5. **Single Stake Limitation**: Users cannot maintain multiple stakes with different lock periods

### Recommended Practices

- Audit the contract before mainnet deployment
- Start with a limited set of trusted oracles
- Monitor penalty accumulation and withdraw periodically
- Consider implementing a timelock for admin functions in production
- Test thoroughly on testnet before mainnet deployment

### Emergency Procedures

If issues are detected:
1. Pause the contract immediately using `pause-contract`
2. Investigate the issue
3. If resolution is possible, deploy fixes and unpause
4. Communicate with users about any affected stakes

## License

This project is open source. See the LICENSE file for details.

## Contributing

Contributions are welcome. Please submit pull requests with:
- Clear descriptions of changes
- Updated tests for new functionality
- Documentation updates as needed
