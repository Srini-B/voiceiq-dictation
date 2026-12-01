#!/bin/bash
# sheet.sh <video> <out.png> <crop w:h:x:y> <width per frame> t1 t2 ...  -> labelled frames stacked vertically
V=$1; O=$2; C=$3; S=$4; shift 4
args=(); n=0
for t in "$@"; do
  ffmpeg -hide_banner -loglevel error -y -ss "$t" -i "$V" -frames:v 1 \
    -vf "crop=$C,scale=$S:-2" "/tmp/sheet_$n.png"
  args+=(-i "/tmp/sheet_$n.png"); n=$((n+1))
done
ffmpeg -hide_banner -loglevel error -y "${args[@]}" -filter_complex "vstack=inputs=$n" "$O"
rm -f /tmp/sheet_*.png
