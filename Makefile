# The library's checks: every course loads and passes its static checks, every
# test passes, every script passes shellcheck, and no secret is committed.

SIDERA ?= sidera
CONTAINER ?= docker
GITLEAKS_IMAGE := zricethezav/gitleaks:latest
TRUFFLEHOG_IMAGE := ghcr.io/trufflesecurity/trufflehog:latest

# the modules with a main(ctx): the courses a project can apply as they are
COURSES := $(shell grep -rl --include='*.star' '^def main(ctx)' . | grep -v -e '/\.sidera/' -e '^\./lab/' | sort)
# what a project can load: all but the tests and the courses of the lab
MODULES := $(shell find . -name '*.star' -not -name '*_test.star' -not -path './.sidera/*' -not -path './build/*' -not -path './lab/*' | sort)
SCRIPTS := $(shell find . -name '*.sh' -not -path './.sidera/*' -not -path './build/*' -not -path './docs/*' -not -path './.github/*' | sort)

.PHONY: help
help: ## list the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk -F':.*## ' '{printf "  %-10s %s\n", $$1, $$2}'

.PHONY: check
check: preflight strict test shellcheck docs-test ## everything CI checks

.PHONY: preflight
preflight: ## course preflight of every course, and of every module that has none
	@for c in $(COURSES); do $(SIDERA) course preflight "$$c" >/dev/null || { echo "preflight failed: $$c"; exit 1; }; done
	@echo "preflight: $(words $(COURSES)) courses ok"
	@sh docs/preflight-modules.sh "$(SIDERA)" $(filter-out $(COURSES),$(MODULES))

.PHONY: strict
strict: ## every module documents its functions, settings and constants (sidera 0.17.0)
	@$(SIDERA) module show --strict $(MODULES)

.PHONY: test
test: ## course test of every *_test.star
	@$(SIDERA) course test .

.PHONY: shellcheck
shellcheck: ## the scripts are POSIX sh, checked as sidera runs them (after set -eu; check and apply called for cmd.ensure)
	@for f in $(SCRIPTS); do \
		{ echo 'set -eu'; cat "$$f"; grep -q '^apply() {' "$$f" && printf '\ncheck "$$@"\napply "$$@"\n'; true; } | \
			shellcheck -s sh - || { echo "shellcheck: $$f"; exit 1; }; \
	done
	@echo "shellcheck: $(words $(SCRIPTS)) scripts ok"

.PHONY: docs-test
docs-test: ## every module has a manual that names its functions and settings
	@cd docs && go test -count=1 ./... # the manuals are outside the module: no cached result

.PHONY: docs
docs: ## the manual of every module, into build/docs
	@docs/build.sh

.PHONY: secrets
secrets: ## scan the history and the working tree for secrets (run before every commit)
	@$(CONTAINER) run --rm -v "$(CURDIR)":/repo:ro $(GITLEAKS_IMAGE) git /repo --config /repo/.gitleaks.toml --no-banner --redact
	@$(CONTAINER) run --rm -v "$(CURDIR)":/repo:ro $(GITLEAKS_IMAGE) dir /repo --config /repo/.gitleaks.toml --no-banner --redact
	@$(CONTAINER) run --rm -v "$(CURDIR)":/repo:ro $(TRUFFLEHOG_IMAGE) git file:///repo --results=verified,unknown --fail --no-update
	@$(CONTAINER) run --rm -v "$(CURDIR)":/repo:ro $(TRUFFLEHOG_IMAGE) filesystem /repo --exclude-paths=/repo/.trufflehog-exclude --results=verified,unknown --fail --no-update
