// usage: hooks.ts <ipa> <phigrospp.ios> [signed phigrospp.ios of an older release], fails when the pack's hooks don't
// fit in the game (scripts/ipa.ts) and tells on stderr how many more would. given the older one, prints the game's
// methods the pack may hook that a game patched with it can't, one per line
import { openAsBlob, readFileSync } from "node:fs";
import { hookable } from "./ipa.ts";

const [ipa, pack, older] = process.argv.slice(2);
const game = await openAsBlob(ipa);
const { methods, left } = await hookable(game, new Uint8Array(readFileSync(pack)));
console.error(`room for ${left} more hooks in ${ipa}`);
if (older) {
  const had = new Set((await hookable(game, new Uint8Array(readFileSync(older).subarray(64)))).methods);
  for (const method of methods) if (!had.has(method)) console.log(method);
}
