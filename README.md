# BountyRaffle (Foundry)


## Idea
`BountyRaffle` lets an instructor create challenge rounds where students pay a small entry fee. After the round closes, one winner is drawn and receives most of the pooled amount, while a protocol/instructor fee is retained.

## Tech
- Solidity (`0.8.24`)
- Foundry
- Optional Chainlink VRF + Automation integration

## Repository structure
- `src/BountyRaffle.sol` — main contract
- `src/interfaces/*` — minimal interfaces for automation/VRF tasks
- `test/BountyRaffle.t.sol` — starter tests
- `script/DeployBountyRaffle.s.sol` — starter deployment script

## Quick start
1. Install Foundry
2. Clone repo
3. Install test utils
   - `forge install foundry-rs/forge-std --no-commit`
4. Run tests
   - `forge test -vv`

## Notes
- Keep PRs focused and small.
- Add tests for each functional change.

