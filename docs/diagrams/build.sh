#!/bin/sh
# Make the SVG picture of each diagram of this folder (Graphviz).
cd "$(dirname "$0")" && for f in *.dot; do dot -Tsvg "$f" -o "${f%.dot}.svg"; done
