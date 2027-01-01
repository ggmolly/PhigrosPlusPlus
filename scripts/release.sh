#!/usr/bin/env bash
# usage: release.sh [--keygen], signs a release into out/ with the release key's seed (PHIGROSPP_SIGNING_KEY, or the
# file KEY below), or makes a new key: its seed to KEY, its public half to phigrospp/release.pub
set -euo pipefail
MOD=$(dirname "$(dirname "$(realpath "$0")")")
KEY=${XDG_CONFIG_HOME:-$HOME/.config}/phigrospp/release.key

if [ "${1:-}" = --keygen ]; then
  [ ! -e "$KEY" ] || { echo "$KEY exists, move it away first" >&2; exit 1; }
  mkdir -p "$(dirname "$KEY")"
  (umask 077 && node -e '
    const crypto = require("crypto"), fs = require("fs");
    const { publicKey, privateKey } = crypto.generateKeyPairSync("ed25519");
    fs.writeFileSync(process.argv[1], publicKey.export({ format: "der", type: "spki" }).subarray(-32).toString("hex") + "\n");
    fs.writeFileSync(process.argv[2], privateKey.export({ format: "der", type: "pkcs8" }).subarray(-32).toString("hex") + "\n");
  ' "$MOD/phigrospp/release.pub" "$KEY")
  echo "new key: seed in $KEY (back it up offline), public half in phigrospp/release.pub"
  exit
fi

[ -n "${PHIGROSPP_SIGNING_KEY:-}" ] || PHIGROSPP_SIGNING_KEY=$(cat "$KEY")
export PHIGROSPP_SIGNING_KEY
[ -f "$MOD/build/libphigrospp.so" ] || { echo "build/libphigrospp.so is missing, run make lib" >&2; exit 1; }
[ -f "$MOD/build/phigrospp.ios" ] || { echo "build/phigrospp.ios is missing, run make ios" >&2; exit 1; }
# the lua runs on the apps of every release since phigrospp/PATCH's, which lack the functions the zig gave it after
natives() { grep -ohE '(\.name = |setfield\(L, -2, )"\w+"' | grep -oE '\w+"$' | tr -d '"' | sort -u; }
for LINE in $(cat "$MOD/phigrospp/PATCH"); do
  PATCH=${LINE#*:}
  [ "$PATCH" != "$(cat "$MOD/phigrospp/VERSION")" ] || continue
  NEW=$(comm -13 <(git -C "$MOD" grep -h '"' "v$PATCH" -- 'phigrospp/*.zig' | natives) <(cat "$MOD"/phigrospp/*.zig | natives))
  [ -z "$NEW" ] || echo "${LINE%:*} apps of $PATCH lack" $NEW"; the lua must check for them, or phigrospp/PATCH name this release" >&2
done
# a game patched with the release PATCH has for ios must hook everything this one does, or its players taking it in the
# game would lose phigros++: update.lua sends them to patch the game again when PATCH names this release
PATCH=$(sed -n 's/^ios://p' "$MOD/phigrospp/PATCH")
if [ "$PATCH" != "$(cat "$MOD/phigrospp/VERSION")" ]; then
  gh release download "v$PATCH" -R ggmolly/PhigrosPlusPlus -p phigrospp.ios -O "$MOD/build/patch.ios" --clobber
  NEW=$(node "$MOD/scripts/hooks.ts" "${IPA:-$MOD/../apks/Phigros-ios-4.2.0/Phigros.ipa}" "$MOD/build/phigrospp.ios" "$MOD/build/patch.ios")
  [ -z "$NEW" ] || { printf 'a game patched with %s cant hook:\n%s\nset its ios line of phigrospp/PATCH to phigrospp/VERSION\n' \
    "$PATCH" "$NEW" >&2; exit 1; }
fi
"$MOD/scripts/bundle.sh"
mkdir -p "$MOD/out"
cp "$MOD/build/libphigrospp.so" "$MOD/out/libphigrospp.so"
cp "${DISCORD:?}/jni/arm64-v8a/libdiscord_partner_sdk.so" "$MOD/out/libdiscord_partner_sdk.so"
cp "$MOD/build/discord.dex" "$MOD/out/discord.dex"
cp "${DISCORD_IOS:?}" "$MOD/out/libdiscord_partner_sdk.dylib"
grep -qa "$(sha256sum "$DISCORD_IOS" | cut -d' ' -f1)" "$MOD/build/phigrospp.ios" ||
  { echo "$DISCORD_IOS isn't the sdk scripts/build-ios.ts names" >&2; exit 1; }
# the bundle, its first line, and for the installer (patcher/) a manifest of what it patches the game with:
# "phigros++ installer 3", then "version", "native", "games" (android's, the installer's platform) and
# "lib", "sdk", "dex" lines (sha256 and size of libphigrospp.so, libdiscord_partner_sdk.so, discord.dex). the number is
# what the release needs of the installer, an older one asks to be updated: 2 is an app opened by phigrospp:// links,
# 3 has discord's sdk. and what phigros.tools patches the ios game with (scripts/build-ios.ts), signed like the bundle
node -e '
  const crypto = require("crypto"), fs = require("fs");
  const [bundle, trusted, out, ios] = process.argv.slice(1);
  const seed = Buffer.from(process.env.PHIGROSPP_SIGNING_KEY.trim(), "hex");
  const pkcs8 = Buffer.concat([Buffer.from("302e020100300506032b657004220420", "hex"), seed]);
  const key = crypto.createPrivateKey({ key: pkcs8, format: "der", type: "pkcs8" });
  const pub = crypto.createPublicKey(key).export({ format: "der", type: "spki" }).subarray(-32).toString("hex");
  if (pub !== fs.readFileSync(trusted, "ascii").trim()) throw new Error("the signing key isnt the key of phigrospp/release.pub");
  const sign = (message) => Buffer.concat([crypto.sign(null, message, key), message]);
  const message = fs.readFileSync(bundle);
  const [, native, version, ...games] = message.subarray(0, message.indexOf(10)).toString().split(" ");
  const file = (name) => {
    const data = fs.readFileSync(`${out}/${name}`);
    return `${crypto.createHash("sha256").update(data).digest("hex")} ${data.length}`;
  };
  const android = games.filter((game) => game.startsWith("android:")).map((game) => game.slice("android:".length));
  const manifest = ["phigros++ installer 3", `version ${version}`, `native ${native}`, `games ${android.join(" ")}`,
    `lib ${file("libphigrospp.so")}`, `sdk ${file("libdiscord_partner_sdk.so")}`, `dex ${file("discord.dex")}`, ""]
    .join("\n");
  fs.writeFileSync(`${out}/phigrospp.bundle`, sign(message));
  fs.writeFileSync(`${out}/phigrospp.version`, message.subarray(0, message.indexOf(10) + 1));
  fs.writeFileSync(`${out}/phigrospp.installer`, sign(Buffer.from(manifest)));
  fs.writeFileSync(`${out}/phigrospp.ios`, sign(fs.readFileSync(ios)));
' "$MOD/build/phigrospp.bundle" "$MOD/phigrospp/release.pub" "$MOD/out" "$MOD/build/phigrospp.ios"
echo "signed: $MOD/out/ ($(head -1 "$MOD/out/phigrospp.version"))"
