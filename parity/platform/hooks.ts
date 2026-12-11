// usage: hooks.ts <ipa> <mod folder> <mod folder>, the game's methods the sources of one may hook and the other not,
// with the strings and names (build-ios.ts's) that make them differ. temporary, deleted at NJ
import { openAsBlob, readFileSync, globSync } from "node:fs";
import { hookable } from "../../scripts/ipa.ts";

const [ipa, ...mods] = process.argv.slice(2);
const LUA = /--\[(=*)\[.*?\]\1\]|--[^\n]*|"((?:[^"\\\n]|\\.)*)"|'((?:[^'\\\n]|\\.)*)'|\[(=*)\[(.*?)\]\4\]/gsu;
const C = /\/\/[^\n]*|\/\*.*?\*\/|'(?:[^'\\\n]|\\.)*'|"((?:[^"\\\n]|\\.)*)"/gsu;
const NAME = "[A-Za-z_][\\p{L}\\p{N}_]*";

// what make ios packs as "hooks" from the Makefile's HOOKED
function hooks(mod: string) {
  const strings = new Set<string>();
  const names = new Set<string>();
  const sources = ["phigrospp/*.c", "phigrospp/*.zig", "phigrospp/lua/*.lua", "mods/*.lua", "mods/*/*.lua"].flatMap(
    (glob) => globSync(glob, { cwd: mod }),
  );
  for (const path of sources) {
    const text = readFileSync(`${mod}/${path}`, "utf8");
    const lua = path.endsWith(".lua");
    for (const [name] of text.matchAll(new RegExp(NAME, "gu"))) names.add(name);
    for (const match of text.matchAll(lua ? LUA : C))
      for (const group of lua ? [2, 3, 5] : [1]) if (match[group]) strings.add(match[group]);
    for (const [, key] of lua ? text.matchAll(new RegExp(`(${NAME})\\s*=(?!=)`, "gu")) : []) strings.add(key);
  }
  return { strings, names };
}

const game = await openAsBlob(ipa);
const sets = [];
for (const mod of mods) {
  const { strings, names } = hooks(mod);
  const json = Buffer.from(JSON.stringify({ strings: [...strings].sort(), names: [...names].sort() }));
  const pack = Buffer.concat([Buffer.from(`phigros++ ios 1 0\nhooks\n${json.length}\n`), json]);
  const found = await hookable(game, new Uint8Array(pack));
  sets.push({ mod, strings, names, list: found.join("\n"), found: new Set(found), count: found.length });
}
const [a, b] = sets;
console.log(`${a.mod}: ${a.count}, ${b.mod}: ${b.count}`);
for (const [x, y] of [[a, b], [b, a]])
  for (const method of x.found)
    if (!y.found.has(method)) {
      const split = method.lastIndexOf("$$");
      const name = method.slice(split + 2);
      const missing = [
        ...(y.strings.has(name) ? [] : [`string ${name}`]),
        ...method.slice(0, split).split(/[.<>]/).filter((part) => part && !y.names.has(part)).map((n) => `name ${n}`),
      ];
      console.log(`only ${x.mod}: ${method} (${y.mod} lacks ${missing.join(", ")})`);
    }
process.exit(a.list === b.list ? 0 : 1);
