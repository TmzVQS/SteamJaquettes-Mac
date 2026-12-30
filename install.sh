#!/bin/bash
# Installe « Steam Jaquettes.app » dans /Applications.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
echo "▸ Installation dans /Applications…"
rm -rf "/Applications/Steam Jaquettes.app"
cp -R "dist/Steam Jaquettes.app" /Applications/
echo "✓ Installé."
