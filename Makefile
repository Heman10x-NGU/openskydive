# OpenSkydive: one-word entry points. Everything stays inside this folder (.venv, app/build).
PY := .venv/bin/python
CLI := $(PY) -m freefall.cli

# The local decision model gets its own venv, outside this folder: it needs torch, the brain does not.
DECIDER_VENV := $(HOME)/.openskydive/decider-venv
DECIDER_VERSION := 0.9.0
DECIDER_MODEL := manjunathshiva/opendecider-nano
DECIDER_REVISION := 1e1f0a7322e446c5ae9bbe840df11680f18a752a
DECIDER_READY := $(DECIDER_VENV)/.opendecider-$(DECIDER_VERSION)

.PHONY: app app-debug brain-only sign-cert dmg open brain decider doctor demo test test-python test-swift clean help

help:
	@echo "make sign-cert   create persistent local 'OpenSkydive Dev' code-signing cert in Login Keychain"
	@echo "make app         Python brain + OpenSkydive.app in one go (scripts/install.sh)"
	@echo "make app-debug   same, with a faster debug build of the app"
	@echo "make dmg         package app/build/OpenSkydive.app + /Applications into app/build/OpenSkydive.dmg"
	@echo "make open        open app/build/OpenSkydive.app"
	@echo "make doctor      check permissions, keys and models, with fixes in plain words"
	@echo "make demo        safe dry run in the terminal with the scripted demo model (no key)"
	@echo "make brain       run the brain on ws://127.0.0.1:8765 (the app starts one by itself)"
	@echo "make decider     install and run the default decision model, OpenDecider nano, on http://127.0.0.1:8000"
	@echo "                 (first run downloads 0.8 GB; after that the app starts it by itself)"
	@echo "make test        Python tests and Swift tests"
	@echo "make clean       remove .venv and build output"

sign-cert:
	app/scripts/sign-cert.sh

app:
	scripts/install.sh

app-debug:
	scripts/install.sh --debug

brain-only:
	scripts/install.sh --brain

dmg:
	app/scripts/dmg.sh

open:
	open app/build/OpenSkydive.app

$(PY):
	scripts/install.sh --brain

brain: $(PY)
	$(CLI) serve

# The marker is written last, so an interrupted install starts over. torch has no Python 3.15 build yet.
$(DECIDER_READY):
	@set -e; mkdir -p "$(dir $(DECIDER_VENV))"; \
	if command -v uv >/dev/null 2>&1; then \
	  uv venv --clear --python '>=3.10,<3.15' "$(DECIDER_VENV)"; \
	  uv pip install --python "$(DECIDER_VENV)/bin/python" 'opendecider[serve]==$(DECIDER_VERSION)'; \
	else \
	  for py in python3.13 python3.12 python3.11 python3.14 python3.10 python3 ''; do \
	    "$$py" -c 'import sys; sys.exit(not (3, 10) <= sys.version_info < (3, 15))' 2>/dev/null && break; \
	  done; \
	  [ -n "$$py" ] || { echo "error: make decider needs Python 3.10 to 3.14, or uv (https://docs.astral.sh/uv/)" >&2; exit 1; }; \
	  "$$py" -m venv --clear "$(DECIDER_VENV)"; \
	  "$(DECIDER_VENV)/bin/python" -m pip install --disable-pip-version-check 'opendecider[serve]==$(DECIDER_VERSION)'; \
	fi
	@touch "$@"

decider: $(DECIDER_READY)
	"$(DECIDER_VENV)/bin/opendecider" serve --model $(DECIDER_MODEL) --revision $(DECIDER_REVISION) --host 127.0.0.1 --port 8000

doctor: $(PY)
	$(CLI) doctor

demo: $(PY)
	$(CLI) run --provider fake:demo --decider local --text "show me a dry run"

test: test-python test-swift

test-python: $(PY)
	$(PY) -m pip install --quiet --disable-pip-version-check -e '.[dev]' 2>/dev/null || uv pip install --quiet --python $(PY) -e '.[dev]'
	$(PY) -m pytest -p no:cacheprovider

test-swift:
	app/scripts/test.sh

clean:
	rm -rf .venv app/build app/.build
