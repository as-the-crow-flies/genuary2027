#!/bin/sh
# Builds the site into dist/: the wasm, the page, a page per sketch (/07/), the gallery's
# list and the posters. Serve it with: python3 -m http.server 8123 -d dist
set -e
cd "$(dirname "$0")/.."

rm -rf dist
wasm-pack build --target web --release --no-typescript --no-pack --out-dir dist/pkg
rm -f dist/pkg/.gitignore
cp web/index.html dist/
mkdir -p dist/posters
cp web/posters/*.jpg dist/posters/ 2>/dev/null || true

# Every sketch, in the order of src/sketches.rs: a page of its own, and an entry in the list.
json="["
for name in $(sed -n 's/^ *"\([^"]*\)" => .*/\1/p' src/sketches.rs); do
    mkdir -p "dist/$name"
    sed 's#<base href="./" />#<base href="../" />#' web/index.html > "dist/$name/index.html"
    title="$name"
    if [ -f "days/$name/README.md" ]; then
        title=$(head -n 1 "days/$name/README.md" | sed 's/^# *//; s/"/\\"/g')
    fi
    json="$json{\"name\":\"$name\",\"title\":\"$title\"},"
done
echo "${json%,}]" > dist/sketches.json
echo "dist/ is ready: python3 -m http.server 8123 -d dist"
