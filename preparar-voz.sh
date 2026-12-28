#!/bin/bash
# Descarga en Voice/ las voces de Alfred (davefx de Piper y Supertonic 3), que pesan demasiado para el repositorio.
set -euo pipefail
cd "$(dirname "$0")"
models=https://github.com/k2-fsa/sherpa-onnx/releases/download/tts-models
if [ ! -f Voice/voice.bin ]; then
  mkdir -p Voice
  curl -fsSL --retry 3 "$models/sherpa-onnx-supertonic-3-tts-int8-2026-05-11.tar.bz2" |
    tar xj -C Voice --strip-components 1
  rm -f Voice/README.md
fi
if [ ! -f Voice/alfred/voz.onnx ]; then
  name=vits-piper-es_ES-davefx-medium
  temporary=$(mktemp -d)
  curl -fsSL --retry 3 "$models/$name.tar.bz2" | tar xj -C "$temporary"
  mkdir -p Voice/alfred
  mv "$temporary/$name/tokens.txt" Voice/alfred/
  mv "$temporary/$name/es_ES-davefx-medium.onnx" Voice/alfred/voz.onnx
  rm -rf "$temporary"
fi
cd Voice
shasum -a 256 -c <<'SUMS'
c3eb91414d5ff8a7a239b7fe9e34e7e2bf8a8140d8375ffb14718b1c639325db  duration_predictor.int8.onnx
c7befd5ea8c3119769e8a6c1486c4edc6a3bc8365c67621c881bbb774b9902ff  text_encoder.int8.onnx
20cd86fa5c6effedfda0e7cffe5b0569ca401c440a0c3a1d72bf39286c0db3fd  vector_estimator.int8.onnx
e923d60f53f95eb1ce235f1dc33ec56d9c057823c96fa6f8acf98f32b0da6152  vocoder.int8.onnx
8402ca48e5189a8950138580b0fff64db6f072f24ac07cd54ba8b2fbb9883b30  unicode_indexer.bin
67d5209b0ee8ce6c74105ffbe12fe6a7628aea3b4ba2fcb308a4a67938a93ce8  voice.bin
42078d3aef1cd43ab43021f3c54f47d2d75ceb4e75f627f118890128b06a0d09  tts.json
6826f9ac3fb4aac5c89c597f76ff32e84e7a0dea9469a6f18d1d387b696163eb  alfred/voz.onnx
2619c1a9de1bcf928162f40c583caf39368cfd6b2340c7bcad51dc634411ec36  alfred/tokens.txt
SUMS
