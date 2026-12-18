# Local Servers (lokale-server)

Klick runs up to two local Python servers (both appear as `python3.12` in Activity Monitor; identify via `ps -o pid,command -p <pid>`).

## 1. Local LLM Server (`mlx_lm`)
- **Command:** `python3 -m mlx_lm server --model <dir> --host 127.0.0.1 --port <p>`
- **Port:** `32124` (`http://127.0.0.1:32124/v1`).
- **Controller:** `OpenClickyLocalInferenceRuntimeManager` in `OpenClickyLocalModelStatus.swift`.
- **Models:** MLX `.safetensors` only (never GGUF), stored in `~/MLXModels` (override: `OPENCLICKY_LOCAL_MODELS_DIR` or `OSU_MODELS_DIR`). Catalog sizes: 2.4 GB (Llama 3.2 3B) to 15.2 GB (Qwen 3.6 27B).

## 2. Local Audio Server (`mlx_audio`) + Piper TTS
- **Command:** `python3 -m mlx_audio.server --host --port --log-dir`
- **Port:** `8010` (`GET http://127.0.0.1:8010/v1/models`).
- **Controller:** `LocalMLXAudioServerController.shared` (`OpenClickyLocalModelStatus.swift`), runs in its own process group (`LocalMLXAudioProcessRegistry`).
- **Python venv:** `~/clicky-audio/.venv/bin/python` (override key: `openClickyLocalAudioPythonPath`).
- **Logs:** `~/Library/Logs/Clicky/audio/mlx-audio-*.log` (14-day retention).
- **STT Model:** `mlx-community/parakeet-tdt-0.6b-v3` (~1.2 GB RAM, 25 European languages). Preflight (`runPreflightChecks`) requires STT model in `~/.cache/huggingface/hub/models--<org>--<repo>`. Sets `HF_HUB_OFFLINE=1` & `HF_HUB_DISABLE_TELEMETRY=1` in child env.
- **Piper TTS (replaces Qwen3-TTS):** `LocalMLXAudioTTSClient.requestSpeechWAV` calls `requestSpeechWAVWithPiper(text:)` via `~/piper/.venv/bin/piper --model ~/piper/voices/<voice>.onnx --output_file <tmp.wav>` in `Task.detached` (~0.05 GB RAM; voices: `de_DE-thorsten-medium`, `ru_RU-irina-medium`, `en_US-lessac-medium`). Leaves `mlx_audio` at ~1.3 GB instead of ~4.5 GB with Qwen3-TTS.

## RAM Behavior & Mutual Exclusion
- **Mutual exclusion:** Starting `mlx_lm` kills `mlx_audio`, and starting `mlx_audio` kills `mlx_lm`. Both sides must share `LocalMLXAudioServerController.shared`.
- **No auto-unload:** Models stay fully loaded in RAM until server stop (high idle RAM = loaded weights, not a leak). `lldb-rpc-server` (~3 GB) in Activity Monitor is Xcode's debug stub, absent in Release builds.

## Check & Restart Commands (Mac)
- Check `mlx_audio` running: `ps -Ao pid,command | grep mlx_audio | grep -v grep`
- Check port `8010`: `nc -z 127.0.0.1 8010`
- Check audio logs: `ls -lt ~/Library/Logs/Clicky/audio | head -5` then `tail -25 <file>` (missing dir = preflight aborted before spawn).
- Recheck external server in UI: `LocalMLXAudioServerController.recheckIfServerIsRunning()` runs on `.onAppear` and `didBecomeActiveNotification`.
- Clear broken Python override: `defaults delete com.mykolazhmurko.openclicky openClickyLocalAudioPythonPath`
