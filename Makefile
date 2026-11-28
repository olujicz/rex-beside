# Developer entry points. See README "Development".
.PHONY: check lint fmt test test-offline hooks

check: lint test

lint:
	sh tests/lint.sh

fmt:
	sh tests/lint.sh --fix

test:
	sh tests/run.sh

test-offline:
	sh tests/run.sh --offline

hooks:
	git config core.hooksPath .githooks
