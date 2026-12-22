#!/bin/sh
# ./new.sh 7 [template]: day 7 in days/07, a copy of templates/<template> (fragment by
# default: fragment, raymarch, particles, pingpong), added to src/sketches.rs.
set -e
cd "$(dirname "$0")"

[ -n "$1" ] || { echo "usage: ./new.sh <day> [template]"; exit 1; }
day=$(printf %02d "$1")
template=${2:-fragment}
[ -d "templates/$template" ] || { echo "no template $template: $(ls templates | tr '\n' ' ')"; exit 1; }
[ ! -e "days/$day" ] || { echo "days/$day already exists"; exit 1; }

cp -R "templates/$template" "days/$day"
printf '# %s · \n\nPrompt: \n\nStarted from the %s template.\n' "$day" "$template" > "days/$day/README.md"

line="    \"$day\" => d$day at \"../days/$day/main.rs\","
awk -v line="$line" '/new.sh adds days above this line/ { print line } { print }' src/sketches.rs > src/sketches.rs.new
mv src/sketches.rs.new src/sketches.rs

echo "days/$day is ready: cargo run -r -- $day"
