#!/usr/bin/env bash
# writes build/phigrospp.bundle (see bundle.zig): the core lua in load order, the recovery words, the classes mods reach
# (samuelle/), the java classes' dex (make builds it), the font of ui.safeDialog (github.com/Omnibus-Type/Saira, OFL, its
# latin letters only), Phira's shader presets and the built-in mods, behind a
# "phigros++ <native> <version> <platform>:<game>... hooks:<version>" line and the size of the files, which follow as raw deflate. build-lib.sh and release.sh run this
set -euo pipefail
MOD=$(dirname "$(dirname "$(realpath "$0")")")
SRC=$MOD/phigrospp
CORE="samuelle/access prelude ios settings net engine samuelle/dialog android icons toast screens document identity pages game extras modifiers replay charts levels sync player picker leaderboard skin update samuelle/permissions samuelle/wall samuelle/globals mods catalog"
for file in "$SRC"/lua/*.lua "$SRC"/samuelle/*.lua; do
  name=${file#"$SRC"/} && name=${name#lua/} && name=${name%.lua}
  [[ " $CORE " == *" $name "* ]] || { echo "bundle.sh: $name.lua is not in CORE" >&2; exit 1; }
done
mkdir -p "$MOD/build"

node -e '
  const fs = require("fs"), zlib = require("zlib");
  const [here, mods, out, ...core] = process.argv.slice(1);
  const words = (file) => fs.readFileSync(`${here}/${file}`, "utf8").trim().split(/\s+/).join(" ");
  const files = core.map((name) => [`core/${name}.lua`, `${here}/${name.includes("/") ? name : `lua/${name}`}.lua`]);
  files.push(["HOOKS", `${here}/HOOKS`], ["words.txt", `${here}/words.txt`], ["samuelle/classes.txt", `${here}/samuelle/classes.txt`],
    ["java.dex", `${here}/../build/java.dex`], ["saira.ttf", `${here}/saira.ttf`]);
  const walk = (dir, prefix) => fs.readdirSync(dir).sort().filter((name) => !/^[._]/.test(name)).forEach((name) => {
    if (fs.statSync(`${dir}/${name}`).isDirectory()) walk(`${dir}/${name}`, `${prefix}${name}/`);
    else files.push([`${prefix}${name}`, `${dir}/${name}`]);
  });
  walk(`${here}/shaders`, "shaders/");
  walk(mods, "mods/");
  const header = `phigros++ ${words("NATIVE")} ${words("VERSION")} ${words("GAMES")} hooks:${words("HOOKS")}\n`;
  const parts = [];
  for (const [name, file] of files) {
    const data = fs.readFileSync(file);
    parts.push(Buffer.from(`${name}\n${data.length}\n`), data);
  }
  const all = Buffer.concat(parts);
  const deflated = zlib.deflateRawSync(all, { level: 9 });
  fs.writeFileSync(out, Buffer.concat([Buffer.from(`${header}${all.length}\n`), deflated]));
' "$SRC" "$MOD/mods" "$MOD/build/phigrospp.bundle" $CORE
