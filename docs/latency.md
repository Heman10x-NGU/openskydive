# Latency

Every number on this page was measured on one Mac: Apple M4, 10 cores, 16 GB of memory, macOS 27.2.1. Routes that have not been run say so and give the command that measures them.

## What has not been measured yet

There is no end-to-end number yet, from the end of your speech to the action on screen. The measurements below cover parts of that path, so don't read any of them as "time to click".

| Stage | Status |
|---|---|
| You stop talking → transcript ready (on-device voice) | Not measured. `scripts/bench.py` does not cover it yet |
| Transcript → command sent to the app | [Measured](#the-brain-without-a-model) |
| Planner model writes its commands | [Measured once](#one-chatgpt-plus-turn), with ChatGPT Plus |
| Command → event posted on the Mac | Pending live run on release build |
| App redraws | Not measured. It depends on the app |

One part of the first stage is a setting. An utterance ends after a 380 ms pause by default, and the speech detector works in 256 ms steps, so it waits for two silent steps before transcription starts.

## The brain without a model

Tier 0 is the set of requests the brain handles with local rules and no model call: shortcuts such as "scroll down", and clicks on a control whose name matches exactly.

Measured on 2026-12-15 at commit `490a9ff` with Python 3.13.13. Each route ran 20 times after 5 untimed warm-up runs.

| Route | Median (ms) | p95 (ms) | Min (ms) | Max (ms) | n |
|---|---:|---:|---:|---:|---:|
| Tier 0 shortcut routing, "scroll down" | 0.0063 | 0.0074 | 0.0062 | 0.0075 | 20 |
| Tier 0 exact match, "click Search" | 0.0347 | 0.0377 | 0.0340 | 0.0378 | 20 |
| Safety rule, click on "Delete" | 0.0018 | 0.0019 | 0.0017 | 0.0019 | 20 |
| Dictation routing and cleanup | 0.0056 | 0.0058 | 0.0051 | 0.0058 | 20 |
| WebSocket round trip, "scroll down" | 0.242 | 0.342 | 0.218 | 0.357 | 20 |
| WebSocket round trip, "click Search" | 0.371 | 0.446 | 0.334 | 0.617 | 20 |
| WebSocket round trip, dictation | 0.228 | 0.241 | 0.211 | 0.255 | 20 |

Raw samples: [benchmarks/offline-tier0.jsonl](benchmarks/offline-tier0.jsonl).

### What each clock covers

| Routes | Starts | Stops | Leaves out |
|---|---|---|---|
| Routing, match, and dictation | The text and its context are in memory | The command, or the cleaned text, is ready | Speech, accessibility prefetch, safety gate, network, and the action |
| Safety rule | The command is in memory | The rule answers "ask first" | Your answer, and any decision model |
| WebSocket round trip | The client starts to send the transcript | The client has read the command | Speech, accessibility prefetch, and the action |

- The WebSocket routes run the real session code in a second process over `127.0.0.1`, with the bearer token and the safety gate on. The decision model is the built-in rules (`local`).
- In the WebSocket routes, the test client is a Python script. It acknowledges each command and runs none.
- "click Search" searches a generated list of 120 elements with one match. The list is sent along with the transcript, as the app does after it reads the list while you speak. Reading it from a real app takes extra time, and `--live` measures that separately.
- p95 is the nearest-rank value, so it is always a real sample. With 20 runs it is the 19th fastest.

## One ChatGPT Plus turn

This is a single turn, so treat it as proof that the path works. It says nothing about the spread.

| Measurement | Time | n |
|---|---:|---:|
| First token | 3,348 ms | 1 |
| First complete command | 3,810 ms | 1 |
| Whole turn | 3,852 ms | 1 |

- The model was `gpt-6.3-astra` at `low` effort and standard speed, through `codex-cli 0.177.4` on a ChatGPT Plus plan. It ran on 2026-12-15.
- The input was one 1024x640 JPEG at quality 65 (22,667 bytes) of a simple test screen, and the request "Click the Search box, type hello, and click Go."
- The reply was four command lines with points on a 0 to 1000 grid (`norm1000`). Both clicks landed inside their targets, at most 1 px from the center.
- The clock starts when `turn/start` is sent to a running Codex process with an open thread. It stops at the event named in the table.
- It leaves out speech, screen capture, image encoding, the clicks themselves, and setup. In that run, setup took 59 ms for `initialize`, 1,401 ms for `account/read`, and 49 ms for `thread/start`.

This turn came from a separate test script, before the provider was built into OpenSkydive. The live command below measures the shipped path.

## Live routes

| Route | Clock | Result |
|---|---|---|
| Tier 0 shortcut, "scroll down" | Transcript handed to the brain → client reports the scroll posted | Pending live run on release build |
| Accessibility prefetch | Brain asks for FixtureApp's elements → list received | Pending live run on release build |
| Tier 0 prefetched click | Transcript handed to the brain → client reports the click done | Pending live run on release build |
| ChatGPT Plus, `codex:` | Transcript handed to the brain → client reports the first action done | Pending live run on release build |
| Ollama, `ollama:qwen3-vl:2b` | Same as above | Pending live run on release build |
| Gemini Live, `gemini-live:gemini-4-live` | Last voiced audio sent → first action done | Pending live run on release build |

FixtureApp is a small test window that `make app` builds. The live clicks use its "Jev result" links. "click Search" would not be a Tier 0 click there, because its search field and its button share that name and an exact match must be unique.

## Run it yourself

The offline routes need no key, no network, and no app build, and they send no input to your Mac:

```bash
make brain-only
.venv/bin/python scripts/bench.py --offline --runs 20
```

The live routes need the app build, plus Accessibility and Screen Recording permission for your terminal. They open FixtureApp and act only inside it, in background mode:

```bash
make app
.venv/bin/python scripts/bench.py --live --runs 20
```

Model routes spend quota or API credit, so each one runs only when you name it. They run 3 times by default (`--model-runs`):

```bash
# ChatGPT Plus. Sign in from the app first.
.venv/bin/python scripts/bench.py --live --vision codex: --out docs/benchmarks/live-codex.jsonl

# Local model
ollama pull qwen3-vl:2b
.venv/bin/python scripts/bench.py --live --vision ollama:qwen3-vl:2b --out docs/benchmarks/live-ollama.jsonl

# Gemini Live. Needs GEMINI_API_KEY.
.venv/bin/python scripts/bench.py --live --gemini-live gemini-live:gemini-4-live --out docs/benchmarks/live-gemini.jsonl
```

- Each run prints the table and saves every sample as JSON lines, with the machine, the commit, and the load average. Without `--out`, a live run replaces `docs/benchmarks/live.jsonl`.
- Failed runs stay in the file and show up in the sample count, for example `2 of 3`. The command then exits with status 1.
- For clicks and vision turns, the script reads FixtureApp's label afterwards and counts the run only when the right item opened.
- The first `codex:` or `ollama:` run includes starting Codex or loading the model. The raw file keeps the order, so you can tell it apart.
