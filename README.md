# OpenSkydive

**Talk to your Mac and it does the work, with the model you choose.**

OpenSkydive is an open-source computer-use agent for macOS. It turns speech into text on your Mac, handles simple requests with local rules, and sends the rest to a planner model that sees your screen. Use your ChatGPT plan, an API key, or a model that never leaves your machine.

<!-- Demo GIF recorded during release smoke test -->

- Speech detection and transcription run on the Mac's Neural Engine, using Parakeet (NVIDIA's open speech model) through [FluidAudio](https://github.com/FluidInference/FluidAudio), with live partial words in the floating pill as you speak.
- "Scroll down", "new tab", "open Safari", and clicks on a control you name exactly need no model and no screenshot.
- Drive mode uses your real pointer. Background mode works inside one app while your pointer stays yours.
- Ask how to do something, and it can draw a box or a label on the screen to show you.
- A small decision model on your Mac, OpenDecider nano, checks who you are talking to and how risky an action is. Built-in rules do it until you install the model with `make decider`.

> **Status:** early development (`v0.1.0`). You build it from source, and there is no notarized download yet.

## Quick start

You need macOS 14 or later, the Command Line Tools (`xcode-select --install`, no Xcode), and Python 3.11+ or [uv](https://docs.astral.sh/uv/). Apple Silicon is recommended.

```bash
git clone https://github.com/Heman10x-NGU/openskydive.git && cd openskydive
make sign-cert                    # optional: keeps macOS permissions across rebuilds
make app                          # Python brain + app/build/OpenSkydive.app
open app/build/OpenSkydive.app
```

Then pick a model in the app, allow the permissions it asks for, and press <kbd>⌃</kbd><kbd>Space</kbd>. Press <kbd>Esc</kbd> twice to stop everything.

For better safety and speech checks, run `make decider` once. It downloads the default [local decision model](#local-decision-model) (0.8 GB).

To package a drag-to-Applications disk image, run `make dmg`. It writes `app/build/OpenSkydive.dmg`. The image is for this Mac only: it contains `OpenSkydive.app`, which runs the Python brain from this folder's `.venv`. It doesn't include a Python environment, so the app can't start its brain on another Mac.

To look around without a key or the app:

```bash
make demo      # scripted dry run in the terminal
make doctor    # checks permissions, keys, and models, and says how to fix them
```

## How a request runs

| Tier | Handles | Uses |
|---|---|---|
| 0 | Shortcuts, opening apps, tiling windows, dictation, and clicks on an exact, unique name | Local rules |
| 1 | Clicks where the name is close but not exact | A decision model that picks from the app's list of controls |
| 2 | Everything else | A planner model with a screenshot |

Every command from every tier goes through the same safety gate.

## Latency

| Stage | Median | Range / Max | n |
|---|---:|---:|---:|
| On-device voice: Silero end-of-speech wait (`say` clips) | 657–669 ms | 554–771 ms | 5 × 3 clips |
| On-device voice: Parakeet v2 transcription (0.96–6.02 s audio) | 39–52 ms | max 54 ms | 5 × 3 clips |
| Live Accessibility prefetch (`FixtureApp`, runs while you speak) | 4.6 ms | p95 11 ms | 20/20 |
| Live Tier 0 shortcut (`"scroll down"` → event posted) | 7.6 ms | p95 11 ms | 20/20 |
| Live Tier 0 prefetched click (`"click Jev result N"` → verified `ax-press`) | 8.8 ms | p95 12 ms | 20/20 |
| Live ChatGPT Plus vision turn (`codex:` → first verified `ax-press`) | 2,907 ms | 1,590 / 2,907 / 4,300 ms (run 1 cold) | 3/3 |

Measured on an Apple M4 (16 GB, macOS 27.2.1, commit `f72478e`). Each stage is timed separately; there is no single combined mic-to-redraw number yet. [Methods, offline timings, raw samples, and commands →](docs/latency.md)

## How it compares

| | OpenAI Skydive | Freefall | Opensky | OpenSkydive |
|---|---|---|---|---|
| Source | Closed | MIT | MIT | [AGPL-3.0](LICENSE) |
| Runs on | macOS | macOS 14+ | macOS, Windows, Linux | macOS 14+ |
| Install | ChatGPT desktop app | Build from source | Signed Mac and Windows installers, Linux builds | Build from source |
| Models | OpenAI | OpenAI, Anthropic, Gemini, OpenRouter, local | OpenAI, Gemini, OpenRouter, Vercel AI Gateway, local | OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter, local |
| ChatGPT plan instead of an API key | Pro or Business Premium | Yes, through your Codex CLI sign-in | Yes, through your Codex CLI sign-in | Yes, through Codex with a separate sign-in |
| Speech | Streamed to OpenAI | Sent to a speech API or a live model | Sent to the model, or local Whisper | Transcribed on your Mac, or streamed in a live session |
| Live screen video | Yes | Yes, in preview | Yes, with Gemini Live or MiniCPM | Yes, with Gemini Live |
| Draws on the screen to guide you | Text, drawings, and annotations | Labels, circles, arrows, and highlights | Labels | Boxes and labels |
| Acts without moving your pointer | Not documented | Yes, Background mode | Not documented | Yes, Background mode |
| Decision model on your Mac | Not documented | JSON answers from any supported model, local ones included | Not documented | [Models built for decisions](docs/decision-models.md), or JSON answers from any supported model |

Checked on December 15, 2026, against the [Skydive announcement](https://openai.com/index/meet-skydive/) and [help page](https://learn.chatgpt.com/docs/features/skydive), and the [Freefall](https://github.com/walidboulanouar/freefall) and [Opensky](https://github.com/saadkamal/opensky) READMEs. "Not documented" means those pages don't mention it. All of these projects move fast, so [open an issue](https://github.com/Heman10x-NGU/openskydive/issues) if a row is out of date.

## Models and subscriptions

| What you have | Setting | What you need |
|---|---|---|
| ChatGPT Plus, $20 a month | `codex:` | [Codex CLI](https://developers.openai.com/codex/cli/), then sign in to ChatGPT from the app. Shows your remaining quota |
| DeepSeek Flash | `deepseek:` | `DEEPSEEK_API_KEY` |
| Google Gemini | `gemini:<model>` | `GEMINI_API_KEY` |
| Gemini Live: continuous voice and screen | `gemini-live:gemini-4-live` | `GEMINI_API_KEY` |
| OpenRouter | `openrouter:<model>` | `OPENROUTER_API_KEY` |
| OpenAI API | `openai:<model>` | `OPENAI_API_KEY` |
| Anthropic API | `anthropic:<model>` | `ANTHROPIC_API_KEY` |
| Nothing, 100% local | `ollama:qwen3-vl:2b` | [Ollama](https://ollama.com/) and `ollama pull qwen3-vl:2b` |
| Claude Pro or Max | [Add OpenSkydive to Claude Code](#claude-pro-and-max) with its full path | [Claude Code](https://claude.com/claude-code) |

The planner must accept images. LM Studio, vLLM, and any OpenAI-compatible server also work, with `lmstudio:`, `vllm:`, and `openai-compatible:`. To try a setting from the terminal without sending any input:

```bash
.venv/bin/openskydive run --provider ollama:qwen3-vl:2b --decider local --text "open Safari"
```

### Claude Pro and Max

With a Claude plan, Claude Code is the planner and OpenSkydive is a tool it calls over MCP (the Model Context Protocol, a standard way to give an agent tools). You stay signed in to Claude Code, and OpenSkydive never sees your Claude login.

`make app` installs the `openskydive` command inside this folder, so give Claude Code the full path:

```bash
claude mcp add openskydive -- "$PWD/.venv/bin/openskydive" mcp
```

On its own, the MCP server only plans: it stays in dry run and sends no input. When OpenSkydive.app is running, `openskydive mcp` automatically finds the app's active local control socket (`~/.freefall/control-active.sock`) even when the app uses a random port, and the app's mode, safety gate, and confirmations still apply. A task runs in the app's current mode unless the call names another one. If you run a brain manually on a fixed port, pass `-e FREEFALL_PORT=<port>`.

## Local decision model

A decision model answers small typed questions with calibrated probabilities: whether speech is addressed to your Mac, which UI control a fuzzy `"click X"` refers to (Tier 1), and how risky an action is.

The default, in the app and in the terminal, is OpenDecider nano on your Mac. Install it once:

```bash
make decider
```

This creates an isolated venv (`~/.openskydive/decider-venv`, separate from the brain's `.venv`), downloads the model, and serves it on `http://127.0.0.1:8000`.

- After that, the app starts the model by itself and stops it when you quit. If a server already runs at that address, the app uses it and leaves it running.
- The app never downloads the model. Until the model runs, the built-in rules (`local`) answer instead, and nothing waits for it.
- Terminal runs use the model while it is running. Keep `make decider` or the app open.
- To pick another one, open **Settings > Decision model**, pass `--decider`, or set `decider` in `~/.config/freefall/config.toml`. The app's own setting overrides that file.

| Model | Size | Runs on | Sees screenshots |
|---|---|---|---|
| [opendecider-nano](https://huggingface.co/manjunathshiva/opendecider-nano) (default) | 395M (~0.8 GB) | Apple Silicon Mac (or Linux) | No |
| [opendecider-small](https://huggingface.co/manjunathshiva/opendecider-small) ([MLX 4-bit](https://huggingface.co/manjunathshiva/opendecider-small-mlx-4bit), [GGUF](https://huggingface.co/manjunathshiva/opendecider-small-GGUF)) | 4B | Apple Silicon, or Ollama | No |
| [Cloudflare/clef](https://huggingface.co/Cloudflare/clef) | 27B | A data center GPU | Yes |
| [Your own Jev-training checkpoint](docs/decision-models.md#your-own-checkpoint-jev-training) | Yours | Your server | No |

[Measured accuracy, setup for every model, and how to serve your own →](docs/decision-models.md)

## Safety and privacy

**Before it acts**

- When a click comes from tier 0, tier 1, or a vision planner over a cached accessibility snapshot, the safety gate knows the control's name and role. A click on "Delete", "Send", "Buy", or "Submit" asks you first.
- If a planner clicks an app with no accessibility snapshot available, the decision model judges its risk instead. A vision-capable decider sees the screenshot; built-in rules and text-only models see only the task and command, so watch planner tasks and use dry run when unsure.
- The gate always asks before <kbd>⌘</kbd><kbd>W</kbd>, <kbd>⌘</kbd><kbd>Q</kbd>, a paste, a drag, typing a line break, typing into a terminal, and Return outside a search field. It refuses text such as `sudo` and `rm -rf`.
- A decision model can only make a verdict stricter. It can't approve something a rule stopped.
- <kbd>Esc</kbd> twice within one second stops everything and releases held keys. In Drive mode, moving the mouse or typing also stops the current action.

**What leaves your Mac**

- With on-device voice, audio stays on your Mac and silence costs nothing. A live session is different: it streams your voice and screen to the provider for as long as it is on.
- Screenshots go to the planner you pick. A cloud decision model receives them too if you pick one. The default one runs on your Mac. With a local planner and a local decider, nothing is sent.
- Password fields are left out of the list of controls.
- There is no telemetry.

**How it is isolated**

- By default, the app starts its own brain on `127.0.0.1` with a random free port and a new 32-byte bearer token at every launch. The brain closes any WebSocket connection without that token. MCP uses a separate local socket that only your macOS user can open.
- ChatGPT sign-in lives in `~/.openskydive/codex-home`. Your own `~/.codex` is never read, and Codex starts with its shell, plugins, hooks, and memories off. If it tries to call a tool, OpenSkydive stops the turn.
- API keys you enter in the app are stored in your login Keychain.

To report a vulnerability, see [SECURITY.md](SECURITY.md).

## Development

```bash
make app-debug     # faster debug build
make brain         # run the brain by hand on ws://127.0.0.1:8765
make test          # Python and Swift tests
.venv/bin/python scripts/bench.py --offline --runs 20
```

See [CONTRIBUTING.md](CONTRIBUTING.md). Contributions need offline tests and no vendor SDKs.

## Credits

OpenSkydive is built on two open-source projects. Thank you to their authors:

- [Freefall](https://github.com/walidboulanouar/freefall) by [walidboulanouar](https://github.com/walidboulanouar): the Python brain and the macOS client started here.
- [Opensky](https://github.com/saadkamal/opensky) by [saadkamal](https://github.com/saadkamal): the Codex app-server flow, the shortcut grammar, and the approach to benchmarks.

Their notices are in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). OpenSkydive is an independent project and is not affiliated with OpenAI.

## License

OpenSkydive is licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [LICENSE](LICENSE). Third-party components and upstream notices (Freefall, Opensky, FluidAudio, Parakeet, Silero) retain their respective open-source licenses in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
