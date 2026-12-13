#!/usr/bin/env bash
# Publish an AzureOS release: bump version.json, tag the repository, push it
# and (optionally) attach an already-built ISO to a GitHub release.
#
# The tag push starts .github/workflows/build-iso.yml, which rebuilds the ISO
# from source and publishes it as a release asset. Use --iso when you already
# have a verified ISO and want to upload it immediately.
#
# Usage:
#   ./publish-update.sh patch
#   ./publish-update.sh minor --notes "Novo tema de verão."
#   ./publish-update.sh 1.2.3 --iso ./AzureOS-64bit.iso
#   ./publish-update.sh patch --no-push --no-release
set -euo pipefail

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$ROOT"

TARGET=patch
ISO=""
NO_PUSH=0
NO_RELEASE=0
SKIP_CHECKS=0
ALLOW_DIRTY=0
VALIDATE_PACKAGES=0
NOTES=()

usage() {
  cat <<'EOF'
Uso: ./publish-update.sh [patch|minor|major|X.Y.Z] [opções]

  --iso ARQUIVO        anexa um ISO já compilado à release (nome obrigatório:
                       AzureOS-64bit.iso)
  --notes TEXTO        nota de changelog; pode ser repetida. Use {version}
                       para inserir a nova versão.
  --no-push            cria o commit e a tag somente no repositório local
  --no-release         não cria/atualiza a release no GitHub
  --skip-checks        não executa as verificações de sintaxe
  --validate-packages  confere os nomes dos pacotes no arquivo Debian (rede)
  --allow-dirty        permite publicar com alterações não commitadas
  -h, --help           mostra esta ajuda

Sem --iso, o GitHub Actions compila e publica o ISO quando a tag for enviada.
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    patch|minor|major) TARGET=$1 ;;
    [0-9]*.[0-9]*.[0-9]*) TARGET=$1 ;;
    --iso)
      shift
      [ $# -gt 0 ] || { echo "publish-update: --iso exige um arquivo" >&2; exit 2; }
      ISO=$1
      ;;
    --notes)
      shift
      [ $# -gt 0 ] || { echo "publish-update: --notes exige um texto" >&2; exit 2; }
      NOTES+=("$1")
      ;;
    --no-push) NO_PUSH=1 ;;
    --no-release) NO_RELEASE=1 ;;
    --skip-checks) SKIP_CHECKS=1 ;;
    --validate-packages) VALIDATE_PACKAGES=1 ;;
    --allow-dirty) ALLOW_DIRTY=1 ;;
    -h|--help) usage; exit 0 ;;
    *) echo "publish-update: opção desconhecida: $1" >&2; usage >&2; exit 2 ;;
  esac
  shift
done

log() { printf '\n== %s ==\n' "$*"; }
note() { printf '  %s\n' "$*"; }
die() { printf 'publish-update: %s\n' "$*" >&2; exit 1; }

PYTHON=${PYTHON:-}
if [ -z "$PYTHON" ]; then
  if command -v python3 >/dev/null 2>&1; then
    PYTHON=python3
  elif command -v python >/dev/null 2>&1; then
    PYTHON=python
  elif command -v uv >/dev/null 2>&1; then
    PYTHON="uv run --python 3.12 python"
  else
    die "Python 3 não encontrado (defina PYTHON=/caminho/para/python3)"
  fi
fi
# shellcheck disable=SC2206 — the uv fallback intentionally expands to words.
PYTHON_CMD=($PYTHON)

if [ ! -d .git ]; then
  die "execute dentro do repositório AzureOS (git init já executado)."
fi
if ! git rev-parse --verify HEAD >/dev/null 2>&1; then
  die "o repositório ainda não tem nenhum commit."
fi
if [ "$NO_PUSH" -eq 0 ] && ! command -v git >/dev/null 2>&1; then
  die "git não encontrado."
fi

BRANCH=$(git rev-parse --abbrev-ref HEAD)
if [ "$BRANCH" = "HEAD" ]; then
  die "HEAD destacado; mude para a branch main antes de publicar."
fi

if [ "$ALLOW_DIRTY" -eq 0 ] && [ -n "$(git status --porcelain)" ]; then
  die "há alterações não commitadas. Use --allow-dirty para incluí-las na release."
fi

if [ "$SKIP_CHECKS" -eq 0 ]; then
  log "Verificando a sintaxe do projeto"
  for script in build-iso.sh install.sh publish-update.sh scripts/*; do
    [ -f "$script" ] || continue
    if head -n 1 "$script" | grep -qE '(^#!.*/bash|^#!.*/sh)'; then
      bash -n "$script" || die "erro de sintaxe em $script"
    fi
  done
  for app in python/azure-* python/azureos_*.py; do
    [ -f "$app" ] || continue
    "${PYTHON_CMD[@]}" -m py_compile "$app" || die "erro de sintaxe em $app"
  done
  "${PYTHON_CMD[@]}" -m py_compile tools/bump_version.py || die "erro de sintaxe em tools/bump_version.py"
  note "scripts shell e Python verificados"
fi

if [ "$VALIDATE_PACKAGES" -eq 1 ]; then
  log "Conferindo os pacotes no arquivo Debian bookworm"
  "${PYTHON_CMD[@]}" tools/validate_packages.py || die "há pacotes inválidos nas listas."
fi

log "Atualizando a versão"
BUMP_ARGS=("$TARGET")
for entry in "${NOTES[@]}"; do
  BUMP_ARGS+=(--notes "$entry")
done
if [ "${#NOTES[@]}" -eq 0 ]; then
  BUMP_ARGS+=(--notes "Atualização do AzureOS para a versão {version}.")
fi
VERSION=$("${PYTHON_CMD[@]}" tools/bump_version.py "${BUMP_ARGS[@]}")
TAG="v$VERSION"
CODENAME=$("${PYTHON_CMD[@]}" -c 'import json;print(json.load(open("version.json",encoding="utf-8")).get("codename",""))')
note "nova versão: $VERSION ($CODENAME)"

if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null; then
  die "a tag $TAG já existe. Escolha outra versão ou remova a tag antiga."
fi

CHECKSUM=""
BUILD_INFO=""
if [ -n "$ISO" ]; then
  [ -f "$ISO" ] || die "ISO não encontrado: $ISO"
  ISO_BASENAME=$(basename "$ISO")
  case "$ISO_BASENAME" in
    AzureOS-64bit.iso|AzureOS-32bit.iso) ;;
    *) die "o ISO precisa se chamar AzureOS-64bit.iso ou AzureOS-32bit.iso para ser publicado como releases/latest/download/" ;;
  esac
  log "Calculando o SHA-256 do ISO"
  ISO_DIR=$(CDPATH= cd -- "$(dirname -- "$ISO")" && pwd)
  ISO="$ISO_DIR/$(basename "$ISO")"
  (
    cd "$ISO_DIR"
    sha256sum "$(basename "$ISO")" > "$(basename "$ISO").sha256"
  )
  CHECKSUM=$(cut -d' ' -f1 "$ISO.sha256")
  note "sha256: $CHECKSUM"
  "${PYTHON_CMD[@]}" tools/bump_version.py "$VERSION" --sha256 "$CHECKSUM" >/dev/null
  if [ -f "$ISO.build-info.txt" ]; then
    BUILD_INFO="$ISO.build-info.txt"
  fi
fi

log "Criando o commit e a tag"
git add -A
if git diff --cached --quiet; then
  note "nenhuma alteração de arquivo para commitar"
else
  git commit -m "AzureOS $VERSION — $CODENAME" >/dev/null
fi
git tag -a "$TAG" -m "AzureOS $VERSION — $CODENAME"
note "commit: $(git rev-parse --short HEAD)  tag: $TAG"

if [ "$NO_PUSH" -eq 0 ]; then
  log "Enviando para o GitHub"
  git push origin "HEAD:$BRANCH"
  git push origin "$TAG"
  note "branch $BRANCH e tag $TAG enviadas"
else
  note "--no-push: nada foi enviado ao GitHub"
fi

if [ "$NO_RELEASE" -eq 1 ]; then
  log "Release não publicada (--no-release)"
  exit 0
fi
if [ "$NO_PUSH" -eq 1 ]; then
  log "Release não publicada (--no-push)"
  note "a tag existe apenas no repositório local."
  exit 0
fi
if ! command -v gh >/dev/null 2>&1; then
  log "GitHub CLI (gh) não encontrado"
  note "a tag foi enviada; o workflow build-iso.yml publicará o ISO."
  exit 0
fi
if ! gh auth status >/dev/null 2>&1; then
  log "GitHub CLI sem autenticação"
  note "a tag foi enviada; o workflow build-iso.yml publicará o ISO."
  note "execute 'gh auth login' para anexar ISOs locais nas próximas releases."
  exit 0
fi

log "Publicando a release no GitHub"
NOTES_FILE=$(mktemp "${TMPDIR:-/tmp}/azureos-notes.XXXXXX")
trap 'rm -f "$NOTES_FILE"' EXIT
"${PYTHON_CMD[@]}" - "$NOTES_FILE" <<'PY'
import json
import sys
from pathlib import Path

data = json.loads(Path("version.json").read_text(encoding="utf-8"))
lines = [
    f"# AzureOS {data['version']} — {data.get('codename', '')}",
    "",
    f"Lançamento: {data.get('release_date', '')}",
    "",
    "## Novidades",
]
lines += [f"- {entry}" for entry in data.get("changelog", [])]
lines += [
    "",
    "## Download",
    f"- ISO 64-bit: {data.get('iso_url', '')}",
    f"- SHA-256: `{data.get('sha256') or 'veja o arquivo .sha256 ao lado do ISO'}`",
]
Path(sys.argv[1]).write_text("\n".join(lines) + "\n", encoding="utf-8")
PY

if ! gh release view "$TAG" >/dev/null 2>&1; then
  gh release create "$TAG" --title "AzureOS $VERSION — $CODENAME" --notes-file "$NOTES_FILE"
fi
if [ -n "$ISO" ]; then
  ASSETS=("$ISO" "$ISO.sha256")
  [ -n "$BUILD_INFO" ] && ASSETS+=("$BUILD_INFO")
  gh release upload "$TAG" "${ASSETS[@]}" --clobber
  note "ISO e checksum anexados à release $TAG"
else
  note "release criada; o workflow compilará e anexará o ISO à tag $TAG"
fi

log "Publicação iniciada"
REPO_SLUG=$("${PYTHON_CMD[@]}" -c 'import json;print(json.load(open("version.json",encoding="utf-8"))["repo"])')
note "acompanhe o build em https://github.com/$REPO_SLUG/actions"
