#!/usr/bin/env bash
# n6's check, deleted at nj: songs in opus in webm (the site's) and ogg vorbis (made of them by ffmpeg) decode to the
# same pcm through media.c and media.zig, then 1000 broken copies go through media.zig built safe. needs zig-out/bin
# (zig build here, in mod's nix-shell, after a make for build/ogg) and ffmpeg
set -euo pipefail
cd "$(dirname "$0")"
data=../../../web/data tmp=/tmp/n6-media
mkdir -p $tmp
webm=("$data/chapters/AprilFools/Christmas_姜米條/music.webm" "$data/chapters/AprilFools/Wavetapper_Frums/music.webm"
  "$data/chapters/Removed/Anomaly_姜米條 & RocketLant/music.webm" "$data"/fancharts/*/song.webm "$tmp/mono.webm")
ffmpeg() { command ffmpeg -loglevel error -y -i "${webm[$1]}" "${@:2}"; }
ffmpeg 0 -ac 1 -c:a libopus -b:a 64k $tmp/mono.webm
ffmpeg 0 -c:a libvorbis -q:a 4 $tmp/1.ogg
ffmpeg 1 -ac 1 -ar 22050 -c:a libvorbis $tmp/2.ogg
ffmpeg 2 -ar 44100 -c:a libvorbis -q:a 8 $tmp/3.ogg
ffmpeg 3 -ar 32000 -c:a libvorbis -q:a 0 $tmp/4.ogg
ffmpeg 4 -c:a libvorbis $tmp/5.ogg
ffmpeg 0 -t 8 -c:a copy $tmp/short.webm
ffmpeg 1 -t 8 -c:a libvorbis $tmp/short.ogg
songs=("${webm[@]}" $tmp/{1..5}.ogg)

zig-out/bin/check-c check.lua pcm "${songs[@]}" >$tmp/c.txt
zig-out/bin/check-zig check.lua pcm "${songs[@]}" >$tmp/zig.txt
cat $tmp/zig.txt
diff $tmp/c.txt $tmp/zig.txt && echo "same pcm for ${#songs[@]} songs"
zig-out/bin/check-zig-safe check.lua fuzz 1000 "${webm[3]}" $tmp/short.webm $tmp/short.ogg $tmp/4.ogg
