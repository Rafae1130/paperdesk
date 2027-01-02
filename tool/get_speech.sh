#!/bin/bash
# Puts what turns speech into text (ONNX Runtime, Silero VAD and Moonshine; all under the MIT licence) into the folder $1. It is fetched once
# and kept in build/speech, or in the folder SPEECH. The host takes no file above 25 MB, so the largest one is divided.
set -e
cd "$(dirname "$0")/.."
K=${SPEECH:-build/speech}; mkdir -p "$K"
get() { # name, SHA-256, address
  echo "$2  $K/$1" | sha256sum -c --status 2> /dev/null && return
  curl -fsSL --retry 2 -o "$K/$1" "$3"
  echo "$2  $K/$1" | sha256sum -c --status || { echo "$1 is not what it should be"; rm -f "$K/$1"; return 1; }
}
H=https://huggingface.co/onnx-community
M=$H/moonshine-base-ONNX/resolve/b1e9b6aae3c3c7298f10c3798393fdf38e8fbbad
get encoder.onnx 1dd9ab0a7f987113d30affcba5a068d11c8f90fa0223caa3e491ade431ad9751 $M/onnx/encoder_model_quantized.onnx
get decoder.onnx cc9f3cd6698a369c6008b41aa60aa3fb3322e7f03c9bdf19d8e6b7200afca4f3 $M/onnx/decoder_model_merged_quantized.onnx
get tokenizer.json 7b913404bdd039af4756783218af4440bc07fb7d6d8258d677e34f95b3ec416f $M/tokenizer.json
get vad.onnx a4a068cd6cf1ea8355b84327595838ca748ec29a25bc91fc82e6c299ccdc5808 $H/silero-vad/resolve/e71cae966052b992a7eca6b17738916ce0eca4ec/onnx/model.onnx
get ort.tgz bdccdb9fbb9ab537247c0c734e9b1d2b1b338b4f2a09faa58f0dc1cfa27c312c https://registry.npmjs.org/onnxruntime-web/-/onnxruntime-web-1.31.1.tgz
mkdir -p "$1"
for f in ort.wasm.min.mjs ort-wasm-simd-threaded.mjs ort-wasm-simd-threaded.wasm; do
  tar --force-local -xzOf "$K/ort.tgz" package/dist/$f > "$1/$f"
done
cp "$K/encoder.onnx" "$K/vad.onnx" "$1/"
split -b 22000000 -d -a 1 "$K/decoder.onnx" "$1/decoder.onnx."
. tool/env.sh > /dev/null
$python - "$K/tokenizer.json" "$1" <<'P'
import json, pathlib, sys
all, to = json.loads(pathlib.Path(sys.argv[1]).read_text('utf-8')), pathlib.Path(sys.argv[2])
vocab, added = all['model']['vocab'], all['added_tokens']
words = [None] * (max([*vocab.values(), *(a['id'] for a in added)]) + 1)
for word, n in vocab.items(): words[n] = word
for a in added: words[a['id']] = None if a['special'] else a['content']
(to / 'words.json').write_text(json.dumps(words, ensure_ascii=False, separators=(',', ':')), 'utf-8')
files = {'words': ['words.json'], 'vad': ['vad.onnx'], 'encoder': ['encoder.onnx'], 'decoder': sorted(f.name for f in to.glob('decoder.onnx.*'))}
size = sum((to / f).stat().st_size for l in files.values() for f in l)
(to / 'files.json').write_text(json.dumps({'size': size, **files}), 'utf-8')
print(f'speech: {size / 1e6:.0f} MB')
P
