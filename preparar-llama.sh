#!/bin/bash
# Compila en Llama/ la biblioteca que mueve la inteligencia propia del iPhone. La que publica llama.cpp no sirve para el simulador.
set -euo pipefail
cd "$(dirname "$0")"
version=v1.0.0
[ -d Llama/llama.xcframework ] && exit
source=$(mktemp -d)
git clone -q --depth 1 --branch "$version" https://github.com/ggml-org/llama.cpp "$source"
(cd "$source" && ./build-xcframework.sh ios-device ios-sim > salida.txt 2>&1) || { tail -5 "$source/salida.txt" | cut -c1-300 | sed 's/^/::error::/'; exit 1; }
mkdir -p Llama
# Sin los símbolos de depuración, que ocupan cientos de megas.
rm -rf "$source"/build-apple/llama.xcframework/*/dSYMs
mv "$source/build-apple/llama.xcframework" Llama/
for lista in Llama/llama.xcframework/Info.plist; do
  for numero in 0 1; do /usr/libexec/PlistBuddy -c "Delete :AvailableLibraries:$numero:DebugSymbolsPath" "$lista" || true; done
done
rm -rf "$source"
