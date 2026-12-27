# FightPay – A Blockchain-Based Boxing Payout dApp

FightPay is a degree project that explores transparent, traceable payouts for boxing events. Before a match, the creator deposits the purse in a smart contract and sets the amounts that each recipient can claim for a win, loss or draw. A designated wallet reports the result. Each eligible wallet then withdraws its share.

## Architecture and wallet roles

The [Solidity contract](contracts/src/FightPay.sol) holds the funds, assigns each agreement an ID and enforces its payout rules. The [React frontend](frontend/src/) uses Vite and ethers.js to preview payouts, look up agreements and request transactions through MetaMask. The contract stores the agreement and withdrawal history on the selected blockchain. Foundry provides Forge for builds and tests, Cast for terminal transactions and Anvil for the local demo.

| Role | Responsibility |
| --- | --- |
| Creator | Creates and funds an agreement in one transaction. Can also be a recipient. Claims any remainder after a match, or the full purse after cancellation. |
| Mock Oracle | The wallet specified at deployment. It manually reports one final result per agreement. **Win and Loss always refer to Boxer A.** |
| Recipient | One of up to five distinct wallet addresses, each with a name and a payout rule for each match outcome. Each wallet claims its entitlement once per agreement. |

For each outcome, FightPay deducts all fixed amounts first. Every recipient's whole-number percentage applies to the same remaining purse. Fixed amounts together must fit within the purse, and the percentages for that outcome can total at most 100%. Unallocated funds and rounding remainders go to the creator.

## Run locally with Anvil

Use Bash (Git Bash on Windows), Foundry with `anvil`, `forge` and `cast` on your PATH, Node.js 22.12 or later with npm, and a browser with MetaMask. Start each terminal in the repository root. If you already have this demo running, keep the same Anvil instance and configured contract address and go straight to the walkthrough.

### 1. Start the local chain

In the first terminal, run:

```bash
anvil
```

Leave it running. Anvil prints a list of funded accounts. Copy the **public address** of account `(0)` for the deployment. In MetaMask, choose two distinct accounts you control and copy their public addresses. The walkthrough calls them **Creator** and **Oracle**. The Oracle wallet will also act as the coach receiving a payout.

### 2. Fund the demo wallets and deploy

In a second terminal, run the following and paste the three public addresses when prompted. These commands use the unlocked Anvil account only on your local node. Each demo wallet receives enough local test ETH to sign transactions.

```bash
cd contracts
rpc=http://127.0.0.1:8545
cast chain-id --rpc-url "$rpc"
```

Check that the result is `31337`, then continue in the same terminal:

```bash
read -rp "Anvil account (0) public address: " deployer
read -rp "Creator public address: " creator
read -rp "Oracle public address: " oracle
cast send "$creator" --value 5ether --unlocked --from "$deployer" --rpc-url "$rpc"
cast send "$oracle" --value 1ether --unlocked --from "$deployer" --rpc-url "$rpc"
forge create src/FightPay.sol:FightPay --broadcast --unlocked --from "$deployer" \
  --rpc-url "$rpc" --constructor-args "$oracle"
```

Copy the contract address printed after **Deployed to**. Starting a fresh default Anvil instance resets the chain. After a reset, repeat the funding and deployment steps and use the new deployment output.

### 3. Connect the frontend

In a third terminal:

```bash
cd frontend
npm ci
cp -n .env.example .env.local
```

In `frontend/.env.local`, set `VITE_FIGHTPAY_ANVIL_ADDRESS` to the **Deployed to** address. For optional Sepolia access, set `VITE_FIGHTPAY_SEPOLIA_ADDRESS` to `0x6786370745b8cC6F5166a8dEd77A8b6FDb83ac49`. Then run:

```bash
npm run dev
```

Open the local URL printed by Vite in the browser with MetaMask. Choose **Connect MetaMask**, allow the two demo accounts to connect, select the Creator account and click **Anvil**. If prompted to add the network, check the RPC URL (`http://127.0.0.1:8545`), chain ID (`31337`) and currency (`ETH`). Check the address and network in the FightPay header whenever you switch accounts.

## Demo walkthrough

1. **Create and fund.** As Creator, open **Create agreement**. Enter Alex as Boxer A, Sam as Boxer B and `1` test ETH as the purse. Add a recipient named Coach using the Oracle wallet address. Enter the rules below and compare the payout preview with the expected amounts.

   | Result | Fixed (ETH) | Share (%) | Coach receives (ETH) | Creator remainder (ETH) |
   | --- | ---: | ---: | ---: | ---: |
   | Win | 0.2 | 50 | 0.6 | 0.4 |
   | Loss | 0.1 | 0 | 0.1 | 0.9 |
   | Draw | 0 | 50 | 0.5 | 0.5 |

2. Click **Create & Fund** and confirm in MetaMask. Copy the agreement ID from the success message. Open **Find agreement**, enter that ID and click **Look up**. Check that the status is **Pending** and the available withdrawal is zero.
3. **Report a win for Alex.** Switch to Oracle in MetaMask. On the agreement, choose **Win** under **Final result**, click **Submit final result** and confirm. Once mined, the status reads **Win**.
4. **Withdraw both shares.** Staying on Oracle, check that **Your withdrawal** shows `0.6 ETH` and click **Withdraw payout**. Confirm and look for **Already withdrawn**. Switch back to Creator and withdraw the `0.4 ETH` remainder. Wallet balance changes also reflect gas fees.
5. **Demonstrate a cancellation.** As Creator, create and fund a second agreement with the same inputs. Look up its new ID. Switch to Oracle and submit **Cancelled**. Switch back to Creator, check that `1 ETH` is available and select **Withdraw refund**. The first agreement keeps its original result.

## Run the contract tests

From the repository root:

```bash
cd contracts
forge build
forge test
```

The [Foundry suite](contracts/test/FightPay.t.sol) runs independently of MetaMask and the running Anvil node. It covers funding and recipient validation, oracle authorization, payouts for each outcome, cancellation refunds, double withdrawals and isolation between agreements. The suite passed all 23 tests for the Sepolia deployment.

## Sepolia deployment and limitations

The public deployment uses **Ethereum Sepolia** (chain ID `11155111`) at `0x6786370745b8cC6F5166a8dEd77A8b6FDb83ac49`. The frontend selects the deployment from the active MetaMask network. Agreement IDs and balances are independent on Anvil and Sepolia. [Deployment record and transaction receipt](docs/deployment.md)

**If the Mock Oracle never reports, the purse stays locked indefinitely.** The oracle address is fixed at deployment. Only that wallet can report a result, including **Cancelled**, and a reported result is final. The contract has no timeout refund. The demo uses test ETH and fictional names because agreement details and wallet addresses are publicly readable on Sepolia.
