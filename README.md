<div align="center">

<img src="assets/banner.webp" alt="Phigros++" width="100%">

**A Lua mod loader for Phigros, with replays, multiplayer rooms, friends and fan charts built in.**

[![Release](https://img.shields.io/github/v/release/ggmolly/PhigrosPlusPlus?color=8e6ff7)](https://github.com/ggmolly/PhigrosPlusPlus/releases/latest)
[![phigros.tools](https://img.shields.io/website?url=https%3A%2F%2Fphigros.tools&label=phigros.tools)](https://phigros.tools)
[![Discord](https://img.shields.io/discord/1571608099385770104?label=Discord&logo=discord&logoColor=white&color=5865f2)](https://discord.gg/SY377cGuAn)
[![License](https://img.shields.io/github/license/ggmolly/PhigrosPlusPlus)](LICENSE)

[Install](https://github.com/ggmolly/PhigrosPlusPlus-Installer/releases/latest) · [phigros.tools](https://phigros.tools) · [Wiki](https://github.com/ggmolly/PhigrosPlusPlus/wiki) · [Discord](https://discord.gg/SY377cGuAn)

</div>

<table>
  <tr>
    <td><img src="assets/hud.webp" alt="A song with the HUD: grade, accuracy and the hit error bar"></td>
    <td><img src="assets/room.webp" alt="A room's lobby"></td>
  </tr>
  <tr>
    <td><img src="assets/replays.webp" alt="The replays of a chart"></td>
    <td><img src="assets/fancharts.webp" alt="The fan charts chapter"></td>
  </tr>
</table>

## Features

- **[Replays](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Replays)** of every play, watched again from the song list.
- **[Rooms](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Rooms)** where up to 8 players play the same chart at once, each with their own level and modifiers.
- **[Friends](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Friends)** who see each other online, watch each other's plays live and challenge each other to beat a replay.
- **[Fan charts](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Fan-charts)** from PhiZone and Phira, downloaded and played as a chapter of the game.
- **[Chart editor](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Editor)** in the game, paired with the one on phigros.tools.
- **[Modifiers](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Modifiers)** like osu!'s, with a leaderboard of their own.
- **[Favourites](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Favourites)**, a HUD with the grade and a hit error bar, instant restart, intro skipping and faster loading.
- **[phigros.tools sync](https://github.com/ggmolly/PhigrosPlusPlus/wiki/phigros.tools)** of records, replays and stats to a profile, and its leaderboard in the game.
- **[Mods](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Publishing-a-mod)** installed from GitHub inside the game, and everything [updated](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Updates) from there too.

## Install

On Android, [the installer](https://github.com/ggmolly/PhigrosPlusPlus-Installer/releases/latest) patches the Phigros
from the Play Store into Phigros++. On a jailbroken iPhone or iPad, [its own installer](https://apt.phigros.tools) does
it from Sileo or Zebra, and without a jailbreak [phigros.tools](https://phigros.tools/phigrospp?device=ios) patches a
decrypted IPA in your browser.

## Build

Clone with `--recursive` for the libraries in `vendor/`. The tools come from `shell.nix` (with direnv, or
`nix-shell`), then, with an Android device plugged in:

```sh
make install-full   # first install, next to the game
make dev            # build, install, push the mods, restart the game and follow its log
make push           # send mods/ again, the game reloads them in place
```

The [Development](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Development) page has every command, iOS included.

## Writing a mod

```lua
local loud = setting("Say hello", true, { tab = "hello" })

on("song", function(chart)
  if loud() then toast("Good luck on " .. chart.name) end
end)
```

`node scripts/mod.mjs new hello` makes one, `push hello --watch` sends it to the game on every save. Start with
[Your first mod](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Your-first-mod), then the
[Mod API](https://github.com/ggmolly/PhigrosPlusPlus/wiki/Mod-API).

## License

Released under the [AGPL-3.0](LICENSE). The libraries in `vendor/` keep their own licenses. Phigros++ is an unofficial
fan project, not affiliated with Pigeon Games.
