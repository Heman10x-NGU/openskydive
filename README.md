# OpenSkydive

Open-source, model-agnostic voice-and-screen computer-use agent for macOS.

> Status: early development (`v0.1.0`). Full documentation, benchmarks, and demo clips will land in upcoming releases.

## Requirements

- macOS 14 or newer (Apple Silicon recommended)
- Apple Command Line Tools (`xcode-select --install`, no Xcode required)
- Python 3.11+ or [uv](https://docs.astral.sh/uv/)

## Quick start

```bash
make sign-cert                 # optional: create persistent local "OpenSkydive Dev" cert (keeps TCC grants across rebuilds)
make app                       # install Python brain in .venv + build app/build/OpenSkydive.app
open app/build/OpenSkydive.app
```

For faster local iteration (debug Swift build):

```bash
make app-debug
```

Package a drag-to-Applications `.dmg`:

```bash
make dmg                       # writes app/build/OpenSkydive.dmg
```

CLI-only commands:

```bash
make demo                      # scripted dry run, no API key needed
make doctor                    # check permissions, keys, and models
make brain                     # run the brain server on ws://127.0.0.1:8765
make test                      # run Python + Swift test suites
```

## License

MIT License — see [LICENSE](LICENSE) and [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
