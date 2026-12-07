<p align="center">
  <img src="assets/zenosium-logo.png" width="120" alt="Zenosium">
</p>

<h1 align="center">Zenosium</h1>

<p align="center"><b>Composites on Elysium.</b><br>
One token with a fixed list of other tokens behind it. Make one, mint it, redeem it, trade it.</p>

<p align="center">
  <a href="https://zenosium.com">Website</a> ·
  <a href="https://zenosium.com/create">Create</a> ·
  <a href="https://zenosium.com/how-it-works">How it works</a> ·
  <a href="https://zenosium.com/docs">Docs</a> ·
  <a href="https://x.com/zenosium">X</a> ·
  <a href="https://github.com/Zenosium">GitHub</a>
</p>

---

## Official links

| | |
|---|---|
| Website | [zenosium.com](https://zenosium.com) |
| X | [@zenosium](https://x.com/zenosium) |
| GitHub | [github.com/Zenosium](https://github.com/Zenosium) |
| Token | $ZENOSIUM |
| CA | `0x6e1902dd38312E5A384F983164A99Cb75506B7eE` on Elysium: [explorer](https://elysium.kinetiq.xyz/explorer/address/0x6e1902dd38312E5A384F983164A99Cb75506B7eE) · [buy on Montra](https://montramarkets.xyz/token/0x6e1902dd38312e5a384f983164a99cb75506b7ee). This is the only Zenosium token. |
| Chain | Elysium (chain id 99901, gas in HYPE) |

## What a composite is

A composite is a single ERC-20 with a fixed list of up to sixteen tokens behind it. Every share is a claim on the same
slice of each one.

- **The recipe is fixed for good.** Whoever makes a composite picks the tokens and how much of each goes into one
  share. That list never changes afterwards. Nothing is traded inside, so nothing rebalances.
- **Nobody owns it.** No owner, no pause, no fee, no upgrade. Each composite is a minimal clone made by the factory.
- **Mint and redeem in kind.** Bring each token in the proportion the composite holds and receive new shares (rounded
  up by under one unit), or hand shares back and receive your part of every token (rounded down). No pool, no price,
  nobody's permission.
- **Buy and sell with HYPE.** The zap buys every token along its own route of Uniswap v4 pools, mints your shares and
  returns unspent HYPE, all in one transaction. Selling runs the same road backwards.
- **Its own market.** Anyone can open a Uniswap v4 pool for a composite's shares and add liquidity. Value per share and
  pool price are two numbers; minting and redeeming keep them close.
- **Rewards flow in.** A creator can flag launch tokens whose holder rewards the composite collects. Harvested rewards
  add to what every share holds.

## Burn to create

Making a composite burns 10,000 $ZENOSIUM. `CompositeFactoryV2` takes exactly 10,000 $ZENOSIUM from the creator and
destroys it with the token's own `burn()`, in the same transaction that makes the composite, and checks that the total
supply fell by exactly that much. Nobody receives it: the factory has no owner, no setting and no fee, keeps nothing,
and the token and the amount are fixed in the contract. If the create fails, the burn is undone with it. Minting,
redeeming and trading a composite burn nothing.

More in [docs/how-it-works.md](docs/how-it-works.md) and on [zenosium.com/how-it-works](https://zenosium.com/how-it-works).

## Contracts (Elysium, chain id 99901)

| Contract | Address |
|---|---|
| CompositeFactoryV2 (every create burns 10,000 $ZENOSIUM) | [`0xA73b064Ec62d7fE563fe73Fa445A14E409d5523b`](https://elysium.kinetiq.xyz/explorer/address/0xA73b064Ec62d7fE563fe73Fa445A14E409d5523b) |
| Composite implementation (v2) | [`0x2A12B4F7fB572413645C2e0a1E265f05BF2E391c`](https://elysium.kinetiq.xyz/explorer/address/0x2A12B4F7fB572413645C2e0a1E265f05BF2E391c) |
| CompositeFactory (first factory, made the eight examples) | [`0xeC7d952736e93d5E4ab2E75403A020e726767Ea5`](https://elysium.kinetiq.xyz/explorer/address/0xeC7d952736e93d5E4ab2E75403A020e726767Ea5) |
| Composite implementation (first factory) | [`0xe930da7A704AF46545cdCc21ca1712497b696E63`](https://elysium.kinetiq.xyz/explorer/address/0xe930da7A704AF46545cdCc21ca1712497b696E63) |
| CompositeZap | [`0x117A76a12f581C37CEc2f090790CD8a398e64B7A`](https://elysium.kinetiq.xyz/explorer/address/0x117A76a12f581C37CEc2f090790CD8a398e64B7A) |

The zap works with composites from both factories. Source verified on [Sourcify](https://sourcify.dev). Addresses in
[`deployments/elysium.json`](deployments/elysium.json) and [`deployments/elysium-v2.json`](deployments/elysium-v2.json),
ABIs in [`abi/`](abi).

## Example composites

Eight examples went live on 2026-12-07, made through the same factory as any other composite: [Megacap](https://zenosium.com/c/0xD8ea3497c64896047A0365a73DF056fbb943534f) · [Bedrock](https://zenosium.com/c/0x27893358A8c478044BB595197C918C447FC96426) · [AI Boom](https://zenosium.com/c/0xc5597B801AC4CB72799e20d43bA98D2d04d1AaF4) · [Meme Mania](https://zenosium.com/c/0x14af15F946BBFD289DbcdeFbd11b8Fb911078A5E) · [Kael](https://zenosium.com/c/0x58a9CfaC1EFC8F9fc82800BF437Fbbb7fb536A9F) · [Hope](https://zenosium.com/c/0xA1916D55b376a0943dB451ca091e69Ac863da425) · [Montq](https://zenosium.com/c/0x9e0C9B9cD5D17621f42356be6382AfFd0Fa6348b) · [Top Launched Basket](https://zenosium.com/c/0x44f46Ae05817fD076BfFCcBb03aABD0475e76C2a).
They use mixes shown on Montra Composites. Zenosium is not affiliated with Montra.

A composite's own address is not the Zenosium token. The only Zenosium token is $ZENOSIUM, with the CA in [Official links](#official-links).

## What is in this repository

This is a public part of Zenosium, not the whole build.

| Path | What |
|---|---|
| [`contracts/src`](contracts/src) | `Composite`, `CompositeFactory`, `CompositeFactoryV2`, `CompositeZap`, their interfaces and the `Exact` math library |
| [`contracts/test`](contracts/test) | Unit, fuzz and invariant tests (Foundry), including the burn tests for `CompositeFactoryV2` |
| [`abi/`](abi) | ABIs of the four contracts |
| [`deployments/`](deployments) | Contract addresses on Elysium |
| [`docs/`](docs) | How a composite works: mint, redeem, the HYPE zap, pool price, rewards, risks |
| [`examples/read-composite.mjs`](examples/read-composite.mjs) | Read any composite's recipe from Elysium. Node 18 or later, no packages |

The website, its data service and the operating tools are not published here.

### Run the tests

```bash
git clone --recursive https://github.com/Zenosium/Zenosium
cd Zenosium/contracts
forge test
```

Solidity 0.8.28, `via_ir`, EVM `cancun`. Libraries are pinned as submodules: forge-std v1.11.0,
OpenZeppelin Contracts and Contracts Upgradeable v5.4.0.

### Read a composite

```bash
node examples/read-composite.mjs 0xD8ea3497c64896047A0365a73DF056fbb943534f
```

## What can go wrong

A composite is a container. It makes none of the tokens inside it less risky, and it brings risks of its own:
prices move, thin pools cost money, a token's issuer can freeze or tax it, a flagged reward claim can stop minting,
and a composite's own pool can sit far from what a share holds. The contracts have tests and one internal review,
but no external audit, and nobody can patch them: if a flaw turns up, the way out is to redeem. Nothing here is
financial advice. Read [What can go wrong](https://zenosium.com/how-it-works#risks) before you use it.

## License

[MIT](LICENSE)
