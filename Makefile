XDG := $(CURDIR)/.xdg-test
# The suite runs in a fixed zone so zone conversions are reproducible anywhere.
TEST_TZ ?= America/Chicago
NVIM_ENV := TZ="$(TEST_TZ)" XDG_CONFIG_HOME="$(XDG)/config" XDG_DATA_HOME="$(XDG)/data" XDG_STATE_HOME="$(XDG)/state" XDG_CACHE_HOME="$(XDG)/cache"
.PHONY: test test-fast test-serial test-upstream check ci lint dist dist-check bench format format-check helptags

# The suite inherited from nvim-orgmode (tests/plenary), for changes under
# lua/orgmode. One file: make test-upstream FILE=tests/plenary/capture
test-upstream:
	@$(NVIM_ENV) nvim --headless --clean -u tests/test.lua "$(FILE)"

# Run all specs, or a subset: make test ORGPLUS_TEST='repeater'
# Each spec file runs in a Neovim of its own, JOBS of them at a time
# (default: the number of processors). One file: make test SPEC=todo_spec.lua
test:
	@$(NVIM_ENV) ORGPLUS_XDG="$(XDG)" ORGPLUS_JOBS=$(JOBS) ORGPLUS_SPEC=$(SPEC) nvim --headless -u NONE -l tests/parallel.lua

# Fast feedback on a clean checkout, without Emacs, Plenary or export tools.
FAST_SPECS := installation_spec.lua,setup_spec.lua,help_spec.lua,parser_consistency_spec.lua
FAST_SPECS := $(FAST_SPECS),fixtures_spec.lua,capture_spec.lua,agenda_keys_spec.lua,agenda_refresh_spec.lua
FAST_SPECS := $(FAST_SPECS),file_integrity_spec.lua,write_failure_spec.lua,tz_spec.lua
test-fast:
	@$(MAKE) --no-print-directory test SPEC=$(FAST_SPECS)

# The same specs one after another in a single Neovim, as before.
test-serial:
	@$(NVIM_ENV) ORGPLUS_SPEC=$(SPEC) nvim --headless -u tests/init.lua -c "luafile tests/run.lua"

# Both suites; what a commit should pass. Used by .githooks/pre-commit.
check: test test-upstream

# CI requires the optional integrations. Ordinary local runs may skip them.
ci: export ORGPLUS_STRICT = 1
ci: check

# Limit the style gate to the public entry points and test infrastructure
# until the existing codebase has a consistent formatting baseline.
lint:
	stylua --check lua/orgplus tests/init.lua tests/lint.lua tests/minimal_init.lua tests/parallel.lua \
		tests/prepare_parser.lua tests/run.lua tests/test.lua tests/spec/installation_spec.lua tests/spec/runner_spec.lua tests/spec/setup_spec.lua
	@$(NVIM_ENV) nvim --headless -u NONE -i NONE -l tests/lint.lua

# Build a source distribution from the selected Git revision (default HEAD).
dist dist-check:
	@CHECK_DIST=$(if $(filter dist-check,$@),1,0) bin/dist "$(REF)"

# Synthetic collections, measured in fresh Neovim processes. Optional LuaJIT sampling.
bench:
	@$(NVIM_ENV) ORGPLUS_RUNS="$(RUNS)" ORGPLUS_CASES="$(CASES)" ORGPLUS_PROFILE="$(PROFILE)" nvim -l tests/benchmark/run.lua

# Formatting uses StyLua with the settings in stylua.toml.
format:
	stylua lua tests ftplugin indent

format-check:
	stylua --check lua tests ftplugin indent

# Ship the index so :help works from an immutable plugin directory.
helptags:
	@$(NVIM_ENV) nvim --clean --headless -c 'helptags doc' -c 'qa!'
