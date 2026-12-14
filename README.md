# SmartFnB AI Gateway

Self-hosted API gateway for Ollama and Qwen Vision on Windows. Provides bearer-key authentication, sequential request processing, output limits, and diagnostic metadata logs.

## Requirements

- Windows, Node.js 22+, PowerShell, and Ollama installed and available on PATH.
- Enough memory for `qwen3.5:4b` (model download about 3.3 GB).

## Install and run

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\install-ai-host.ps1
```

The installer downloads the model if needed, copies the app into `%LOCALAPPDATA%\SelfHostAI\app`, and adds a Windows sign-in startup entry. The launcher generates a persistent key at `%LOCALAPPDATA%\SelfHostAI\api-key.txt` on first use. Restarting preserves that key.

The gateway listens on `http://127.0.0.1:11435`. All endpoints require `Authorization: Bearer <key>`.

- `GET /health`
- `GET /v1/models`
- `POST /v1/chat/completions`

For remote use, configure HTTPS forwarding to localhost port 11435, for example using Tailscale Funnel. Keep the API key on the calling backend.

## Configuration

See `.env.example` for gateway environment variables. The launcher loads the bearer key from its state directory. The scripts do not automatically load `.env` files.

Diagnostic metadata is written to `%LOCALAPPDATA%\SelfHostAI\gateway-diagnostics.jsonl`. It includes OCR/draft stage, token usage, finish reason and elapsed time. Image contents and API keys are excluded.

## Verification

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File .\test-ai-host.ps1
```

The model weights are downloaded separately through Ollama. This repository contains gateway and installation code. The SmartFnB backend implements menu prompts, chunking, draft extraction and review separately.

OCR accuracy and complete menu extraction still require review on real menu images. This repository does not include a dedicated OCR engine.
