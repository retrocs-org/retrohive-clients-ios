# Release targets, identical in every RetroHive repository. Included from the
# Makefile; everything specific to this repository is in tools/release.json.
#
#   make release-plan                what would be built, from which version
#   make release                     run the checks and build dist/ with SHA-256s
#   make release-verify              re-check dist/ against the tree and manifest
#   make release-prepare             stage GitHub assets and notes in dist/release
#   make release-publish CONFIRM=1   tag, upload, verify and publish on GitHub
#   make set-version V=1.1.0         write the version everywhere it is declared
#   make bump-build                  next build number

PYTHON ?= python3
RELEASE_OUTPUT ?= dist
release-tool = $(PYTHON) tools/release.py

.PHONY: release release-plan release-verify release-prepare release-publish set-version bump-build

release-plan:
	$(release-tool) plan --output "$(RELEASE_OUTPUT)"

release:
	$(release-tool) build --output "$(RELEASE_OUTPUT)"

release-verify:
	$(release-tool) check --output "$(RELEASE_OUTPUT)"

release-prepare:
	$(release-tool) prepare --output "$(RELEASE_OUTPUT)"

release-publish:
	@[ "$(CONFIRM)" = "1" ] || { echo "This publishes a public GitHub release. Run: make release-publish CONFIRM=1" >&2; exit 1; }
	$(release-tool) publish --to github --confirm-publish --output "$(RELEASE_OUTPUT)"

set-version:
	@[ -n "$(V)" ] || { echo "make set-version V=MAJOR.MINOR.PATCH" >&2; exit 1; }
	$(release-tool) set-version "$(V)"

bump-build:
	$(release-tool) bump-build
