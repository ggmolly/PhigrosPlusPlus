// usage: hooks.ts <ipa> <phigrospp.ios> <signed phigrospp.ios of an older release>, prints the game's methods the
// first pack may hook that a game patched with the older one can't (scripts/ipa.ts), one per line
import { openAsBlob, readFileSync } from "node:fs";
import { hookable } from "./ipa.ts";

// never hooked, only named as if they were: the Stats, Resume and Color labels, a class typeof() takes, and android's
// own Process
const NAMESAKES = ["Setting$$Stats", "E7.Native.NativeSource$$Resume", "UnityEngine.Transform$$.ctor",
  "UnityEngine.EventSystems.StandaloneInputModule$$Process", "UnityEngine.GL$$Color", "UnityEngine.Color$$.ctor",
  "UnityEngine.Color$$op_Implicit"];

const [ipa, pack, older] = process.argv.slice(2);
const game = await openAsBlob(ipa);
const had = new Set([...NAMESAKES, ...(await hookable(game, new Uint8Array(readFileSync(older).subarray(64))))]);
for (const method of await hookable(game, new Uint8Array(readFileSync(pack))))
  if (!had.has(method)) console.log(method);
