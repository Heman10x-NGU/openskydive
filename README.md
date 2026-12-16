# OpenSkydive

**An independent, open-source voice + screen agent for macOS.**

Talk to your Mac and it does the work, with the model you choose. OpenSkydive transcribes speech on your Mac's Neural Engine, handles common actions locally in milliseconds, and sends complex multi-step tasks to a vision planner — using your $20 ChatGPT Plus plan, Claude Code over MCP, an API key, or a 100% local model.

<!-- Demo GIF recorded during release smoke test -->

- **On-device Neural Engine voice:** Parakeet TDT 0.6B (`v2` English or `v3` multilingual) via [FluidAudio](https://github.com/FluidInference/FluidAudio), with live partial words in the floating pill, adaptive end-of-speech pause, and **Custom words** in Settings for names and jargon.
- **Instant Tier 0 (~8 ms):** native `open_url` (direct URLs and YouTube/Google/GitHub search), app launcher, window tiling, repeat-scroll steering (`"keep scrolling"`), exact Accessibility clicks, and context-aware dictation — no vision call and no screenshot.
- **Local 395M System-1 decision model:** [`opendecider-nano`](https://huggingface.co/manjunathshiva/opendecider-nano) runs on Apple Silicon (~45–54 ms on M4 GPU, default with auto-start after `make decider`) for Tier 1 fuzzy Accessibility clicks, bystander speech filtering, and risk checks. Built-in rules cover everything until you install it.
- **Multi-display & context-aware:** captures and follows your active window across monitors, reads selected text (`AXSelectedText`), keeps cross-task follow-up memory, and passes Turn-1 Accessibility coordinate hints to the planner.
- **Quiet visual replies & teaching overlays:** answers appear in a dark high-contrast reply card (`say`) under the pill instead of talking over you, and how-to answers can draw `box` and `label` callouts directly over controls on any display.
- **Drive & Background modes:** Drive mode uses your real pointer and yields immediately if you move or type; Background mode acts inside one app while your pointer stays yours.
- **Hard safety gate:** <kbd>Esc</kbd> × 2 stops everything immediately, risky controls (`RISKY_LABEL` such as Delete, Send, Buy, Submit) require confirmation, piped shell scripts (`curl … | sh`) and destructive commands are denied, and password fields are excluded from Accessibility snapshots.

> **Status:** early development (`v0.1.0`). You build it from source, and there is no notarized download yet.

## Quick start

You need macOS 14 or later, the Command Line Tools (`xcode-select --install`, no Xcode), and Python 3.11+ or [uv](https://docs.astral.sh/uv/). Apple Silicon is recommended.

```bash
git clone https://github.com/Heman10x-NGU/openskydive.git && cd openskydive
make app                          # signing certificate (once), Python brain, app/build/OpenSkydive.app
open app/build/OpenSkydive.app
```

The first `make app` creates a signing certificate in your login keychain and may ask for your Mac password. It keeps the macOS permissions valid after you rebuild.

Then pick a model in the app, allow the permissions it asks for, and press <kbd>⌃</kbd><kbd>Space</kbd>. Press <kbd>Esc</kbd> twice to stop everything.

What you say is an order, also when the cursor is in a text box. To type your exact words, start with "type": "type I will be late today". In the prompt box of an AI app (Claude, ChatGPT, T3 Code, Codex) your words are typed as the prompt.

For Tier 1 fuzzy clicks, speech filtering, and local risk checks, run `make decider` once. It installs the default [local decision model](#local-decision-model) (~0.8 GB), and the app starts and stops it automatically after that.

To package a drag-to-Applications disk image, run `make dmg`. It writes `app/build/OpenSkydive.dmg`. The image is for this Mac only: it contains `OpenSkydive.app`, which runs the Python brain from this folder's `.venv`. It doesn't include a Python environment, so the app can't start its brain on another Mac.

To look around without a key or the app:

```bash
make demo      # scripted dry run in the terminal
make doctor    # checks permissions, keys, and models, and says how to fix them
```

## How a request runs

| Tier | Handles | Uses |
|---|---|---|
| 0 | Native `open_url` (URLs & YouTube/Google/GitHub search), shortcuts, opening apps, window tiling, repeat-scroll steering, context-aware dictation, and exact unique AX clicks | Local rules (~8 ms) |
| 1 | Fuzzy AX clicks where the control name is close but not exact, plus speech filtering and risk scoring | Local 395M System-1 decision model (`opendecider-nano`, ~45–54 ms) |
| 2 | Multi-step visual tasks and questions about what is on screen | Planner model with screenshot, `AXSelectedText`, follow-up memory, and Turn-1 AX coordinate hints |

Every command from every tier goes through the same safety gate.

## Latency

| Stage | Median | Range / Max | n |
|---|---:|---:|---:|
| On-device voice: Silero end-of-speech wait (`say` clips) | 657–669 ms | 554–771 ms | 5 × 3 clips |
| On-device voice: Parakeet v2 transcription (0.96–6.02 s audio) | 39–52 ms | max 54 ms | 5 × 3 clips |
| Live Accessibility prefetch (`FixtureApp`, runs while you speak) | 4.6 ms | p95 11 ms | 20/20 |
| Live Tier 0 shortcut (`"scroll down"` → event posted) | 7.6 ms | p95 11 ms | 20/20 |
| Live Tier 0 prefetched click (`"click Jev result N"` → verified `ax-press`) | 8.8 ms | p95 12 ms | 20/20 |
| Local System-1 decision model (`opendecider-nano`, M4 GPU) | 45–54 ms | up to 72 ms (dictation) | [see evals](docs/decision-models.md) |
| Live ChatGPT Plus vision turn (`codex:` → first verified `ax-press`) | 2,907 ms | 1,590 / 2,907 / 4,300 ms (run 1 cold) | 3/3 |

Measured on an Apple M4 (16 GB, macOS 27.2.1, commit `f72478e`). Each stage is timed separately; there is no single combined mic-to-redraw number yet. [Methods, offline timings, raw samples, and commands →](docs/latency.md)

## How it compares

| | OpenAI Skydive | Freefall | Opensky | OpenSkydive |
|---|---|---|---|---|
| Source | Closed | MIT | MIT | [AGPL-3.0](LICENSE) |
| Runs on | macOS | macOS 14+ | macOS, Windows, Linux | macOS 14+ |
| Install | ChatGPT desktop app | Build from source | Signed Mac and Windows installers, Linux builds | Build from source |
| Models | OpenAI | OpenAI, Anthropic, Gemini, OpenRouter, local | OpenAI, Gemini, OpenRouter, Vercel AI Gateway, local | OpenAI, Anthropic, Gemini, DeepSeek, OpenRouter, Claude Code MCP, local |
| ChatGPT plan instead of an API key | Pro or Business Premium | Yes, through your Codex CLI sign-in | Yes, through your Codex CLI sign-in | Yes, through Codex with an isolated sign-in (`~/.openskydive/codex-home`) |
| Speech | Streamed to OpenAI | Sent to a speech API or a live model | Sent to the model, or local Whisper | On-device Neural Engine (Parakeet v2/v3), or streamed in Gemini Live |
| Live screen video | Yes | Yes, in preview | Yes, with Gemini Live or MiniCPM | Yes, with Gemini Live |
| Visual replies & overlays | Text, drawings, and annotations | Labels, circles, arrows, and highlights | Labels | Dark visual reply card (`say`), `box` and `label` callouts |
| Acts without moving your pointer | Not documented | Yes, Background mode | Not documented | Yes, Background mode |
| Decision model on your Mac | Not documented | JSON answers from any supported model, local ones included | Not documented | [Models built for decisions](docs/decision-models.md), or JSON answers from any supported model |

Checked on December 15, 2026, against the [Skydive announcement](https://openai.com/index/meet-skydive/) and [help page](https://learn.chatgpt.com/docs/features/skydive), and the [Freefall](https://github.com/walidboulanouar/freefall) and [Opensky](https://github.com/saadkamal/opensky) READMEs. "Not documented" means those pages don't mention it. All of these projects move fast, so [open an issue](https://github.com/Heman10x-NGU/openskydive/issues) if a row is out of date.

## Models and subscriptions

| What you have | Setting | What you need |
|---|---|---|
| ChatGPT Plus, $20 a month | `codex:` | [Codex CLI](https://developers.openai.com/codex/cli/), then sign in to ChatGPT from the app (stored in isolated `~/.openskydive/codex-home`, shows live quota) |
| Claude Pro or Max | [Add OpenSkydive to Claude Code](#claude-pro-and-max) with its full path | [Claude Code](https://claude.com/claude-code) |
| DeepSeek Flash | `deepseek:` | `DEEPSEEK_API_KEY` |
| Google Gemini | `gemini:<model>` | `GEMINI_API_KEY` |
| Gemini Live: continuous voice and screen | `gemini-live:gemini-4-live` | `GEMINI_API_KEY` |
| OpenRouter | `openrouter:<model>` | `OPENROUTER_API_KEY` |
| OpenAI API | `openai:<model>` | `OPENAI_API_KEY` |
| Anthropic API | `anthropic:<model>` | `ANTHROPIC_API_KEY` |
| Nothing, 100% local | `ollama:qwen3-vl:2b` | [Ollama](https://ollama.com/) and `ollama pull qwen3-vl:2b` |

The planner must accept images. LM Studio, vLLM, and any OpenAI-compatible server also work, with `lmstudio:`, `vllm:`, and `openai-compatible:`. To try a setting from the terminal without sending any input:

```bash
.venv/bin/openskydive run --provider ollama:qwen3-vl:2b --decider local --text "open Safari"
```

### Claude Pro and Max

With a Claude plan, Claude Code is the planner and OpenSkydive is a tool it calls over MCP (the Model Context Protocol). You stay signed in to Claude Code, and OpenSkydive never sees your Claude login.

`make app` installs the `openskydive` command inside this folder, so give Claude Code the full path:

```bash
claude mcp add openskydive -- "$PWD/.venv/bin/openskydive" mcp
```

On its own, the MCP server only plans: it stays in dry run and sends no input. When `OpenSkydive.app` is running, `openskydive mcp` automatically finds the app's active local control socket (`~/.freefall/control-active.sock`) even when the app uses a random port, and the app's mode, safety gate, and confirmations still apply. A task runs in the app's current mode unless the call names another one. If you run a brain manually on a fixed port, pass `-e FREEFALL_PORT=<port>`.

## Local decision model

A System-1 decision model answers small typed questions with calibrated probabilities: whether speech is addressed to your Mac, which UI control a fuzzy `"click X"` refers to (Tier 1), and how risky an action is.

The default, in the app and in the terminal, is **OpenDecider nano** (395M, ~45–54 ms on Apple M4 GPU). Install it once:

```bash
make decider
```

This creates an isolated venv (`~/.openskydive/decider-venv`, separate from the brain's `.venv`), downloads the model, and serves it on `http://127.0.0.1:8000`.

- After that, the app auto-starts the model on launch and stops it when you quit. If a server already runs at that address, the app uses it and leaves it running.
- The app never downloads the model automatically. Until the model runs, the built-in rules (`local`) answer instead, and nothing waits for it.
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

- When a click comes from Tier 0, Tier 1, or a vision planner over a cached Accessibility snapshot, the safety gate knows the control's name and role. Controls matching `RISKY_LABEL` (such as "Delete", "Send", "Buy", or "Submit") ask you to confirm first.
- If a planner clicks an app with no Accessibility snapshot available, the decision model judges its risk instead. A vision-capable decider sees the screenshot; built-in rules and text-only models see only the task and command, so watch planner tasks and use dry run when unsure.
- Controls that only show, sort, play or close something (such as "Files changed" or "Order by date"), and shortcuts such as <kbd>⌘</kbd><kbd>1</kbd>, <kbd>⌘</kbd><kbd>B</kbd> and <kbd>⌘</kbd><kbd>W</kbd>, run without a question. The list is in `safety/gate.py`. In a terminal, <kbd>⌘</kbd><kbd>W</kbd> still asks.
- The gate asks before <kbd>⌘</kbd><kbd>Q</kbd>, a paste (except of a picture it just took), typing a line break outside an email body, typing into a terminal, a drag you did not ask for, and Return where it could send or submit something. Other typing runs without a question, because text alone submits nothing. Before it asks about Return, OpenSkydive checks which field has the focus: an address bar or a search field needs no question. Return runs without a question when you asked for it yourself: you said to search for the words just typed, or to send them in an AI app such as T3 Code, Claude, or ChatGPT. Saying "press enter" also counts as your yes. Otherwise chat apps, mail apps, and terminals always ask. It refuses piped scripts (`curl`/`wget … | sh`/`bash`/`zsh`/`python`), `sudo`, `rm -rf`, `diskutil erase`, and `csrutil disable`.
- Drawing runs without a question. When you ask for a drawing, or the app in front shows the tools of a drawing app (Excalidraw, tldraw, Figma), tool keys, drags and clicks on the canvas just run. Named controls such as "Share", shortcuts with <kbd>⌘</kbd>, and Finder, terminal, mail and chat apps keep the usual checks.
- A decision model can only make a verdict stricter. It can't approve something a rule stopped.
- <kbd>Esc</kbd> twice within one second stops everything and releases held keys. In Drive mode, moving the mouse or typing also stops the current action.

**What leaves your Mac**

- With on-device voice, audio stays on your Mac and silence costs nothing. A Gemini Live session is different: it streams your voice and screen to the provider while it is active.
- Screenshots go to the planner you pick. A cloud decision model receives them too if you pick one; the default `opendecider-nano` runs locally on your Mac. With a local planner (e.g., Ollama) and local decider, nothing leaves your machine.
- When your question needs a whole page, the planner can read the text of the web page in front, including the part below the screen. That text goes to the same planner as the screenshots and is never written to the log.
- Password fields are excluded from Accessibility snapshots.
- There is no telemetry.
- A log of each request stays on your Mac, in `~/Library/Logs/OpenSkydive/sessions`: what you said, the text it typed, each step, and how long it took. Only your macOS user can read it, the newest 50 sessions are kept, and words spoken into a password field are left out. To read it, run `.venv/bin/openskydive log`. Delete the folder at any time.

**How it is isolated**

- By default, the app starts its own brain on `127.0.0.1` with a random free port and a new 32-byte bearer token on every launch. The brain closes any WebSocket connection without that token. MCP uses a separate local socket that only your macOS user can open.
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

## License

OpenSkydive is an independent open-source project licensed under the **GNU Affero General Public License v3.0 (AGPL-3.0)** — see [LICENSE](LICENSE). Third-party components and upstream notices retain their respective open-source licenses in [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md). OpenSkydive is not affiliated with OpenAI.
