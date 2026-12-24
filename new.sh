#!/bin/sh
# ./new.sh 7 "Boolean algebra": days/07.wgsl, a copy of the template days/00.wgsl.
# Its second line is for a short description, for the page.
# Add another day's number to start from that instead: ./new.sh 8 "Fog" 7
set -e
cd "$(dirname "$0")"
[ -n "$1" ] || { echo 'usage: ./new.sh <day> [prompt] [from day]'; exit 1; }
day=$(printf %02d "$1")
from=$(printf %02d "${3:-0}")
[ ! -e "days/$day.wgsl" ] || { echo "days/$day.wgsl already exists"; exit 1; }
{ printf '// %s · %s\n' "$day" "$2"; tail -n +2 "days/$from.wgsl" | sed '1s#^//.*#//#'; } > "days/$day.wgsl"
echo "days/$day.wgsl is ready: cargo run -r -- $day"
