#!/bin/sh
# Builds the site into dist/: the wasm, the page, a page per day (/07/), the gallery's
# list and the posters. Serve it with: python3 -m http.server 8123 -d dist
set -e
cd "$(dirname "$0")/.."

rm -rf dist
wasm-pack build --target web --release --no-typescript --no-pack --out-dir dist/pkg
rm -f dist/pkg/.gitignore
cp web/index.html dist/
mkdir -p dist/posters
cp web/posters/*.jpg dist/posters/ 2>/dev/null || true

# Every day: a page of its own, and an entry in the list. Its title is the
# first line of its shader.
json="["
for file in days/*.wgsl; do
    name=$(basename "$file" .wgsl)
    mkdir -p "dist/$name"
    sed 's#<base href="./" />#<base href="../" />#' web/index.html > "dist/$name/index.html"
    title=$(head -n 1 "$file" | sed 's#^// *##; s/"/\\"/g')
    grep -q "^fn sound(" "$file" && sound=true || sound=false
    json="$json{\"name\":\"$name\",\"title\":\"$title\",\"sound\":$sound},"
done
echo "${json%,}]" > dist/days.json
echo "dist/ is ready: python3 -m http.server 8123 -d dist"
