#!/bin/sh
# Make the SVG picture of each diagram of this folder: Graphviz for a `.dot`
# source, mscgen for a `.msc` source (a sequence of messages).
cd "$(dirname "$0")" || exit 1
for f in *.dot; do dot -Tsvg "$f" -o "${f%.dot}.svg"; done
for f in *.msc; do mscgen -T svg -i "$f" -o "${f%.msc}.svg"; done
