#!/usr/bin/env bash
set -euo pipefail

readonly WHISPER_TAG="v1.9.6"
readonly MODEL_URL="https://huggingface.co/ggerganov/whisper.cpp/resolve/5359861c739e955e79d9a303bcbc70fb988958b1/ggml-base.bin"
readonly MODEL_SHA256="60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"

case "$(uname -s)" in
  Darwin)
    RUNTIME_ROOT="$HOME/Library/Application Support/Aretha Voice Universal/runtime"
    HASH_COMMAND=(shasum -a 256)
    if ! command -v ffmpeg >/dev/null 2>&1; then
      echo "FFmpeg não encontrado. Instale as dependências com: brew install ffmpeg cmake git" >&2
      exit 1
    fi
    ;;
  Linux)
    DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
    RUNTIME_ROOT="$DATA_HOME/aretha-voice-pt/runtime"
    HASH_COMMAND=(sha256sum)
    for dependency in ffmpeg pactl cmake git curl; do
      if ! command -v "$dependency" >/dev/null 2>&1; then
        echo "Dependência ausente: $dependency. Consulte as instruções de instalação no README." >&2
        exit 1
      fi
    done
    ;;
  *)
    echo "Este script prepara o runtime em macOS ou Linux." >&2
    exit 1
    ;;
esac

for dependency in cmake git curl; do
  if ! command -v "$dependency" >/dev/null 2>&1; then
    echo "Dependência ausente: $dependency." >&2
    exit 1
  fi
done

mkdir -p "$RUNTIME_ROOT/bin" "$RUNTIME_ROOT/models"
RUNTIME_VERSION_FILE="$RUNTIME_ROOT/.whisper-version"
INSTALLED_VERSION=""
if [[ -f "$RUNTIME_VERSION_FILE" ]]; then
  INSTALLED_VERSION="$(cat "$RUNTIME_VERSION_FILE")"
fi
TEMP_DIR="$(mktemp -d "$RUNTIME_ROOT/.prepare.XXXXXX")"
trap 'rm -rf "$TEMP_DIR"' EXIT
if [[ ! -x "$RUNTIME_ROOT/bin/whisper-cli" ]] || [[ "$INSTALLED_VERSION" != "$WHISPER_TAG" ]]; then

  echo "Baixando whisper.cpp ${WHISPER_TAG}..."
  git clone --quiet --depth 1 --branch "$WHISPER_TAG" \
    https://github.com/ggml-org/whisper.cpp.git "$TEMP_DIR/whisper.cpp"

  echo "Compilando whisper-cli para $(uname -m)..."
  cmake -S "$TEMP_DIR/whisper.cpp" -B "$TEMP_DIR/whisper.cpp/build" \
    -DCMAKE_BUILD_TYPE=Release \
    -DBUILD_SHARED_LIBS=OFF -DGGML_METAL=OFF -DGGML_OPENMP=OFF \
    -DWHISPER_BUILD_TESTS=OFF
  cmake --build "$TEMP_DIR/whisper.cpp/build" --config Release \
    --target whisper-cli --parallel
  install -m 755 "$TEMP_DIR/whisper.cpp/build/bin/whisper-cli" "$TEMP_DIR/whisper-cli"
  "$TEMP_DIR/whisper-cli" --help >/dev/null
  mv -f "$TEMP_DIR/whisper-cli" "$RUNTIME_ROOT/bin/whisper-cli"
  printf '%s\n' "$WHISPER_TAG" > "$RUNTIME_VERSION_FILE"
fi

MODEL_PATH="$RUNTIME_ROOT/models/ggml-base.bin"
MODEL_TEMP="$TEMP_DIR/model.part"
MODEL_VALID=false
if [[ -f "$MODEL_PATH" ]]; then
  ACTUAL_SHA256="$("${HASH_COMMAND[@]}" "$MODEL_PATH" | awk '{print $1}')"
  [[ "$ACTUAL_SHA256" == "$MODEL_SHA256" ]] && MODEL_VALID=true
fi
if [[ "$MODEL_VALID" != true ]]; then
  rm -f "$MODEL_TEMP"
  echo "Baixando o modelo Whisper base em português (~142 MiB)..."
  curl --fail --location --retry 3 --output "$MODEL_TEMP" "$MODEL_URL"
  ACTUAL_SHA256="$("${HASH_COMMAND[@]}" "$MODEL_TEMP" | awk '{print $1}')"
  if [[ "$ACTUAL_SHA256" != "$MODEL_SHA256" ]]; then
    rm -f "$MODEL_TEMP"
    echo "O SHA-256 do modelo não confere; o arquivo parcial foi removido." >&2
    exit 1
  fi
  mv "$MODEL_TEMP" "$MODEL_PATH"
fi

echo "Runtime instalado em: $RUNTIME_ROOT"
echo "Abra o protótipo Aretha Voice Universal e selecione seu microfone."
