# How a composite works

A composite is a single token with a fixed list of other tokens behind it. Every share is a claim on the same slice
of each one. This page covers minting, redeeming, the HYPE zap, value per share against pool price, rewards, the burn that making one costs, and what
can go wrong. The live version, with diagrams, is at [zenosium.com/how-it-works](https://zenosium.com/how-it-works).

## 1. What a composite holds

Whoever makes a composite picks between one and sixteen tokens and how much of each goes into the first share. That
list, the recipe, can never change afterwards.

If one share holds 2 AAA, 50 BBB and 0.5 WHYPE, then a thousand shares mean the composite holds 2,000 AAA, 50,000 BBB
and 500 WHYPE. Prices move, so what a share is worth moves with them, while the amounts behind a share stay put unless
something is added to the composite, such as collected rewards. Nothing is ever traded inside, so nothing rebalances.

Nobody owns a composite. Nobody can pause it, change it or take a fee from it.

## 2. Minting and redeeming

Put the tokens in, get shares. Hand shares back, get the tokens. No trade happens, so no price is involved.

- **Mint:** bring each token in the proportion the composite already holds and receive new shares. Amounts are worked
  out to each token's smallest unit and rounded up by less than one unit, so holders never lose a fraction to a new
  minter. `previewMint(shares)` gives the exact amounts; `mint(shares, to, maxIn)` takes them.
- **Redeem:** hand shares back and receive your part of every token, rounded down by less than one unit.
  `previewRedeem(shares)` gives the amounts; `redeem(shares, to, skipMask, minOut)` pays them. Redeeming needs no
  pool, no price and nobody's permission: it is the way out that keeps working when things around the composite do
  not. `skipMask` lets you leave a token behind if it stops transferring.

## 3. Buying and selling with HYPE

You do not need to hold the tokens first. `CompositeZap` buys each token with HYPE and mints your shares, all in one
transaction.

You say how many shares you want. The zap works out how much of each token that takes and buys each one along its own
route of Uniswap v4 pools: a direct HYPE pool for one, a hop through USDC for another, a plain one-for-one wrap for
WHYPE. Then it mints your shares. HYPE that was not needed comes back in the same transaction.

Before you send, the trade is quoted by rehearsing it on the chain as it stands. You set a limit for each token: if any
token would cost more than its limit when the transaction lands, the whole trade is cancelled and only the gas is
spent. Selling runs the same road backwards: your shares are redeemed and each token is sold for HYPE.

## 4. Value per share and pool price

What a share holds and what a share trades for are two different numbers.

- **Value per share** is what the tokens behind one share are worth at their own market prices. Anyone can mint or
  redeem at exactly what a share holds; minting and redeeming never change it.
- **Pool price** is what shares trade for in a composite's own Uniswap v4 pool, which anyone can open and add
  liquidity to. It can sit above value (a premium) or below it (a discount). When the gap pays for the fees, traders
  mint and sell, or buy and redeem, and the two come back together. A gap of a few percent is normal.

## 5. Rewards flowing in

Some launch tokens pay their holders. When a composite is made, its creator can flag launch tokens whose holder
rewards the composite should collect (`claimMask`); the token those rewards are paid in has to be part of the recipe
too. Collecting is called a harvest. Anyone can call `harvest(mask)`, and every mint does one first, so nobody can mint
just ahead of a payout and take part of it. Harvested rewards add to what every share holds. The flags cannot be
changed later.

## 6. Making one burns 10,000 $ZENOSIUM

Composites are made through `CompositeFactoryV2`. Every create takes exactly 10,000 $ZENOSIUM from the creator and
destroys it with the token's own `burn()` in the same transaction, then checks that the total supply fell by exactly
that much. Nobody receives it, the factory keeps nothing, and the amount cannot be changed. Approve the factory for the
10,000 first; if the create fails for any reason, the burn is undone with it. Minting, redeeming, buying and selling a
composite burn nothing. The eight examples were made earlier through the first factory, without a burn.

## 7. What can go wrong

A composite is a container. It makes none of the tokens inside it less risky, and it brings a few risks of its own.

- **Prices move.** A share is worth what its tokens are worth. Nothing inside rebalances or stops a loss.
- **Thin pools cost money.** The zap pays every pool's fee and moves thin pools against you. Limits stop a trade that
  got worse; they do not make the price fair.
- **Wide limits invite trouble.** Someone who sees your transaction coming can push the price toward your limit.
- **A token can stop working.** An issuer can freeze, pause or tax its token. Minting then stops for that composite;
  redeeming still works, leaving the stuck token behind.
- **A reward claim can break.** If a flagged payout starts failing, minting and zap buys stop until it works again.
- **The pool can sit far from value.** Look at both before you trade.
- **Not audited.** The contracts have tests and one internal review, but no external audit, and nobody can patch
  them. If a flaw turns up, the way out is to redeem.

Nothing here is financial advice. Composites can lose value, and some of the tokens inside can lose all of it.
