#!/bin/bash
# Deja una carpeta como único contenido de una rama, sin historial, para descargarla desde GitHub.
# Uso en GitHub Actions: ./publicar.sh <carpeta> <rama>
set -euo pipefail
cd "$1"
git init -q -b "$2"
git add -A
git -c user.name="github-actions[bot]" -c user.email="41898282+github-actions[bot]@users.noreply.github.com" \
  commit -qm "Generado por GitHub Actions"
git push -qf "https://x-access-token:$GH_TOKEN@github.com/$GITHUB_REPOSITORY.git" "$2"
