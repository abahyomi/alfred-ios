#!/bin/bash
# Compila en Llama/ la biblioteca que mueve la inteligencia propia del iPhone. La que publica llama.cpp no sirve para el simulador.
set -euo pipefail
cd "$(dirname "$0")"
version=v1.0.0
[ -d Llama/llama.xcframework ] && exit
source=$(mktemp -d)
git clone -q --depth 1 --branch "$version" https://github.com/ggml-org/llama.cpp "$source"
# El simulador no usa la tarjeta gráfica. Con dos arquitecturas a la vez se compilaría sin instrucciones rápidas y tardaría media hora en contestar.
[ "$(uname -m)" = arm64 ] && rapido="-DGGML_CPU_ARM_ARCH=armv8.2-a+dotprod+fp16" || rapido=""
sed -i '' "/-DCMAKE_OSX_SYSROOT=iphonesimulator/,/-S \./ s/\"arm64;x86_64\"/\"$(uname -m)\" $rapido/" "$source/build-xcframework.sh"
grep -A4 "OSX_SYSROOT=iphonesimulator" "$source/build-xcframework.sh" | grep -q "\"$(uname -m)\""
(cd "$source" && ./build-xcframework.sh ios-device ios-sim > salida.txt 2>&1) || { tail -5 "$source/salida.txt" | cut -c1-300 | sed 's/^/::error::/'; exit 1; }
mkdir -p Llama
# Sin los símbolos de depuración, que ocupan cientos de megas.
rm -rf "$source"/build-apple/llama.xcframework/*/dSYMs
mv "$source/build-apple/llama.xcframework" Llama/
for lista in Llama/llama.xcframework/Info.plist; do
  for numero in 0 1; do /usr/libexec/PlistBuddy -c "Delete :AvailableLibraries:$numero:DebugSymbolsPath" "$lista" || true; done
done
rm -rf "$source"
