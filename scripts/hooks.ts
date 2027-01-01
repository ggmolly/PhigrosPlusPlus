// usage: hooks.ts <ipa> <phigrospp.ios> <signed phigrospp.ios of an older release>, prints the game's methods the first
// pack may hook that a game patched with the older one can't (scripts/ipa.ts), one per line
import { openAsBlob, readFileSync } from "node:fs";
import { hookable } from "./ipa.ts";

// never hooked, only named as if they were: the Stats and Color labels, and android's own Process
const NAMESAKES = ["Setting$$Stats", "UnityEngine.EventSystems.StandaloneInputModule$$Process", "UnityEngine.GL$$Color",
  "UnityEngine.Color$$op_Implicit"];

const [ipa, pack, older] = process.argv.slice(2);
const game = await openAsBlob(ipa);
const { prepared } = await hookable(game, new Uint8Array(readFileSync(older).subarray(64)));
const had = new Set([...NAMESAKES, ...prepared]);
const { named } = await hookable(game, new Uint8Array(readFileSync(pack)));
for (const method of named) if (!had.has(method)) console.log(method);
