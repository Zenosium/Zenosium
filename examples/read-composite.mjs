#!/usr/bin/env node
// Read a Zenosium composite's recipe from Elysium: its name, how many shares exist, and what one share holds.
//
//   node examples/read-composite.mjs <composite address>
//   node examples/read-composite.mjs --all            every composite the factory has made
//   RPC_URL=https://... node examples/read-composite.mjs <address>
//
// Node 18 or later. No packages: plain JSON-RPC eth_call. Reads only; it never signs or sends anything.

const RPC = process.env.RPC_URL || 'https://rpc.elysium.kinetiq.xyz';
const FACTORY = '0xeC7d952736e93d5E4ab2E75403A020e726767Ea5';
const ONE_SHARE = 10n ** 18n;

const SEL = {
  name: '0x06fdde03',
  symbol: '0x95d89b41',
  decimals: '0x313ce567',
  totalSupply: '0x18160ddd',
  assets: '0x71a97305',
  previewRedeem: '0x4cdad506',
  count: '0x06661abd',
  compositeAt: '0x9e0b07d1',
};

let id = 0;
const pause = (ms) => new Promise((ok) => setTimeout(ok, ms));
// one call at a time, retried with a pause when the public RPC answers "rate limit"
async function call(to, data) {
  for (let attempt = 0; ; attempt++) {
    const r = await fetch(RPC, {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ jsonrpc: '2.0', id: ++id, method: 'eth_call', params: [{ to, data }, 'latest'] }),
    });
    const j = await r.json().catch(() => ({ error: { message: `HTTP ${r.status}` } }));
    if (!j.error) return j.result.slice(2);
    if (attempt < 6 && /rate limit|HTTP 429/i.test(j.error.message)) { await pause(500 * 2 ** attempt); continue; }
    throw new Error(`${to}: ${j.error.message}`);
  }
}

const word = (hex, i) => hex.slice(i * 64, i * 64 + 64);
const uint = (hex, i = 0) => BigInt('0x' + word(hex, i));
const addr = (w) => '0x' + w.slice(24);
const arg = (n) => n.toString(16).padStart(64, '0');

function string(hex) {
  if (hex.length === 64) return Buffer.from(hex, 'hex').toString('utf8').replace(/\0+$/, ''); // bytes32 tokens
  const off = Number(uint(hex)) / 32;
  const len = Number(uint(hex, off));
  return Buffer.from(hex.slice((off + 1) * 64, (off + 1) * 64 + len * 2), 'hex').toString('utf8');
}

function array(hex) {
  const off = Number(uint(hex)) / 32;
  const n = Number(uint(hex, off));
  return Array.from({ length: n }, (_, i) => word(hex, off + 1 + i));
}

function units(v, decimals) {
  const d = 10n ** BigInt(decimals);
  const frac = (v % d).toString().padStart(decimals, '0').replace(/0+$/, '');
  return (v / d).toString() + (frac ? '.' + frac : '');
}

async function token(a) {
  const sym = await call(a, SEL.symbol);
  const dec = await call(a, SEL.decimals);
  return { symbol: string(sym), decimals: Number(uint(dec)) };
}

async function show(composite) {
  const name = await call(composite, SEL.name);
  const symbol = await call(composite, SEL.symbol);
  const supply = await call(composite, SEL.totalSupply);
  const assets = await call(composite, SEL.assets);
  const perShare = await call(composite, SEL.previewRedeem + arg(ONE_SHARE));
  const list = array(assets).map(addr);
  const amounts = array(perShare).map((w) => BigInt('0x' + w));
  const meta = [];
  for (const a of list) meta.push(await token(a));
  console.log(`\n${string(name)} (${string(symbol)})  ${composite}`);
  console.log(`  shares in existence: ${units(uint(supply), 18)}`);
  console.log('  one share holds:');
  list.forEach((a, i) => console.log(`    ${units(amounts[i], meta[i].decimals).padStart(24)} ${meta[i].symbol.padEnd(10)} ${a}`));
}

const target = process.argv[2];
if (!target) {
  console.error('usage: node examples/read-composite.mjs <composite address> | --all');
  process.exit(1);
}
if (target === '--all') {
  const n = Number(uint(await call(FACTORY, SEL.count)));
  console.log(`${n} composite(s) made by the factory ${FACTORY}`);
  // the factory numbers composites from 1
  for (let i = 1; i <= n; i++) await show(addr(await call(FACTORY, SEL.compositeAt + arg(BigInt(i)))));
} else if (/^0x[0-9a-fA-F]{40}$/.test(target)) {
  await show(target);
} else {
  console.error('not an address: ' + target);
  process.exit(1);
}
