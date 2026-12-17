.DEFAULT_GOAL := plan
SHELL := /bin/bash

.PHONY: plan setup lint verify

plan:
	./scripts/setup.sh --plan core all-languages docker verify

setup:
	./scripts/setup.sh core

lint:
	bash -n scripts/setup.sh scripts/verify.sh config/shell.sh
	shellcheck scripts/setup.sh scripts/verify.sh config/shell.sh

verify:
	./scripts/verify.sh
