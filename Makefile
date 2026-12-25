PYTHON ?= python3
export PYTHONPATH := src
.PHONY: build check test test-native demo
build:
	swift build --package-path native

test:
	$(PYTHON) -m unittest discover -s tests -v

test-native: build
	DEEPDIVE_NATIVE=1 $(PYTHON) -m unittest discover -s tests -v

demo: build
	@set -e; task=runs/demo-$$(date +%Y%m%d-%H%M%S)-$$$$; \
	$(PYTHON) -m deepdive init "$$task" --rows 18; \
	$(PYTHON) -m deepdive run "$$task" --policy control; \
	$(PYTHON) -m deepdive grade "$$task"

check: test
	ruff check src tests tools/compare.py
	ruff format --check src tests tools/compare.py
