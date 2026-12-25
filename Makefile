PYTHON ?= python3
export PYTHONPATH := src
.DEFAULT_GOAL := app
.PHONY: app install run build check test test-native test-desktop demo workbench
app:
	bash tools/app.sh

install:
	bash tools/app.sh --install

run demo: app
	open "$$(bash tools/app.sh --path)"

build:
	swift build --package-path native

test:
	$(PYTHON) -m unittest discover -s tests -v

# Check the existing app without rebuilding, bringing it forward or requesting access.
.PHONY: permissions
permissions:
	@set -eu; result=$$(mktemp); trap 'unlink "$$result"' EXIT; \
	/usr/bin/open -ngjW --stdout "$$result" "$$(bash tools/app.sh --path)" --args --check --app-permissions; \
	grep -v '^DeepDive checks passed' "$$result"; grep -q '^DeepDive checks passed' "$$result"

.PHONY: test-composer test-signing
test-signing: app
	$(PYTHON) tools/test_signing.py

test-composer: build
	native/.build/debug/DeepDive --check --check-no-input

# These integration tests display fixture windows on the active desktop.
test-native: build
	native/.build/debug/FreefallChecks
	DEEPDIVE_NATIVE=1 $(PYTHON) -m unittest discover -s tests -v
	native/.build/debug/DeepDive --check

test-desktop: build
	native/.build/debug/DeepDive --check --bar-fixture
	native/.build/debug/DeepDive --check --border-fixture
	native/.build/debug/DeepDive --check --pointer-fixture
	$(PYTHON) tools/test_desktop.py

workbench: build
	@set -e; task=runs/demo-$$(date +%Y%m%d-%H%M%S)-$$$$; \
	$(PYTHON) -m deepdive init "$$task" --rows 18; \
	$(PYTHON) -m deepdive run "$$task" --policy control; \
	$(PYTHON) -m deepdive grade "$$task"

check: test
	ruff check src tests tools/compare.py tools/test_desktop.py tools/test_pilot.py tools/test_voice.py tools/test_signing.py engine/worker.py engine/checks.py engine/voice.py engine/festival.py engine/test_festival.py engine/webstudy.py engine/programme.py
	ruff format --check src tests tools/compare.py tools/test_desktop.py tools/test_pilot.py tools/test_voice.py tools/test_signing.py engine/worker.py engine/checks.py engine/voice.py engine/festival.py engine/test_festival.py engine/webstudy.py engine/programme.py

.PHONY: test-pilot test-engine
test-engine:
	bash tools/engine.sh
	"$(HOME)/Library/Application Support/DeepDive/engine-v1/bin/python" -IB engine/checks.py
	"$(HOME)/Library/Application Support/DeepDive/engine-v1/bin/python" -B engine/test_festival.py

test-pilot: build test-engine
	$(PYTHON) tools/test_pilot.py

.PHONY: voice test-voice test-voice-field
# Uses only an owned, hidden AppKit field. Requires AX for the test runner.
test-voice-field: build
	native/.build/debug/DeepDive --check --check-field
	$(PYTHON) tools/test_voice.py --check-voice-field

voice:
	bash tools/voice.sh

test-voice: build voice
	$(PYTHON) tools/test_voice.py

.PHONY: test-courier live-courier
test-courier: build
	native/.build/debug/DeepDive --check --courier-fixture

# Opt-in paid run. No model credentials in the command line or environment.
SEED ?= 621
live-courier: app
	"$$(bash tools/app.sh --path)/Contents/MacOS/DeepDive" --check --live-courier "$(SEED)" --ask-key
