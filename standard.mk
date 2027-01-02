# standard.mk — the shared Makefile for just-buildit and doppler-dsp repos.
#
# Canonical copy:  https://just-buildit.github.io/standard.mk
# Design RFC:      doppler-dsp/doppler#555
# Plan + criteria: just-buildit/.github README, "Makefile standard"
#
# This file is VENDORED VERBATIM and never edited in place. `make lint` runs
# the drift gate (`standard-check`), which fetches the canonical copy and fails
# on any edit; an older canonical copy passes with a note. Per-repo variation is expressed as CONFIGURATION — the
# variables below, set in the repo's own Makefile before `include standard.mk`
# — never as a local edit, because a local edit is the fork this exists to
# prevent.
#
# The contract:
#
#   Makefile                configuration only: feature flags, command
#                           variables, `include standard.mk`, and any target
#                           genuinely local to the repo.
#   standard.mk             the shared targets (this file).
#   local.mk                optional, auto-included; may only ADD targets,
#                           never redefine a standard one.
#   pyproject.toml          WHICH tools, at WHAT versions.
#   uv.lock                 pins them, committed.
#   .pre-commit-config.yaml WHEN a check fires; dispatches to `make -s
#                           lint-<tool>` so it cannot drift from `make format`.
#   bootstrap.toml          system packages, consumed by `install-deps`.
#   .github/workflows       calls `make <target>`; anything else must be
#                           provably environment plumbing.
#
# Two rules keep the whole thing honest, and both are gates rather than
# review, because none of the drift this replaces was decided — it accumulated:
#
#   * `help` is GENERATED. Every active target carries a `## description` on
#     its rule line, and `help-check` fails if one is missing or if `help`
#     would advertise something that does not exist.
#   * `.PHONY` is derived from `STD_TARGETS`, and `ghost-check` fails if a
#     declared target has no recipe behind it — the failure mode where `make
#     wheel` exits 0 having done nothing.
#
# ── Configuration reference ──────────────────────────────────────────────────
#
# Feature flags (set to 1 to enable; unset means the group is not defined at
# all, so its targets do not exist and `help` does not list them):
#
#   HAS_C HAS_PYTHON HAS_RUST HAS_DOCS HAS_DOXYGEN HAS_BENCH HAS_COVERAGE
#   HAS_RELEASE HAS_CHANGELOG HAS_EXAMPLES HAS_CI_IMAGE HAS_PACKAGER_IMAGE
#   HAS_PR_WATCH
#
# A command variable either has a universally correct default (`TEST_RUST_CMD`
# is `cargo test`) or is REQUIRED once its flag is on — see "Required
# configuration" below for why that is a parse-time error rather than a gate.
# Genuinely optional hooks (`DOCS_PREPARE`, `DOCS_CHECK_CMD`,
# `RELEASE_BRANCH_NOTES`) default to empty and simply do nothing.

# ── Preconditions ────────────────────────────────────────────────────────────

# GNU make only, 3.81 or newer. `.FEATURES` arrived in 3.81 and exists in no
# BSD make, so its absence is the probe. Checked because the failure otherwise
# surfaces as an inscrutable syntax error hundreds of lines away.
#
# 3.81 specifically, NOT 3.82: that is what macOS still ships as `make`, so a
# probe for anything newer rejects every macOS CI runner. It cost a red matrix
# to learn — `.RECIPEPREFIX` (3.82+) was the first probe here.
ifeq ($(origin .FEATURES),undefined)
$(error standard.mk requires GNU make 3.81+ (try gmake))
endif

# POSIX sh, so no recipe may rely on a bashism. Overridable, but only
# deliberately: make always has SHELL defined, so `?=` here would never fire.
STD_SHELL ?= /bin/sh
SHELL      = $(STD_SHELL)

# The vendored file the drift gate compares, and where it compares against.
#
# The URL is the DEFAULT, not something each adopter opts into, because the
# opt-in version fails open: a repo that vendors this file and forgets the one
# line has no drift protection at all, and says so only as a cheerful "inert"
# notice that reads like a pass. Armed on vendoring is the only default that
# cannot be silently skipped.
#
# A repo can still opt out deliberately with `STANDARD_URL =` in its Makefile,
# which is greppable across the org — unlike an omission.
STANDARD_FILE ?= standard.mk
STANDARD_URL  ?= https://just-buildit.github.io/standard.mk

# Everything ELSE vendored verbatim from canonical, as repo-relative paths —
# shared scripts today, and anything a target invokes rather than defines.
# `standard.mk` is not listed: it carries the URL that locates all the others.
#
# The base is DERIVED from STANDARD_URL rather than stated again, so a repo
# aimed at a staging mirror moves its whole vendored set together instead of
# checking one file against staging and the rest against production.
VENDORED_FILES  ?=
VENDOR_BASE_URL ?= $(dir $(STANDARD_URL))

# Canonical's git history, where standard-check looks up a copy that differs
# from the published one: an older canonical version is BEHIND, not drifted.
# Set only beside the default STANDARD_URL; a repo aimed at another URL names
# that one's history here, or keeps the strict comparison.
STANDARD_REPO ?= $(if $(filter https://just-buildit.github.io/standard.mk,\
    $(STANDARD_URL)),https://github.com/just-buildit/just-buildit.github.io.git)

# Where vendored file $f is fetched from, as shell that sets `u`. ONE
# derivation, used by both standard-update and standard-check, so the fetch
# and the check cannot disagree about where a file lives.
#
# A path under `.github/` is served from `github/` (no dot): Pages publishes
# dotfiles but never the `.github/` directory, and `.github/dependabot.yml`
# is the one place Dependabot reads its config. So canonical publishes
# `github/dependabot.yml`, and an adopter lists `.github/dependabot.yml`.
#
# The x prefix is load-bearing: an empty STANDARD_FILE expands the first
# pattern to a bare ) and the shell dies on a syntax error. Quoted, so an
# exact match rather than a glob. So is the ( that opens each pattern:
# _std_behind uses this inside $(...), where bash 3.2 (the /bin/sh of every
# macOS) takes an unopened ) for the end of the substitution, and the whole
# recipe is then a syntax error.
_std_vendor_src = case "x$$f" in \
        ("x$(STANDARD_FILE)") u="$(STANDARD_URL)" ;; \
        (x.github/*)          u="$(VENDOR_BASE_URL)github/$${f\#.github/}" ;; \
        (*)                   u="$(VENDOR_BASE_URL)$$f" ;; \
    esac

# The executable bit of vendored file $f, derived from its CONTENT: set when
# the file starts with `#!`, clear otherwise. The fetch is an HTTP GET from
# Pages, which carries no file modes, so content is the one thing both ends
# hold. mirror.yml's "Set modes from content" step repeats the `#!` rule;
# change both. Sets `want` (what the content says) and `have` (what the repo
# holds), `x` or `-`. `have` is read from the git index, because a Windows
# checkout may run with core.fileMode=false and the filesystem then says
# nothing true about the mode. An UNTRACKED file has no index entry, and its
# filesystem bit cannot be trusted either: on an all-executable mount (WSL
# on /mnt/c, some network shares) chmod cannot clear it, so a comparison
# could never pass (#296). `have` is then `?`: the mode is not checked until
# the file is tracked, and standard-check says how many it skipped. Only exit
# 1 means untracked; any other failure is git itself broken (no repository,
# a safe.directory refusal, a corrupt index) and fails the recipe (#302).
#
# Two halves so standard-update can read the content rule from a FETCHED copy
# (the file on disk is still the old one) while git is asked about the real
# path (#305): _std_want reads $$f's bytes, _std_have asks git about $$f.
_std_want = want=-; \
    if [ "$$(head -c2 "$$f")" = '\#!' ]; then want=x; fi
_std_mode = $(_std_want); $(_std_have)
_std_have = have=?; \
    gerr=$$(git ls-files --error-unmatch -- "$$f" 2>&1 >/dev/null); \
    grc=$$?; \
    if [ "$$grc" = 0 ]; then \
        : "An unmerged entry has three stage lines, not one mode."; \
        if [ -n "$$(git ls-files -u -- "$$f")" ]; then \
            echo "ERROR: $$f is unmerged; resolve it first."; \
            exit 1; \
        fi; \
        have=-; \
        case "$$(git ls-files -s -- "$$f")" in 100755*) have=x ;; esac; \
        : "An intent-to-add entry (git add -N) holds the EMPTY blob, so a"; \
        : "mode change would stage a 0-byte file: treat it as untracked."; \
        : "Read from the entry's own flags (0x20000000, shown by --debug):"; \
        : "git diff --diff-filter=A misses an ITA entry that also carries"; \
        : "assume-unchanged or skip-worktree (issue 307). Measured on 2.25.1"; \
        : "and 2.53.0 alike; 2.25 is the floor tested."; \
        gflags=$$(git ls-files --debug -- "$$f" | sed -n 's/.*flags: //p'); \
        if [ $$((0x$${gflags:-0} & 0x20000000)) -ne 0 ]; then have=?; fi; \
    elif [ "$$grc" != 1 ]; then \
        echo "ERROR: git ls-files failed on $$f (exit $$grc), so its mode"; \
        echo "  cannot be read: $$gerr"; \
        exit 1; \
    fi

# ── Tooling ──────────────────────────────────────────────────────────────────
# The ONLY place a tool binary is named. Versions live in pyproject.toml's dev
# group and are pinned by uv.lock; humans, hooks and CI all reach the tools
# through the targets below, so a flag change is a one-line edit rather than a
# hunt through the Makefile, the hook config and the workflows.
#
# Corollary: never invoke a linter with `uvx` or a global install. `uvx ruff`
# resolves to whatever released today, which formats differently from the
# pinned ruff and silently rewrites unrelated files.
UV         ?= uv
DEV_RUN    ?= $(UV) run --group dev
PRE_COMMIT ?= $(DEV_RUN) pre-commit
SYNC_CMD   ?= $(UV) sync

# ── Required configuration ───────────────────────────────────────────────────
# A flag turns a group ON, which makes that group's commands mandatory.
#
# This is a parse-time error rather than a gate because an empty command is
# invisible to every gate: it stamps out a target with an EMPTY recipe, and
# make records that as having a recipe, so ghost-check sees a healthy target
# and `help` advertises it — while `make <it>` exits 0 having done nothing.
# That is the exact shape of the bug this standard exists to end, so the
# standard must not be able to reintroduce it through configuration.
_std_require = $(if $(strip $($(1))),,$(error $(2) is on, but $(1) is empty \
    — set it in the Makefile, or turn $(2) off))

# ── Universal command variables ──────────────────────────────────────────────

# The table's rule: the suite, or the build where there is native code.
ALL_DEPS       ?= $(if $(filter 1,$(HAS_C)),build,test)
TEST_CMD       ?=
TEST_FAST_CMD  ?=
CLEAN_PATHS    ?=
CLEAN_CMD      ?=

# The interpreter every vendored Python script runs under (#327). Linux and
# macOS have `python3`; a Windows box with Python from winget may not, its
# `python3` being the Microsoft Store alias stub, so set `STD_PYTHON = py -3`
# (or `uv run python`), before or after the include: it is read only when a
# recipe runs, and it may be more than one word. A path in it takes
# forward slashes (`C:/Python314/python.exe`): a recipe that goes through
# sh drops backslashes, so `C:\Python314\python.exe` works in some targets
# and is "not found" in others (measured on Windows, GNU make 4.4.1, #327).
# Only `release-watch` exports it, for the vendored shell script it runs
# (release-watch.sh): an export to every recipe costs every adopter
# environment space (#257). A literal `python3` anywhere else in this file
# is refused by tests/test_std_python.py.
STD_PYTHON     ?= python3

# `lint-<tool>` dispatch. LINT_TOOLS names the tools; LINT_<tool> holds the
# command (a `define` block for anything multi-line). The rules are stamped out
# below, so adding a tool is one entry plus one variable, in the repo Makefile,
# with the hook config dispatching inward to the target that results.
#
# ruff never touches a vendored file. When LINT_ruff or LINT_ruff-format is
# set, the end of this file appends $(STD_RUFF_EXCLUDE) to it: the `.py` and
# `.pyi` entries of VENDORED_FILES as a `--config 'extend-exclude=[...]'`,
# plus `--force-exclude` so a path named on the command line is excluded
# too. A vendored file is held verbatim by standard-check, so a local ruff
# pass over one is a guaranteed drift failure; each adopter kept its own
# exclude list for this, and the lists drifted (a file added here reached
# none of them). The CLI value ADDS to a pyproject `extend-exclude` rather
# than replacing it, and `ruff format` has no `--extend-exclude` flag, which
# is why it is spelled through `--config`. A multi-line `define` LINT_ruff
# places $(STD_RUFF_EXCLUDE) itself; nothing is appended to a command that
# already names it. Other formatters (shfmt, mdformat...) still need the
# vendored files excluded by hand.
LINT_TOOLS   ?=
# Which of those to run, in order, for `format`. Separate from LINT_TOOLS
# because a checker that cannot fix anything has no business in `format`.
FORMAT_TOOLS ?= $(LINT_TOOLS)

# Aggregates. TEST_ALL_DEPS and GATES_DEPS are prerequisite lists, so a repo
# extends them by naming targets rather than by copying recipes.
TEST_ALL_DEPS ?= test
GATES_DEPS    ?= lint test-all

# `gates` promises "every gate that guards a merge", but only the repo knows its
# CI job list — so this list, defaulted or hand-set, can silently omit one (it
# lacked `coverage-gate` in more than one repo). Rather than require the list
# (which forces a declaration, not a correct one), `gates-check` verifies it:
# every make target CI runs must be reachable from `gates`. GATES_PROVISION
# names the CI make-targets that are setup, not gates (install-deps, a build
# step), excluded by name so adding one is deliberate. GATES_CI_FILE is the
# workflow scanned; the check skips where it is absent.
GATES_CI_FILE   ?= .github/workflows/ci.yml
GATES_PROVISION ?= install-deps

# The converse, and it went unchecked for as long as `gates-check` existed: a
# target sitting in GATES_DEPS that NO workflow runs passes without a word, so
# the repo declares a gate, `make gates` runs it locally, and it guards no pull
# request. Not hypothetical -- doppler recorded it twice, and then found
# `test-ubsan` and `test-tsan` had run on no PR ever. UBSan, once wired, found
# four undefined operations on its first run.
#
# GATES_LOCAL_ONLY is the deliberate exception, named the way GATES_PROVISION
# is, so that adding one is a decision that shows up in a diff. Two reasons
# qualify, and they are different questions:
#
#   * the gate CANNOT run on a runner -- hardware, a network the runner lacks.
#     It is still a gate you run before merging, and forcing it out of
#     GATES_DEPS would lose it.
#   * the gate is an AGGREGATE for pre-push convenience whose work already has
#     a home under other names. just-makeit's `docs-check` is the case that
#     taught this: its strict build runs in docs.yml as `make docs` and its
#     `test_docs.py` half runs in ci.yml as `make test`, so every check it
#     performs gates a merge -- only the name does not.
#
# The first was the only reason this variable documented when it landed, which
# would have pushed the second case into either a wrong remedy or a wrong
# exemption. An escape hatch described more narrowly than the cases it must
# take is one that gets used for the wrong reason and then means nothing.
#
# What does NOT qualify: a gate whose work runs nowhere. That is the finding,
# not an exception to it.
GATES_LOCAL_ONLY ?=

# Targets run by a workflow OTHER than GATES_CI_FILE -- a scheduled job, a
# release workflow. Naming one here counts it as run by CI, so the name is
# VERIFIED, not taken on trust: `gates-home-check` fails unless some workflow
# under GATES_WORKFLOW_DIR runs `make <name>` on an uncommented line, read by
# the same extractor (_STD_MAKE_RUNS) that reads GATES_CI_FILE. Before it was,
# a deleted or renamed workflow left its target "covered" by the declaration
# alone -- the reverse-direction gate satisfied by a list again (doppler#1716,
# just-makeit#1768).
#
# A target driven from an `env` expression (`make $${{ env.T }}`) is NOT
# something this variable takes: the scan resolves matrix arms only, and
# an `env` value can come from anywhere a workflow can compute one, so no
# file read verifies it. Spell such a target as a literal `make <t>` or as a
# matrix arm, both of which the scan reads. An unresolved interpolation
# contributes no target, so the gate it drives reads as homeless and
# `gates-home-check` fails naming it -- red, never a silent pass.
GATES_CI_EXTRA ?=
# Where the GATES_CI_EXTRA homes are looked for. Defaults to the directory
# holding GATES_CI_FILE; overridable so the check can be sabotaged on a copy.
GATES_WORKFLOW_DIR ?= $(patsubst %/,%,$(dir $(GATES_CI_FILE)))

$(call _std_require,TEST_CMD,every repo)
$(call _std_require,TEST_FAST_CMD,every repo)
# `clean` needs at least one of the two to be doing anything at all.
ifeq ($(strip $(CLEAN_PATHS)$(CLEAN_CMD)),)
$(error neither CLEAN_PATHS nor CLEAN_CMD is set, so `make clean` is a no-op)
endif

# ── Universal targets ────────────────────────────────────────────────────────

STD_TARGETS += all help setup clean test test-fast lint format install-deps
STD_TARGETS += pre-commit-hook-impl

.DEFAULT_GOAL := all

all: $(ALL_DEPS) ## Default goal

# A test run leaves the working tree as it found it. just-bashit's `make
# test` deleted the package.json both of its bats submodules track, on every
# run, for nine months (just-bashit#111): a cleanup line globbed
# bats-*/*.json. Nothing noticed, because no gate looked at the tree after a
# run. So `test` and `test-fast` compare `git status` before and after.
#
#   - BEFORE AND AFTER, not "must be empty", so a tree with edits in it can
#     still run its tests; only what the RUN changed fails it.
#   - --ignore-submodules=none looks inside submodules, where that damage was.
#   - `-c safe.directory='*'`: a CI container runs as root on a checkout the
#     runner's user owns, and git refuses that repo outright (actions/checkout
#     trusts it only in a config it removes after its own step). The command
#     line is a protected scope, so this is honoured, and git hands it to the
#     submodule processes too. It only lets this read-only `status` run.
#   - The suite runs in a sub-make so the after-diff runs even when the suite
#     FAILS: a red run that also dirtied the tree reports both.
#   - Not a git checkout (an sdist, a tarball): said, and the suite still
#     runs. There is no tree to compare, which is not the same as a clean one.
#   - `+` on the guard line: make runs a line under -n only when it sees
#     $(MAKE) in it, and $(call ...) hides it. Without `+`, `make -n test`
#     printed the guard and never the suite, so a reader of the plan (an
#     adopter's test that the recipe passes the right variables) went blind.
#     Under -n the guard only reads `git status`; the sub-make prints.
#   - Both snapshots keep git's stderr. A warning git prints every time (an
#     unreadable ~/.config/git/ignore under a container's foreign HOME) is
#     then on both sides and cancels; one kept on only the after side failed
#     a run that changed nothing.
#   - The shell compares the two, not `cmp`: on a machine without diffutils
#     (a bare almalinux:8) "command not found" read as "the files differ",
#     and every run that passed was failed (#382).
_STD_TREE_STATUS = git -c safe.directory='*' status --porcelain \
                   --ignore-submodules=none
# $(1): the private target holding the suite. $(2): the public one, to name.
_std_tree_guard = \
	b=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$b"' EXIT; \
	a=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$b" "$$a"' EXIT; \
	if ! $(_STD_TREE_STATUS) >"$$b" 2>&1; then \
	    echo "$(2): not a git checkout, so the tree check is OFF this run"; \
	    $(MAKE) --no-print-directory $(1); exit $$?; \
	fi; \
	rc=0; $(MAKE) --no-print-directory $(1) || rc=$$?; \
	$(_STD_TREE_STATUS) >"$$a" 2>&1; \
	if [ "$$(cat "$$b")" != "$$(cat "$$a")" ]; then \
	    echo "ERROR: make $(2) changed the working tree:"; \
	    awk 'FILENAME == ARGV[1] { b[$$0]; next } { a[$$0] } \
	        !($$0 in b) { print "  after:  " $$0 } \
	        END { for (l in b) if (!(l in a)) print "  before: " l }' \
	        "$$b" "$$a"; \
	    echo "  A test run must leave the tree as it found it. Write"; \
	    echo "  scratch files to a temp dir or an ignored path, and never"; \
	    echo "  delete or rewrite a tracked file."; \
	    rc=1; \
	fi; \
	exit $$rc

test: ## Run the default test suite
	+@$(call _std_tree_guard,.std-test,test)

test-fast: ## Run tests, stopping at the first failure
	+@$(call _std_tree_guard,.std-test-fast,test-fast)

.PHONY: .std-test .std-test-fast
.std-test:
	$(TEST_CMD)
.std-test-fast:
	$(TEST_FAST_CMD)

# `lint` is the gate — CI runs exactly this and nothing else. The three
# consistency gates come first because they are near-free and catch the class
# of rot that review demonstrably does not.
lint: standard-check help-check ghost-check hook-dispatch-check hook-stage-check tracked-paths-check workflow-timeout-check workflow-dispatch-check gates-check gates-home-check .std-lint-hook ## Run the full lint gate (CI runs this)
	$(PRE_COMMIT) run --all-files

# The fixer. Runs the tools sequentially via recursive make rather than as
# prerequisites, because prerequisite order is only guaranteed without -j and
# formatters are order-dependent (a reformat can invalidate a fix).
format: ## Auto-fix formatting with every configured formatter
	@for t in $(FORMAT_TOOLS); do $(MAKE) -s lint-$$t || exit 1; done

# System packages, from bootstrap.toml. A repo that declares none still gets a
# working target — `jrx install-deps` is a no-op there.
#
# INSTALL_DEPS_CMD exists for the repo that OWNS the script this target
# fetches. just-runit runs `bash src/just_runit/install-deps.sh` in CI and
# the published copy from `make install-deps`, so one step had two execution
# homes and the source under development was never the thing exercised
# locally. Overriding the command is the fix; a private copy of this target
# would be the same drift in a different file.
#
# The default is the fetch, so every repo that does not set it is unchanged.
# A canned recipe rather than a one-liner, like RELEASE_WATCH_CMD: joining the
# two commands with `;` would put them in one shell and silence the second,
# changing what every repo sees for no reason.
#
# `jrx` is the runner's name and `jbx` its deprecated one. A box set up before
# the rename has only `jbx`, which runs the same install-deps, so it is used
# as it is rather than replaced.
define _STD_INSTALL_DEPS_CMD
@command -v jrx >/dev/null 2>&1 || command -v jbx >/dev/null 2>&1 \
    || curl -sSL https://just-buildit.github.io/get-jb.sh | bash
PATH="$$HOME/.local/bin:$$PATH"; export PATH; \
    if command -v jrx >/dev/null 2>&1; then jrx install-deps; \
    else jbx install-deps; fi
endef

INSTALL_DEPS_CMD ?= $(_STD_INSTALL_DEPS_CMD)

install-deps: ## Install system build dependencies (bootstrap.toml)
	$(INSTALL_DEPS_CMD)

# Project dependencies plus the git hook. There is deliberately no second
# deps-ish target: `install` was a strict subset of this and has been folded in.
#
# The hooks are written here, not by `pre-commit install`. Git worktrees
# share one hooks directory, and `pre-commit install` bakes an absolute
# interpreter path (INSTALL_PYTHON) into each hook: `make setup` in any
# worktree repointed every checkout's commits at that worktree's venv, and
# removing the worktree left them pointing at nothing (doppler-dsp/doppler
# #3360). These hooks name no interpreter. Each runs from the checkout the
# commit (or push) is made in and asks that checkout's own Makefile how
# pre-commit runs (pre-commit-hook-impl, below), so its bytes are the same
# from every worktree and installing it again changes nothing for anyone else.
#
# One text serves every hook type: it reads its type from its own file name.
# The types are the config's own `default_install_hook_types`, read through
# pre-commit's loader in the interpreter it runs in (PRE_COMMIT_PYTHON, or
# the PATH tool's own, below), so a repo whose pre-push is its gate keeps
# it, and the list exists once.
#
# A checkout on a branch whose standard.mk predates pre-commit-hook-impl has
# no such target (`make -q` exits 2): the hook runs that checkout's own
# .venv/bin/pre-commit instead, and with neither it fails, naming the cause
# and the fix. It never lets a commit through unchecked. `make -q` also
# exits 2 for any other make error (a Makefile that does not parse), and
# then the venv fallback runs too: still checked, by the same pre-commit.
#
# A checkout whose standard.mk predates #257 still runs `pre-commit install`,
# which renames this hook to `<type>.legacy` and installs its own.
# pre-commit then runs the `.legacy` file first, and refuses to start
# inside it, so every commit failed (#269). Run that way, this hook exits
# 0: the hook that displaced it runs the checks next. It takes BOTH the
# `.legacy` name and pre-commit's PRE_COMMIT_RUNNING_LEGACY, so the
# variable alone, inherited from anywhere, can never skip a check. The
# `<type>` beside it must hold the generated header, judged by the
# installer's own rule (_STD_GENERATED_SH_TEXT, one text for both), so an
# author's wrapper that execs the `.legacy` file itself, or only mentions
# the header in a comment, is not taken for pre-commit.
#
# LIMIT: while pre-commit's own hook is the `<type>` hook, this text only
# steps aside. The checks that run are pre-commit's, through the
# interpreter path it baked in, and nothing here can repair that: only a
# `make setup` does. (Running setup from a hook would be a hook rewriting
# itself in the middle of a commit.)
#
# The hook drops what an inherited MAKEFLAGS and its kin could use to skip a
# check -- `-i`, `-n`, `-t`, `-q`, `-W`, `-o`, GNUMAKEFLAGS, MAKEFILES -- and
# keeps the command-line variables (`make PRE_COMMIT=... lint` reaches the
# checks it commits through). `setup` and `lint` run the installer in their own
# recipe, not a sub-make, so `make -f other.mk setup`, a `setup: VAR = x`
# target-specific variable and command-line variables reach it as they do any
# recipe.
#
# `setup` undoes the displacement, and deletes no hook and no backup. A
# generated hook (one whose first lines hold the header this setup or
# pre-commit writes, or an empty file, what a failed write leaves) may still
# hold someone's edits: no header shows it does not. So a generated
# `<type>.legacy`, of any type and whether or not `<type>` exists, is moved
# to `<type>.legacy.replaced.*` (or dropped when an identical copy is
# already kept there, so switching between setup versions piles nothing up),
# and a generated `<type>` that is not already this text is copied to
# `<type>.replaced.*` (an empty one holds nothing to keep). Git and
# pre-commit run neither name. A hook anyone else wrote is copied to
# `<type>.legacy`, where pre-commit runs it first, and that name is NEVER
# overwritten: the copy is made by a link that fails if the name exists, so
# even a second setup that does not take the lock cannot replace an
# author's only saved hook. Setup refuses when a different hook has that
# name. A link is judged by the file it points at, and kept as a link:
# nothing is written through it. An executable author's hook with no `#!`
# line runs under git (it falls back to sh) but not under pre-commit, which
# execs it, so kept as `.legacy` it would block every commit: it is kept as
# `<type>.replaced.*` instead, never run, and the message says so. (Any other
# hook git cannot run was already failing before setup.)
#
# One lock per hooks directory is held for the checks AND the install: two
# setups, in two worktrees or from two terminals, take turns. It is a set of
# numbered files, `.std-setup.lock.<n>`, each a record (the holder's pid and
# start time) linked into place, and a link never replaces a file, so of any
# number of setups that want the next number exactly one gets it and nobody
# sees a half-written record. The highest number holds the lock. A setup
# that was killed leaves a record whose process is gone (or whose pid was
# recycled: the start time differs); the next setup takes the number above
# it, so there is no moment at which it could remove a live holder's lock,
# and a live holder's lock makes the next setup wait, then fail naming it.
# After linking, a setup looks again: if a higher number has appeared since
# its scan, its own is not the top, so it gives it up and retries.
# A setup removes only its own lock record (and only while the file still
# holds its own record: existence is not ownership) and its own scratch
# directory, plus two kinds of leftovers judged by pid liveness: the lock
# records of dead setups below its own number, and the scratch directories
# (`.std-setup.<pid>`) of setups whose pid is not running. Nothing else,
# and never a hook or a backup. LIMIT: an older installer does not take the lock;
# the never-overwritten `.legacy` is what still protects an author's hook
# from it, and a hook rewritten by two such installers at once is theirs.
#
# Every refusal comes before the first change. Each hook is written whole
# in a private scratch directory beside the hooks, the old one is copied, and
# one rename replaces it, so a step that fails (a full disk) leaves the old
# hook working: never an empty hook that checks nothing, nor a moment with
# none. A hooks path git cannot run (core.hooksPath set to /dev/null or a
# file, a directory that cannot be made, a mount that forbids execution) is
# refused before anything is touched.
#
# Git's hook arguments (pre-push's remote name and URL, which may hold a
# space or a `$`) reach hook-impl exactly. The hook passes them, its
# directory and its type through the ENVIRONMENT, each argument
# single-quoted (a `'` as '\'') so the recipe's /bin/sh can `eval` them
# back into "$$@" -- bash's printf %q may write $'...', which dash cannot
# read -- and make never expands or splits the values. stdin (pre-push's
# ref lines) is inherited through the exec.
define _STD_GIT_HOOK_TEXT
#!/usr/bin/env bash
# Installed by `make setup` (standard.mk) for every hook type the config
# declares. Every worktree shares this file, so it names no interpreter:
# it runs the pre-commit of the checkout the commit is made in.
here="$$(cd "$$(dirname "$$0")" && pwd)"
type="$$(basename "$$0")"
case "$$type" in
*.legacy)
    # Displaced by an older `make setup`: the hook that replaced this one
    # runs it first, then runs the checks itself.
    if [ -n "$$PRE_COMMIT_RUNNING_LEGACY" ]; then
        $(_STD_GENERATED_SH_TEXT)
        generated "$$here/$${type%.legacy}" && exit 0
    fi
    echo "$$type: a displaced copy of the git hook; run \`make setup\`" >&2
    exit 1
    ;;
esac
top="$$(git rev-parse --show-toplevel)" || exit 1
cd "$$top" || exit 1
unset MFLAGS GNUMAKEFLAGS MAKEOVERRIDES MAKEFILES
case " $$MAKEFLAGS" in
*" -- "*) MAKEFLAGS=" -- $${MAKEFLAGS#*-- }" ;;
*) unset MAKEFLAGS ;;
esac
make -s --no-print-directory -q pre-commit-hook-impl >/dev/null 2>&1
if [ $$? -ne 2 ]; then
    args=
    for a in "$$@"; do
        args="$$args '$$(printf '%s' "$$a" | sed "s/'/'\\\\''/g")'"
    done
    STD_HOOK_DIR="$$here" STD_HOOK_TYPE="$$type" STD_HOOK_ARGS="$$args" \
        exec make -s --no-print-directory pre-commit-hook-impl
fi
if [ -x "$$top/.venv/bin/pre-commit" ]; then
    exec "$$top/.venv/bin/pre-commit" hook-impl \
        --config=.pre-commit-config.yaml --hook-type="$$type" \
        --hook-dir "$$here" -- "$$@"
fi
echo "$$type: no pre-commit-hook-impl target and no .venv/bin/pre-commit in $$top; run \`make setup\` there" >&2
exit 1
endef

# The interpreter PRE_COMMIT runs in, for reading the config through
# pre-commit's own loader. A repo whose PRE_COMMIT is not DEV_RUN-based sets
# both.
#
# When it cannot import pre_commit, the interpreter is the one the
# pre-commit on PATH runs in (#262). A repo with no Python project is the
# plain case: DEV_RUN's `python` is a bare interpreter, while its
# `pre-commit` resolves off PATH to a uv or pipx tool, which is a venv. That
# fallback is taken only when PRE_COMMIT is that PATH tool (`pre-commit`, or
# `$(DEV_RUN) pre-commit` as the default spells it): any other PRE_COMMIT
# (`uvx pre-commit`, a pinned path) is a different pre-commit from the one
# on PATH, and reading the config through the wrong one can fail its
# `minimum_pre_commit_version`, so setup fails, naming PRE_COMMIT_PYTHON.
#
# The interpreter is read off the entry script the installer wrote: a
# shebang (`#!/abs/python`, `#!/usr/bin/env python3`), split into words as
# the kernel and env split it. When the path is too long for a shebang or
# holds a space, the script starts `#!/bin/sh` and its second line is
# `'''exec' <python> "$0" "$@"`, with <python> single-quoted (uv),
# double-quoted (pip) or bare (pip at a long path; distlib's ScriptMaker
# given a raw path, even one with a space). <python> is what is left once
# the fixed ` "$0" "$@"` and any one pair of quotes are taken off, so it is
# one word, never split, and a space in it never cuts it. The
# interpreter must import pre_commit before it is handed the loader, so a
# shim (`#!/usr/bin/env bash`) or another Python fails, naming the fix,
# rather than running Python as shell. The fallback says it was taken, and
# why, on one line. The loader that reads the config is pre-commit's own;
# nothing here parses YAML.
PRE_COMMIT_PYTHON ?= $(DEV_RUN) python
_STD_HOOK_LOADER = from pre_commit.clientlib import load_config; \
    print(" ".join(load_config(".pre-commit-config.yaml").get( \
    "default_install_hook_types") or ["pre-commit"]))
_std_same = $(and $(findstring $(strip $1),$(strip $2)),$(findstring \
    $(strip $2),$(strip $1)))
_STD_PC_ON_PATH = $(or $(call _std_same,$(PRE_COMMIT),pre-commit),$(call \
    _std_same,$(PRE_COMMIT),$(DEV_RUN) pre-commit))
define _STD_HOOK_TYPES_SH_TEXT
if err=$$($(PRE_COMMIT_PYTHON) -c 'import pre_commit' 2>&1); then
    $(PRE_COMMIT_PYTHON) -c '$(_STD_HOOK_LOADER)'
    exit
fi
why=$$(printf '%s\n' "$$err" | tail -n 1)
fail() {
    echo "setup: $(PRE_COMMIT_PYTHON) cannot import pre_commit ($$why), $$*; set PRE_COMMIT_PYTHON to a Python that does" >&2
    exit 1
}
[ -n "$(_STD_PC_ON_PATH)" ] || fail "and PRE_COMMIT ($(PRE_COMMIT)) is not the pre-commit on PATH, the one whose interpreter setup can read"
pc=$$(command -v pre-commit) || fail "and no pre-commit is on PATH"
{ IFS= read -r l1; IFS= read -r l2; } < "$$pc" || :
case "$$l2" in
"'''exec' "*)
    py=$${l2#"'''exec' "}
    py=$${py%' "$$0" "$$@"'}
    case "$$py" in
    "'"*"'") py=$${py#"'"}; py=$${py%"'"} ;;
    '"'*'"') py=$${py#'"'}; py=$${py%'"'} ;;
    esac
    set -- "$$py" ;;
*)
    case "$$l1" in
    "#!"*) set -- $${l1#"#!"} ;;
    *) fail "and $$pc names no interpreter" ;;
    esac ;;
esac
"$$@" -c 'import pre_commit' >/dev/null 2>&1 || fail "and neither can $$* (the interpreter of $$pc)"
echo "setup: $(PRE_COMMIT_PYTHON) cannot import pre_commit ($$why); reading the hook types with $$* (the interpreter of $$pc)" >&2
exec "$$@" -c '$(_STD_HOOK_LOADER)'
endef
_STD_HOOK_TYPES = sh -c "$$_STD_HOOK_TYPES_SH"

# The header rule, ONE text for both readers: the installer (is this file a
# generated hook, to be moved aside rather than treated as an author's?) and
# the hook's own `.legacy` exit (is the hook beside me pre-commit's, or ours?).
# A generated hook is a file, readable, that is empty (what a failed write
# leaves) or holds one of three header lines among its first three, whole
# (CR dropped, so a CRLF copy counts): pre-commit's `#` comment, pre-commit
# 1.x's docstring, or this setup's own first comment line. A mention of one
# inside another comment is not a header.
define _STD_GENERATED_SH_TEXT
generated() {
    [ -f "$$1" ] && [ -r "$$1" ] || return 1
    [ -s "$$1" ] || return 0
    awk '
        NR > 3 { exit }
        { sub(/\r$$/, "") }
        $$0 == "# File generated by pre-commit: https://pre-commit.com" ||
        $$0 == "\"\"\"File generated by pre-commit: https://pre-commit.com\"\"\"" ||
        index($$0, "# Installed by `make setup` (standard.mk)") == 1 { f = 1 }
        END { exit !f }' < "$$1"
}
endef

# Installs _STD_GIT_HOOK for each type in $$types. POSIX sh; see "`setup`
# undoes the displacement" above for the rules. A relative hooks path
# (core.hooksPath) gets a `./`, so one starting with `-` is no option, and awk
# reads stdin, so one holding `=` is no assignment. `cp -RpP` copies a link
# as a link (BSD cp reads -P only beside -R). The write runs in a subshell,
# so a signal that ends it (SIGXFSZ) still reaches the message.
define _STD_INSTALL_HOOKS_SH_TEXT
fail() { echo "setup: $$*" >&2; exit 1; }
present() { [ -e "$$1" ] || [ -L "$$1" ]; }
$(_STD_GENERATED_SH_TEXT)
same() {
    if [ -L "$$1" ] || [ -L "$$2" ]; then
        [ -L "$$1" ] && [ -L "$$2" ] &&
            [ "$$(readlink "$$1")" = "$$(readlink "$$2")" ]
    else
        cmp -s "$$1" "$$2"
    fi
}
current() {
    [ -f "$$1" ] && [ ! -L "$$1" ] && [ -x "$$1" ] &&
        [ "$$(cat "$$1" 2>/dev/null)" = "$$_STD_GIT_HOOK" ]
}
hook_path() {
    h=$$(git rev-parse --git-path "hooks/$$1") || exit 1
    case $$h in
    /* | [A-Za-z]:*) ;;
    *) h=./$$h ;;
    esac
}
# An executable text file with no `#!` line: git runs it through sh, an
# exec (pre-commit's runner) fails on it. A binary (a NUL byte in its first
# 512) is never judged.
shebangless() {
    [ -f "$$1" ] && [ -x "$$1" ] || return 1
    [ "$$(od -An -tx1 -N2 "$$1" | tr -d ' \n')" = 2321 ] && return 1
    ! od -An -tx1 -v -N512 "$$1" | tr -s ' ' '\n' | grep -qx 00
}
# put SRC DST: DST becomes a copy of SRC by a link, which fails when DST
# exists, so a name is never overwritten (a link is made as a link).
put() {
    if [ -L "$$1" ]; then ln -s "$$(readlink "$$1")" "$$2"; else ln "$$1" "$$2"; fi
}
# aside NAME: the first NAME.replaced.N that is free.
aside() {
    n=1
    while present "$$1.replaced.$$n"; do n=$$((n + 1)); done
    aside=$$1.replaced.$$n
}
# have_copy FILE NAME: is FILE already kept, byte for byte, as a NAME.replaced.*?
have_copy() {
    for r in "$$2".replaced.*; do
        present "$$r" || continue
        same "$$1" "$$r" && return 0
    done
    return 1
}
# alive PID: is that process running?
alive() { kill -0 "$$1" 2>/dev/null || ps -p "$$1" >/dev/null 2>&1; }
# started PID: when it started, so a recycled pid is not taken for the holder.
started() {
    if [ -r "/proc/$$1/stat" ]; then
        sed 's/^.*) //' "/proc/$$1/stat" 2>/dev/null | cut -d' ' -f20
    else
        ps -o lstart= -p "$$1" 2>/dev/null
    fi
}
# live "PID START": a holder that is running, and the same process.
live() {
    lp=$${1%% *}
    case $$1 in *' '*) ls=$${1#* } ;; *) ls= ;; esac
    [ -n "$$lp" ] && alive "$$lp" || return 1
    [ -z "$$ls" ] || [ "$$(started "$$lp")" = "$$ls" ]
}
# The only two removals in this installer, and neither touches a hook or a
# backup: a scratch directory (everything in it is a copy or a temporary this
# setup made, or that a killed setup made; nothing in it is the only copy of
# anything) and the lock, below.
clear_scratch() {
    rm -f "$$1"/* 2>/dev/null
    rmdir "$$1" 2>/dev/null
}
# Never remove a lock you do not own: it goes only while the file still holds
# THIS run's record. Existence is not ownership.
drop_lock() {
    if [ "$$(cat "$$lock" 2>/dev/null)" = "$$rec" ]; then
        rm -f "$$lock"
    fi
}
release() {
    [ -z "$$lockheld" ] || drop_lock
    [ -z "$$tmpd" ] || clear_scratch "$$tmpd"
    return 0
}
owns() { [ "$$(cat "$$lock" 2>/dev/null)" = "$$rec" ]; }
tmpd=
lockheld=
lock=
trap release EXIT
trap 'exit 1' HUP INT TERM

hook_path any
dir=$${h%/*}
mkdir -p "$$dir" 2>/dev/null
# The scratch directory is named by the pid, which no live setup shares; one
# that exists is a killed setup's whose pid came round again. (Not mktemp: it
# must sit in the hooks directory, for the links and the one rename, and
# _STD_TMPDIR makes its directory under $$TMPDIR.)
tmpd=$$dir/.std-setup.$$$$
[ ! -d "$$tmpd" ] || clear_scratch "$$tmpd"
mkdir "$$tmpd" 2>/dev/null || tmpd=
[ -n "$$tmpd" ] ||
    fail "cannot use $$dir as the hooks directory: it cannot be made or written (core.hooksPath?)"
printf '%s\n' "$$$$" > "$$tmpd/pid"
printf '#!/bin/sh\nexit 0\n' > "$$tmpd/probe" && chmod +x "$$tmpd/probe" &&
    "$$tmpd/probe" 2>/dev/null ||
    fail "git cannot run a hook from $$dir (is it on a mount that forbids execution?)"

# The lock: numbered generations, `.std-setup.lock.<n>`. The record (pid and
# start time) is written whole in the scratch directory and LINKED to the
# next number, and a link never replaces a file, so of any number of setups
# that want generation n + 1, exactly one gets it, and nobody ever sees a
# half-written record. The highest number is the holder. A holder that is
# gone (killed, or a recycled pid) is not removed first: the next setup just
# takes the number above it, so there is no step at which a rename could hit
# a live holder's lock. Only the holder removes files, its own, and the dead
# holders' records below it.
lockpfx=$$dir/.std-setup.lock.
rec="$$$$ $$(started $$$$)"
printf '%s\n' "$$rec" > "$$tmpd/rec"
nap=0.1; limit=300
sleep $$nap 2>/dev/null || { nap=1; limit=30; }
# top: the highest generation present (0 when none), in $$top
top() {
    top=0
    for f in "$$lockpfx"*; do
        [ -f "$$f" ] || continue
        n=$${f##*.}
        case $$n in '' | *[!0-9]*) continue ;; esac
        [ "$$n" -le "$$top" ] || top=$$n
    done
}
waited=0
while :; do
    top
    if [ "$$top" -gt 0 ]; then
        cur=$$(cat "$$lockpfx$$top" 2>/dev/null)
        if [ -z "$$cur" ]; then
            # released since it was listed: look again
            waited=$$((waited + 1))
            [ "$$waited" -le "$$limit" ] || fail "cannot read $$lockpfx$$top"
            continue
        fi
        if live "$$cur"; then
            waited=$$((waited + 1))
            [ "$$waited" -le "$$limit" ] ||
                fail "another make setup (pid $${cur%% *}) holds $$lockpfx$$top and is still running; wait for it, then run make setup again"
            sleep $$nap
            continue
        fi
    fi
    gen=$$((top + 1))
    lock=$$lockpfx$$gen
    if ln "$$tmpd/rec" "$$lock" 2>/dev/null; then
        # The scan above can be stale: a higher number may have appeared (and
        # the number below it gone) since. Ours is the lock only if it is
        # still the top; if not, give it up and look again.
        top
        [ "$$top" -eq "$$gen" ] && break
        drop_lock
        waited=$$((waited + 1))
        [ "$$waited" -le "$$limit" ] ||
            fail "cannot take the lock: $$lockpfx$$top is above ours"
        continue
    fi
    [ -e "$$lock" ] || fail "cannot create $$lock (does this filesystem allow hard links?)"
done
lockheld=1
# The dead holders' records below ours: what remains of killed setups.
for f in "$$lockpfx"*; do
    [ -f "$$f" ] && [ "$$f" != "$$lock" ] || continue
    live "$$(cat "$$f" 2>/dev/null)" || rm -f "$$f"
done
# scratch directories of setups that were killed: ours alone to clear
for d in "$$dir"/.std-setup.*; do
    [ -d "$$d" ] && [ "$$d" != "$$tmpd" ] || continue
    p=$$(cat "$$d/pid" 2>/dev/null) || continue
    [ -n "$$p" ] && ! alive "$$p" || continue
    clear_scratch "$$d"
done

for t in $$types; do
    hook_path "$$t"
    for f in "$$h" "$$h.legacy"; do
        [ ! -d "$$f" ] ||
            fail "$$f is a directory; move it, then run make setup again"
        if [ -f "$$f" ] && [ ! -r "$$f" ]; then
            fail "cannot read $$f to tell whose it is; fix its mode or move it, then run make setup again"
        fi
    done
    if present "$$h" && ! generated "$$h"; then
        if present "$$h.legacy" && ! generated "$$h.legacy" &&
            ! same "$$h" "$$h.legacy"; then
            fail "$$h is not a generated hook, and $$h.legacy, where it would be kept, exists; merge or move one, then run make setup again"
        fi
    fi
done
for f in "$$dir"/*.legacy; do
    present "$$f" && generated "$$f" || continue
    owns || fail "$$lock is no longer this setup's; nothing was changed after this point"
    if have_copy "$$f" "$$f"; then
        mv "$$f" "$$tmpd/dup.$${f##*/}" || fail "cannot set $$f aside"
        echo "setup: dropped $$f (a displaced generated hook; an identical copy is already kept)"
    else
        aside "$$f"
        mv "$$f" "$$aside" || fail "cannot move $$f"
        echo "setup: moved $$f (a displaced generated hook) to $$aside"
    fi
done
for t in $$types; do
    hook_path "$$t"
    if ! current "$$h"; then
        owns || fail "$$lock is no longer this setup's; $$h is unchanged"
        new=$$tmpd/new.$$t
        (printf '%s\n' "$$_STD_GIT_HOOK" > "$$new" && chmod +x "$$new") ||
            fail "cannot write the new $$t hook in $$tmpd; $$h is unchanged"
        if present "$$h" && ! generated "$$h"; then
            keep=$$tmpd/keep.$$t
            # no check of its own: a failed copy leaves nothing for `put`
            # below to link, and that fails the run with $$h unchanged
            cp -RpP "$$h" "$$keep"
            if shebangless "$$h"; then
                aside "$$h"
                put "$$keep" "$$aside" ||
                    fail "cannot keep $$h as $$aside; $$h is unchanged"
                echo "setup: kept your $$t hook as $$aside, which does not run: it is executable but has no #! line, which git runs through sh and pre-commit cannot run; add a #! line and move it to $$h.legacy"
            else
                # The link decides, not a look beforehand: it fails when a
                # different `.legacy` is there now (another installer, one
                # that does not take the lock, got there first).
                if ! same "$$h" "$$h.legacy"; then
                    put "$$keep" "$$h.legacy" ||
                        fail "cannot keep $$h as $$h.legacy, which exists now and differs; $$h is unchanged"
                fi
                if [ -x "$$h" ]; then
                    how="it runs first"
                else
                    how="not executable, so it does not run"
                fi
                echo "setup: kept your $$t hook as $$h.legacy ($$how)"
            fi
        elif [ -s "$$h" ] || [ -L "$$h" ]; then
            if have_copy "$$h" "$$h"; then
                echo "setup: the replaced $$t hook is already kept as one of $$h.replaced.* (it does not run)"
            else
                aside "$$h"
                cp -RpP "$$h" "$$tmpd/copy.$$t" && put "$$tmpd/copy.$$t" "$$aside" ||
                    fail "cannot copy $$h to $$aside; $$h is unchanged"
                echo "setup: kept the replaced $$t hook as $$aside (it does not run)"
            fi
        fi
        mv -f "$$new" "$$h" || fail "cannot replace $$h; it is unchanged"
    fi
    echo "setup: $$t hook at $$h (runs each checkout's own)"
done
endef

# These scripts reach the installer's recipe ONLY: a target-specific export. A
# global `export` put the whole hook text (about 1.3 KB) and the types
# script into every recipe's environment, and an adopter's environment
# budget is real -- msys xargs refuses to start when the environment eats
# its argument space (doppler's test_make_env_budget went red at 3815 of
# 3500 bytes on the re-vendor). `=`, not `:=`: each expands when setup
# runs, as the global export of a recursive define did, so a PRE_COMMIT,
# PRE_COMMIT_PYTHON, DEV_RUN or UV the adopter sets AFTER the include is
# the one the scripts read. The texts live under *_TEXT names so the
# exported value is no self-reference.
setup .std-lint-hook: export _STD_GIT_HOOK = $(_STD_GIT_HOOK_TEXT)
setup .std-lint-hook: export _STD_HOOK_TYPES_SH = $(_STD_HOOK_TYPES_SH_TEXT)
setup .std-lint-hook: export _STD_INSTALL_HOOKS_SH = $(_STD_INSTALL_HOOKS_SH_TEXT)

# The installer's one command line. It runs in `setup`'s own recipe and in
# `.std-lint-hook`'s, never in a sub-make: a sub-make loses `-f other.mk` and
# a `setup: VAR = x` target-specific variable, which main's `setup` kept.
_STD_INSTALL_HOOKS_CMD = types=$$($(_STD_HOOK_TYPES)) || exit 1; [ -n "$$types" ] || { echo "setup: no hook types read"; exit 1; }; types="$$types" sh -c "$$_STD_INSTALL_HOOKS_SH"

setup: ## One-time per clone: sync dependencies + install the git hook
	$(SYNC_CMD)
	@$(_STD_INSTALL_HOOKS_CMD)

# `lint` installs the hook in a checkout whose hooks directory has none yet,
# with the same installer. A prerequisite, so it inherits lint's target-
# specific variables and runs before the checks; it never fails the lint.
.PHONY: .std-lint-hook
.std-lint-hook:
	@hook=$$(git rev-parse --git-path hooks/pre-commit 2>/dev/null); \
	 if [ -n "$$hook" ] && [ ! -f "$$hook" ]; then \
	     ( $(_STD_INSTALL_HOOKS_CMD) ) >/dev/null 2>&1 \
	         || echo "note: git hook not installed (continuing with lint)"; \
	 fi

# What the hooks run, in the checkout they run in: that checkout's
# PRE_COMMIT, the one place a repo says how pre-commit runs.
pre-commit-hook-impl: ## (run by the git hooks) this checkout's pre-commit
	@eval "set -- $$STD_HOOK_ARGS"; \
	 $(PRE_COMMIT) hook-impl --config=.pre-commit-config.yaml \
	    --hook-type="$${STD_HOOK_TYPE:-pre-commit}" \
	    --hook-dir "$$STD_HOOK_DIR" -- "$$@"

clean: ## Remove build artifacts
	$(if $(CLEAN_PATHS),rm -rf $(CLEAN_PATHS))
	$(CLEAN_CMD)

# ── lint-<tool> dispatch ─────────────────────────────────────────────────────
# One rule per configured tool. The hook config calls `make -s lint-<tool>`,
# so the hook and `make format` cannot disagree about how a tool runs — which
# is what closes the "same command, different environment" class of drift.
#
# `$$(LINT_$(1))` is expanded when the rule runs, so a `define`d multi-line
# command works as a canned recipe.
define _std_lint_rule
STD_TARGETS += lint-$(1)
lint-$(1):
	$$(LINT_$(1))
endef
$(foreach _t,$(LINT_TOOLS),$(eval $(call _std_lint_rule,$(_t))))

# ── Aggregates ───────────────────────────────────────────────────────────────

STD_TARGETS += test-all gates gates-check gates-home-check

test-all: $(TEST_ALL_DEPS) ## Run every test suite in the repo

# WHAT IT IS FOR: debugging a CI failure, and nothing else. CI runs these
# gates in parallel on every PR; running them first, serially, on one machine
# only repeats that work before CI repeats it again. When CI goes red, read
# the job log; reach for this when the log does not explain the red. It is
# never a pre-push step.
#
# Re-invoked with `-k` rather than declared as prerequisites, so ONE red gate
# does not hide every gate ordered behind it. As a prerequisite list, make stops
# at the first failure and the rest never run -- which reads as an ordinary
# failure while a third of the set was silently skipped. Measured in doppler:
# `glibc-check` cannot pass on a modern dev box BY DESIGN (its own comment says
# so), sits mid-list, and made the six targets behind it structurally
# unreachable. A broken `coverage` hid there for weeks.
#
# `docs-check` already settled this shape one level down -- "every check runs,
# every failure is reported in one pass" -- and this is the same problem one
# level up.
#
# Not a weakening: `-k` still exits non-zero if any gate failed, so the run
# fails and `ALL PASS` cannot print. Recursion is what buys it; a target-
# specific flag cannot, because the running make fixed its keep-going mode at
# startup. Under `-j` the gates still schedule in parallel, which a shell loop
# over the list would have serialised.
gates: ## Reproduce CI's gate set locally -- to debug a CI red, never pre-CI
	@$(MAKE) --no-print-directory -k $(GATES_DEPS)
	@echo ""
	@echo "gates: ALL PASS"

# Makes `gates`' promise true by construction: every `make <target>` CI runs
# must be reachable from `gates`, or this fails naming it. The extractor takes
# `make` only at a command position (start of a run: line or block-scalar body,
# or after ; & |), never `cmake` or a `make X` mentioned in a comment/name:, and
# the first token only so a target invoked with args still counts. The closure
# is walked from `gates` over make's own database, the way ghost-check reads it.
gates-check: ## Verify `gates` runs every make target CI invokes
	@ci="$(GATES_CI_FILE)"; \
	 if [ ! -f "$$ci" ]; then echo "gates-check: no $$ci — skipped"; exit 0; fi; \
	 db=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$db"' EXIT; \
	 $(MAKE) -rpn --no-print-directory .std-db-goal >"$$db" 2>/dev/null; \
	 ci_targets=$$($(_STD_CI_TARGETS)); \
	 if [ -z "$$ci_targets" ]; then \
	     echo "ERROR: gates-check matched no 'make <target>' in $$ci —"; \
	     echo "  the scan found nothing, so it did not run, so it has not passed."; \
	     exit 1; \
	 fi; \
	 : "Seeded from the VARIABLE, not just the prerequisite edge: gates now"; \
	 : "re-invokes its list with -k, so the edge no longer exists and a walk"; \
	 : "of prerequisites alone finds an EMPTY closure -- every CI target then"; \
	 : "reports as uncovered. Reading GATES_DEPS makes the check independent"; \
	 : "of HOW gates invokes them, which is what it was always asserting."; \
	 closure=" $(GATES_DEPS) "; frontier="gates $(GATES_DEPS)"; \
	 while [ -n "$$frontier" ]; do \
	     next=""; \
	     for t in $$frontier; do \
	         for p in $$($(_STD_DB_PREREQS)); do \
	             case "$$closure" in *" $$p "*) ;; \
	                 *) closure="$$closure$$p "; next="$$next $$p";; esac; \
	         done; \
	     done; \
	     frontier="$$next"; \
	 done; \
	 rc=0; \
	 for t in $$ci_targets; do \
	     case " $(GATES_PROVISION) " in *" $$t "*) continue;; esac; \
	     case "$$closure" in *" $$t "*) continue;; esac; \
	     echo "ERROR: CI runs 'make $$t', but 'make gates' does not"; \
	     rc=1; \
	 done; \
	 if [ $$rc -ne 0 ]; then \
	     echo ""; \
	     echo "  'gates' claims to run every merge gate. Add each to GATES_DEPS,"; \
	     echo "  or to GATES_PROVISION if it is setup rather than a gate."; \
	     exit 1; \
	 fi; \
	 echo "gates-check: gates covers all $$(set -- $$ci_targets; echo $$#) CI make-targets"

# The other direction. `gates-check` makes `gates`' promise true; this one makes
# each entry's promise true -- that a target named as a gate actually guards a
# pull request. A GATES_DEPS entry no workflow reaches is a check the repo
# believes it has: `make gates` runs it, every dev sees it pass, and nothing
# blocks on it. doppler carried two like that for their whole lives.
#
# Reachability is not a grep, and that is the whole difficulty. Three of
# doppler's entries have no literal `make <t>` in any workflow and are covered
# anyway, by two different mechanisms:
#
#   * `changelog-check` and `release-notes-size-check` are prerequisites of
#     `lint`, and CI runs `make lint`. Found by walking DOWN from the CI
#     targets, the mirror of the walk `gates-check` does from `gates`.
#   * `test-all` is an aggregate whose four components CI runs separately.
#     Walking down never reaches it -- it is above the CI targets, not below.
#     It is covered because every one of its prerequisites is, and because it
#     has NO RECIPE of its own, so running the parts does all the work running
#     it would. An aggregate WITH a recipe is not covered by its parts, and the
#     make database distinguishes the two ("recipe to execute"), so this does
#     not have to guess.
#
# A grep-only check would report all three on a correct repo, and a check that
# is wrong on the repo that prompted it is one nobody keeps.
gates-home-check: ## Verify every gate in GATES_DEPS runs in some CI job
	@ci="$(GATES_CI_FILE)"; \
	 if [ ! -f "$$ci" ]; then echo "gates-home-check: no $$ci — skipped"; exit 0; fi; \
	 if [ -z "$(strip $(GATES_DEPS))" ]; then \
	     echo "gates-home-check: GATES_DEPS is empty — skipped"; exit 0; fi; \
	 db=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$db"' EXIT; \
	 $(MAKE) -rpn --no-print-directory .std-db-goal >"$$db" 2>/dev/null; \
	 ci_targets=$$($(_STD_CI_TARGETS)); \
	 if [ -z "$$ci_targets" ]; then \
	     echo "ERROR: gates-home-check matched no 'make <target>' in $$ci —"; \
	     echo "  the scan found nothing, so it did not run, so it has not passed."; \
	     exit 1; \
	 fi; \
	 : "Down from every CI target: a gate spliced into one (changelog-check"; \
	 : "under lint) has its home there."; \
	 covered=" "; frontier="$$ci_targets"; \
	 for t in $$ci_targets; do covered="$$covered$$t "; done; \
	 while [ -n "$$frontier" ]; do \
	     next=""; \
	     for t in $$frontier; do \
	         for p in $$($(_STD_DB_PREREQS)); do \
	             case "$$covered" in *" $$p "*) ;; \
	                 *) covered="$$covered$$p "; next="$$next $$p";; esac; \
	         done; \
	     done; \
	     frontier="$$next"; \
	 done; \
	 : "Then upward, to a fixpoint: a recipe-less aggregate whose every"; \
	 : "prerequisite is covered is covered, because running the parts is"; \
	 : "running it. One with a recipe of its own is NOT."; \
	 added=1; \
	 while [ "$$added" = 1 ]; do \
	     added=0; \
	     for t in $(GATES_DEPS); do \
	         case "$$covered" in *" $$t "*) continue;; esac; \
	         line=$$($(_STD_DB_PREREQS) | head -n1); \
	         [ -n "$$line" ] || continue; \
	         $(_STD_RULE_BLOCK) "$$db" | grep -q 'recipe to execute' && continue; \
	         all=1; \
	         for p in $$line; do \
	             case "$$covered" in *" $$p "*) ;; *) all=0;; esac; \
	         done; \
	         if [ "$$all" = 1 ]; then covered="$$covered$$t "; added=1; fi; \
	     done; \
	 done; \
	 : "A GATES_CI_EXTRA name is in ci_targets by declaration, so it is"; \
	 : "held to a real home: some workflow under GATES_WORKFLOW_DIR must run"; \
	 : "it, read by _STD_MAKE_RUNS -- the scan GATES_CI_FILE gets, so the two"; \
	 : "cannot disagree about what a make line is. A subshell, so the loop's"; \
	 : "ci does not clobber the one the rest of this recipe reads."; \
	 rc=0; \
	 if [ -n "$(strip $(GATES_CI_EXTRA))" ]; then \
	     ( xrc=0; \
	       for x in $(GATES_CI_EXTRA); do \
	           home=""; \
	           for ci in "$(GATES_WORKFLOW_DIR)"/*.yml "$(GATES_WORKFLOW_DIR)"/*.yaml; do \
	               [ -f "$$ci" ] || continue; \
	               if $(_STD_MAKE_RUNS) | grep -qxF "$$x"; then home="$$ci"; break; fi; \
	           done; \
	           if [ -z "$$home" ]; then \
	               echo "ERROR: GATES_CI_EXTRA names '$$x', but no workflow in $(GATES_WORKFLOW_DIR) runs 'make $$x'"; \
	               xrc=1; \
	           fi; \
	       done; \
	       if [ $$xrc -ne 0 ]; then \
	           echo ""; \
	           echo "  GATES_CI_EXTRA counts a name as run by CI, so each one must be: an"; \
	           echo "  uncommented 'make <name>' line (or matrix arm) in some workflow."; \
	           echo "  Restore the workflow line, or drop the name from GATES_CI_EXTRA."; \
	           echo ""; \
	       fi; \
	       exit $$xrc ) || rc=1; \
	 fi; \
	 n=0; drc=0; \
	 for t in $(GATES_DEPS); do \
	     case " $(GATES_LOCAL_ONLY) " in *" $$t "*) continue;; esac; \
	     n=$$((n+1)); \
	     case "$$covered" in *" $$t "*) continue;; esac; \
	     echo "ERROR: 'make $$t' is in GATES_DEPS, but no job in $$ci runs it"; \
	     drc=1; \
	 done; \
	 if [ "$$drc" = 1 ]; then \
	     echo ""; \
	     echo "  A gate nothing runs guards nothing. Wire it into $$ci, drop it"; \
	     echo "  from GATES_DEPS, or name it in GATES_LOCAL_ONLY — which takes"; \
	     echo "  a gate that cannot run on a runner AND an aggregate whose work"; \
	     echo "  already runs under other names. See the comment on it."; \
	     rc=1; \
	 fi; \
	 [ $$rc -eq 0 ] || exit 1; \
	 echo "gates-home-check: $$n gate(s) have an execution home in CI"

# ── HAS_C ────────────────────────────────────────────────────────────────────
# `release` is RESERVED for the C build type. The release workflow is `ship`
# and `tag-release`, so the two senses never collide.
ifeq ($(HAS_C),1)
STD_TARGETS += build debug release compile-commands tidy

BUILD_DIR     ?= build
BUILD_TYPE    ?= RelWithDebInfo
CMAKE         ?= cmake
CMAKE_FLAGS   ?=
CLANG_TIDY    ?= clang-tidy

# How the root compile_commands.json is produced: `copy` (default) or
# `symlink`. A symlink CANNOT go stale -- it resolves to whatever the last
# configure wrote, so there is nothing to refresh -- and a relative one carries
# no absolute path, so it survives a worktree or a fresh clone. It is not the
# default only because a symlink is not free everywhere (Windows without
# developer mode). Either way this target is idempotent: a root entry that
# already resolves to the build one is left alone.
COMPILE_DB    ?= copy

# The translation units `tidy` lints, one per line. sed rather than an
# interpreter on purpose: a C-only repo should not need Python or jq installed
# to lint its C, and cmake writes compile_commands.json one "file" key per
# line. Override it if your generator emits something denser.
TIDY_FILES    ?= sed -n 's/.*"file": *"\([^"]*\)".*/\1/p' \
                     compile_commands.json | LC_ALL=C sort -u
PYEXT_CMD     ?=

# The in-place extension build belongs to the OVERLAP of the two flags, not to
# either alone: a C repo with no Python bindings has no extension to build.
ifeq ($(HAS_PYTHON),1)
STD_TARGETS += pyext
$(call _std_require,PYEXT_CMD,HAS_C=1 with HAS_PYTHON=1)
endif

# BUILD_TARGET=<name> builds ONE cmake target instead of the whole tree, for
# the edit-compile-run loop on a single binary. Everything else is unchanged,
# so `make build` is still the full build and still what CI runs.
#
# It exists because the alternative developers actually reach for is a raw
# `cmake --build <dir> --target <name>`, which bypasses this file entirely --
# the configure step, BUILD_TYPE, CMAKE_FLAGS and the compiler launcher all
# come from here, so the hand-run command is a DIFFERENT build wearing the
# same name. A repo with a hook that blocks raw cmake (doppler has one) then
# gets the bypass env-var instead, which is worse: the rule is off for the
# whole command, not just the part that needed it.
#
# Deliberately NOT called TARGET: `make TARGET=<goals>` is already the
# convention for passing goals into a container/runner wrapper, and a name
# that means two things is a name that will be passed to the wrong one.
build: ## Configure and build the native library (BUILD_TARGET=<t> for one)
	$(CMAKE) -S . -B $(BUILD_DIR) -DCMAKE_BUILD_TYPE=$(BUILD_TYPE) \
	    $(CMAKE_FLAGS)
	$(CMAKE) --build $(BUILD_DIR) $(if $(BUILD_TARGET),--target $(BUILD_TARGET))

debug: ## Build the native library with BUILD_TYPE=Debug
	@$(MAKE) build BUILD_TYPE=Debug

release: ## Build the native library clean, with BUILD_TYPE=Release
	@$(MAKE) clean
	@$(MAKE) build BUILD_TYPE=Release

# `test` and `test-fast` execute COMPILED artifacts, so they must not execute
# stale ones. A prerequisite-only line: it adds to the recipes defined in the
# Core section above rather than replacing them, so there is no second recipe
# and no `overriding recipe` warning.
#
# The failure this closes is not the noisy one. Editing a test and re-running
# reported a failure quoting the OLD assertion at the OLD line numbers, which
# is confusing but self-correcting the moment you read it. The one that
# matters is the inverse: edit a source, `make test`, see green, ship -- with
# the suite having never compiled the change, and nothing in the output
# distinguishing that from a real pass. Reported from doppler
# (doppler-dsp/doppler#659), where `make` is the only sanctioned way to run
# the C suite -- a pre-commit hook blocks raw ctest -- so this was the single
# path to a result and it was the one that could be silently stale.
#
# Inside HAS_C because `build` only exists here; a Python-only repo compiles
# nothing and keeps `test` free-standing.
#
# No separate gate: a missing prerequisite reproduces the bug immediately, so
# the dependency IS the check and there is nothing here that can rot.
test test-fast: build

ifeq ($(HAS_PYTHON),1)
pyext: ## Build the Python extension in place
	$(PYEXT_CMD)
endif

# clangd and clang-tidy read compile_commands.json from the PROJECT ROOT, while
# cmake writes it into $(BUILD_DIR) -- hence the copy.
#
# Phony, and re-configuring every time. A file target keyed on
# $(BUILD_DIR)/CMakeCache.txt is the obvious shape and it is wrong: the cache
# does not move when the source list does, so the copy runs once and never
# again, and anything that later touches the root copy pins it as up to date
# forever. That exact rule shipped in just-makeit's generated projects and
# could not re-copy at all (just-buildit/just-makeit#940). There is no
# timestamp here to get wrong; configure is idempotent and costs a second.
compile-commands: ## Refresh compile_commands.json for clangd / clang-tidy
	$(CMAKE) -S . -B $(BUILD_DIR) -DCMAKE_BUILD_TYPE=$(BUILD_TYPE) \
	    -DCMAKE_EXPORT_COMPILE_COMMANDS=ON $(CMAKE_FLAGS)
	@src=$(BUILD_DIR)/compile_commands.json; dst=compile_commands.json; \
	 if [ "$(COMPILE_DB)" = symlink ]; then \
	     ln -sfn "$$src" "$$dst"; \
	     echo "compile-commands: $$dst -> $$src"; \
	 elif [ "$$dst" -ef "$$src" ]; then \
	     : "Already the same file -- a relative symlink into the build tree."; \
	     : "cp refuses that outright ('are the same file') and took the whole"; \
	     : "target, and tidy with it, down in the first HAS_C adopter."; \
	     echo "compile-commands: $$dst already resolves to $$src"; \
	 else \
	     cp "$$src" "$$dst"; \
	 fi

# The file list comes from the compile DATABASE, not a directory walk, so tidy
# sees exactly the translation units cmake compiles -- no more (a generated .c
# that no target references, which would fail to lint for reasons that are not
# about the code) and no less.
#
# A repo with no .clang-tidy gets a clear refusal rather than clang-tidy's own
# default check set, which is not the same thing as "the project's checks".
tidy: compile-commands ## Run clang-tidy over the compile database
	@command -v $(CLANG_TIDY) >/dev/null 2>&1 || \
	    { echo "tidy: $(CLANG_TIDY) not found -- install it first"; exit 1; }
	@[ -f .clang-tidy ] || \
	    { echo "tidy: no .clang-tidy in this repo; refusing to lint against"; \
	      echo "  clang-tidy's defaults, which are not your project's checks."; \
	      exit 1; }
	@$(TIDY_FILES) | xargs $(CLANG_TIDY) -p .
endif

# ── HAS_PYTHON ───────────────────────────────────────────────────────────────
# `wheel`, not `build`: in a repo with C the noun `build` is the native build,
# and one standard target may not mean two things (criterion 9).
ifeq ($(HAS_PYTHON),1)
STD_TARGETS += wheel

WHEEL_CMD       ?= $(UV) build --wheel

wheel: ## Build a wheel into dist/
	$(WHEEL_CMD)
	@echo ""
	@ls -lh dist/*.whl

# `test-python` only where it is NOT already `test`: in a Python-only repo
# (HAS_C off) TEST_CMD == TEST_PYTHON_CMD, so the two run the identical command
# and `make help` advertises both. It earns its place only alongside a C `test`
# (ctest), where it names the distinct Python suite.
ifeq ($(HAS_C),1)
STD_TARGETS += test-python
TEST_PYTHON_CMD ?= $(TEST_CMD)

test-python: ## Run the Python test suite
	$(TEST_PYTHON_CMD)
endif
endif

# ── HAS_RUST ─────────────────────────────────────────────────────────────────
ifeq ($(HAS_RUST),1)
STD_TARGETS += test-rust

TEST_RUST_CMD ?= cargo test

test-rust: ## Run the Rust test suite
	$(TEST_RUST_CMD)
endif

# ── HAS_DOCS ─────────────────────────────────────────────────────────────────
# `docs-check` is the pre-push gate: a strict build (which catches broken
# anchors that the test suite does not) plus whatever invariants the repo
# checks. It exists so `zensical build --strict` has exactly ONE implementation
# — CI calls this target rather than carrying its own copy of the command.
ifeq ($(HAS_DOCS),1)
STD_TARGETS += docs docs-serve docs-check

ZENSICAL        ?= $(DEV_RUN) zensical
DOCS_PREPARE    ?=
DOCS_BUILD_CMD  ?= $(ZENSICAL) build --clean --strict
DOCS_SERVE_CMD  ?= $(ZENSICAL) serve
# The strict build for `docs-check`, as a variable so CI calls this target
# instead of carrying its own copy of the command — the duplication that put
# `zensical build --strict` in three disagreeing places (criterion 5).
#
# Exported, not interpolated into the recipe: a value containing quotes
# would otherwise be re-parsed by the shell and break. make hands it over.
DOCS_CHECK_BUILD_CMD ?= $(ZENSICAL) build --strict
export DOCS_CHECK_BUILD_CMD

# Gates that run around the build, in order, one shell command per line.
# PRE runs before it, POST after — `check_site_links`-shaped checks need a
# built site, cheap script gates want to fail before you pay for a build.
#
# They ACCUMULATE: every command runs, every failure is reported, and the
# target fails at the end if any did. A gate that stops at the first failure
# lets a later red hide behind an earlier one, so you fix one thing, push, and
# discover the next — which is how a docs gate teaches people to stop running
# it locally.
DOCS_CHECK_PRE_CMDS  ?=
DOCS_CHECK_POST_CMDS ?=
export DOCS_CHECK_PRE_CMDS
export DOCS_CHECK_POST_CMDS

# Legacy: a single canned recipe run after everything above. Superseded by
# DOCS_CHECK_POST_CMDS, and kept because it may be a `define` beginning with a
# recipe prefix (`@`), which only works as a recipe line and cannot be folded
# into the accumulator. It runs only if the accumulator passed; migrate to
# POST to get accumulate-don't-abort for it too.
DOCS_CHECK_CMD  ?=

docs: ## Build the docs site
	$(DOCS_PREPARE)
	$(DOCS_BUILD_CMD)

docs-serve: ## Build and serve the docs with live reload
	$(DOCS_PREPARE)
	$(DOCS_SERVE_CMD)

docs-check: ## Pre-push docs gate: strict build + docs invariants
	@echo "Docs gate: strict build (broken anchors) + docs invariants..."
	$(DOCS_PREPARE)
	@tmp=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$tmp"' EXIT; fail=0; \
	 run() { echo "=== $$1 ==="; sh -c "$$1" || fail=1; }; \
	 printf '%s\n' "$$DOCS_CHECK_PRE_CMDS" >"$$tmp"; \
	 while IFS= read -r c; do [ -n "$$c" ] && run "$$c"; done <"$$tmp"; \
	 run "$$DOCS_CHECK_BUILD_CMD"; \
	 printf '%s\n' "$$DOCS_CHECK_POST_CMDS" >"$$tmp"; \
	 while IFS= read -r c; do [ -n "$$c" ] && run "$$c"; done <"$$tmp"; \
	 if [ "$$fail" != 0 ]; then \
	     echo "docs-check: FAILURES above — every gate ran, all reported"; \
	     exit 1; \
	 fi
	$(DOCS_CHECK_CMD)
endif

# ── HAS_DOXYGEN ──────────────────────────────────────────────────────────────
ifeq ($(HAS_DOXYGEN),1)
STD_TARGETS += doxygen doxygen-check

DOXYGEN_CMD       ?= doxygen
DOXYGEN_CHECK_CMD ?=

$(call _std_require,DOXYGEN_CHECK_CMD,HAS_DOXYGEN)

doxygen: ## Build the C API documentation
	$(DOXYGEN_CMD)

doxygen-check: ## Fail on any Doxygen warning
	$(DOXYGEN_CHECK_CMD)
endif

# ── HAS_BENCH ────────────────────────────────────────────────────────────────
ifeq ($(HAS_BENCH),1)
STD_TARGETS += bench bench-save bench-compare

BENCH_CMD         ?=
BENCH_SAVE_CMD    ?=
BENCH_COMPARE_CMD ?=

$(call _std_require,BENCH_CMD,HAS_BENCH)
$(call _std_require,BENCH_SAVE_CMD,HAS_BENCH)
$(call _std_require,BENCH_COMPARE_CMD,HAS_BENCH)

bench: ## Run the benchmarks
	$(BENCH_CMD)

bench-save: ## Save a benchmark baseline
	$(BENCH_SAVE_CMD)

bench-compare: ## Compare against the last saved baseline
	$(BENCH_COMPARE_CMD)
endif

# ── HAS_COVERAGE ─────────────────────────────────────────────────────────────
ifeq ($(HAS_COVERAGE),1)
STD_TARGETS += coverage coverage-gate

COVERAGE_CMD      ?=
COVERAGE_GATE_CMD ?=

$(call _std_require,COVERAGE_CMD,HAS_COVERAGE)
$(call _std_require,COVERAGE_GATE_CMD,HAS_COVERAGE)

coverage: ## Produce a coverage report
	$(COVERAGE_CMD)

# Separate from `coverage` because a report is not a gate. This one fails when
# the threshold is missed, so CI can call exactly that rather than "produce a
# report" and hope someone reads it.
coverage-gate: ## Fail when coverage falls below the threshold
	$(COVERAGE_GATE_CMD)
endif

# ── HAS_PR_WATCH ─────────────────────────────────────────────────────────────
# `make pr-watch PR=<n>` reports what a PR's checks did: landed, genuinely
# failing, or stuck in a way waiting cannot fix. It is NOT the merge gate --
# `gh pr merge --auto` is, server-side -- and it never merges or cancels.
#
# A target here rather than one per repo, for the reason VENDORED_FILES walks
# a list: two repos each wrote `pr-watch` around the same script, one vendored
# it and the other kept a hand copy, and the copy silently missed both the
# REPO derivation and the stuck-queued-run detector
# (just-buildit/just-makeit#1818). The flag vendors the script it runs, so the
# target and its file cannot come apart.
#
# A flag rather than always-on: a repo that already defines its own
# `pr-watch` takes the standard one when it drops its own, not as an
# `overriding recipe` warning on its next re-vendor.
#
# Nothing to configure. REPO derives from the origin remote, and ADVISORY,
# TIMEOUT_MIN, INTERVAL and QUIET are read from the environment, which is
# where make puts a command-line variable: `make pr-watch PR=12
# TIMEOUT_MIN=90` reaches the script. Its header documents each.
#
# PR_WATCH_GATE is the check the watch requires before it calls a PR green:
# by default CI_CHECK_NAME, the gate HAS_RELEASE's ruleset reads, and empty
# (nothing required) where HAS_RELEASE is off. Without it, the four quick
# `CI image` checks a repin push adds settled "green" before the CI run had
# started (#324). Set it empty to watch a repo with no such gate.
ifeq ($(HAS_PR_WATCH),1)
STD_TARGETS    += pr-watch
VENDORED_FILES += scripts/pr-watch.sh
PR_WATCH_GATE  ?= $(CI_CHECK_NAME)

pr-watch: ## PR=<n> — report whether a PR landed or is genuinely failing (never merges)
	@test -n '$(PR)' || { echo "usage: make pr-watch PR=<number>"; exit 2; }
	@GATE='$(PR_WATCH_GATE)' bash scripts/pr-watch.sh '$(PR)'
endif

# ── train ────────────────────────────────────────────────────────────────────
# `make train PRS="12 15"` is THE way to land two or more ready PRs. Under a
# strict ruleset (branches must be up to date) every merge knocks every other
# open PR back to BEHIND, so landing N one at a time costs N full CI runs in
# series. A train cherry-picks their commits, unchanged and in order, onto
# the current base as ONE PR: CI runs once, on the combined tree, which is the
# only tree the base will ever hold. Land it by REBASE merge, so each commit
# keeps its own message and `Closes #N`. A merge queue does not buy this: it
# runs CI once per queued PR.
#
# Fails closed at each step: a PR that is not open, is a draft, targets
# another base or has an unresolved review thread; a head that moved or
# carries a merge commit; a commit authored or committed by a placeholder
# identity (an email domain with no dot, as in `t <t@t>`); a pick that
# conflicts; a pick whose patch-id or message differs from its source;
# TRAIN_GATE failing on the combined tree; and close-keywords-check on the
# train's own title and body. Without PUSH=1 it is a dry run that leaves no
# branch behind. With PUSH=1 it pushes, opens the train PR and closes each
# constituent with a link to it, retrying a close GitHub fails. It cancels
# each closed one's queued and in-progress CI runs, which gate nothing now
# and hold runners (never the train's own; a failed cancel only warns,
# just-buildit.github.io#200). If a close still fails it prints PUBLISHED
# (not REFUSED), what is open and the `gh pr close` that finishes it, and
# the script exits 3 (make shows `Error 3`; `make` itself exits 2); do not
# re-run it. It never merges: `gh pr merge <train> --rebase
# --match-head-commit <sha>` stays the gate. The script's docstring is the
# full contract.
#
# `make train RECUT=<train#>` re-cuts a train that went red: it reads the
# constituents and their heads from that train's table, refuses any head
# that moved unless MOVED names the PR (its new head was reviewed), and
# composes as above. With PUSH=1, once the gate passes, it closes the old
# train, cancelling its active runs, and reopens each constituent,
# restoring a force-pushed branch around the reopen with leases that pin
# exact shas; GitHub refuses to reopen a PR whose branch was force-pushed
# while it was closed. If the restore fails it prints the command that
# puts the branch back and the same re-cut as a dry run; add PUSH=1 once
# its `#n moved:` line ends at the reviewed head.
#
#   PRS           the PR numbers, in the order their commits should land
#   RECUT         instead of PRS: the train PR to re-cut
#   MOVED         with RECUT: constituents whose moved head was reviewed
#   PUSH=1        publish (otherwise a dry run)
#   TRAIN_GATE    what must pass on the combined tree (default: make lint,
#                 after make pyext where the repo has an in-place extension)
#   TRAIN_BASE    the branch the PRs target (default: main)
#   TRAIN_BRANCH  the train's branch (default: train/<n>-<n>...)
#   TRAIN_TITLE   the train PR's title (default: train: #<n>, #<n>)
#
# `make train-retire TRAIN=<n>` retires a MERGED train's constituents'
# branches (just-buildit.github.io#219). GitHub deletes a branch on merge
# only for the PR that merged, and the train closed its constituents
# unmerged; they cannot go when it closes them, since a re-cut reads each
# head from its branch. It reads the train's table (the reader --recut
# uses) and deletes each branch whose remote head is still the recorded
# one, by a push leased to that head; one that moved, is open again, is in
# a fork or has no recorded head is kept and named. A PR with no table is
# a no-op, and a branch already gone is done. The vendored
# .github/workflows/train-retire.yml runs it on every merged PR from this
# repository, so nobody has to remember; dispatch it with `train` to
# retire an older train by hand.
#
# Always on, like close-keywords-check: it needs only Python, git and gh,
# which every repo here already has.
#
# Where `pyext` exists, the gate rebuilds the extension first. The train runs
# in the checkout it switched, whose extension was built from whatever that
# checkout last held, and a lint that imports it (docstring coverage, runtime
# docs) then judges the old code: a PR that changes a header docstring is
# refused on a tree CI passes (doppler#2749). Derived from STD_TARGETS, so it
# follows the same HAS_C + HAS_PYTHON overlap that defines pyext.
TRAIN_GATE   ?= $(if $(filter pyext,$(STD_TARGETS)),make pyext && )make lint
TRAIN_BASE   ?= main
TRAIN_BRANCH ?=
TRAIN_TITLE  ?=
STD_TARGETS    += train train-retire
VENDORED_FILES += scripts/train.py .github/workflows/train-retire.yml

train: ## PRS="<n> <n>..."|RECUT=<n> [PUSH=1] — land ready PRs as ONE PR, so CI runs once (never merges)
	@test -n '$(strip $(PRS)$(RECUT))' || { \
	    echo 'usage: make train PRS="<n> <n> ..." [PUSH=1]'; \
	    echo '       make train RECUT=<train> [MOVED="<n> ..."] [PUSH=1]'; \
	    exit 2; }
	@$(STD_PYTHON) scripts/train.py --base '$(TRAIN_BASE)' \
	    --gate '$(TRAIN_GATE)' \
	    $(if $(strip $(TRAIN_BRANCH)),--branch '$(TRAIN_BRANCH)') \
	    $(if $(strip $(TRAIN_TITLE)),--title '$(TRAIN_TITLE)') \
	    $(if $(strip $(RECUT)),--recut '$(strip $(RECUT))') \
	    $(if $(strip $(MOVED)),--moved '$(strip $(MOVED))') \
	    $(if $(filter 1,$(PUSH)),--push) $(PRS)

train-retire: ## TRAIN=<n> — delete a merged train's constituent branches still at their recorded heads
	@test -n '$(strip $(TRAIN))' || { \
	    echo 'usage: make train-retire TRAIN=<merged train PR>'; exit 2; }
	@$(STD_PYTHON) scripts/train.py --retire '$(strip $(TRAIN))'

# ── HAS_RELEASE ──────────────────────────────────────────────────────────────
# The release workflow, in dependency order: release-branch (bump on a branch)
# -> PR -> merge -> tag-release -> release-watch, with `ship` doing the last
# two in one go. `release` is NOT part of this — it is the C build type.
ifeq ($(HAS_RELEASE),1)
STD_TARGETS += bump-version version-check release-branch tag-release \
               release-watch ship ci-changes ci-tree-tested ci-docs \
               ci-check-name ci-changes-wiring-check release-verify-ci

BUMP_VERSION_CMD  ?=
RELEASE_WATCH_CMD ?=
# Newline-separated `label|command` pairs; each command prints a version
# string. `version-check` requires every probe to agree — and to equal
# VERSION= when one is given. Exported so the recipe's shell can read it.
VERSION_PROBES ?=

# The aggregate check a release commit must not have FAILED, read by
# `tag-release`. Named rather than hard-coded because it is a workflow's job
# name: a repo that calls its aggregator something else gets the check
# skipped, not a spurious refusal.
CI_CHECK_NAME ?= CI passed

export VERSION_PROBES
# What `release-branch` starts from. Another branch lets a release carry
# commits that are not on main yet -- the data measured for it -- in the one
# PR, so CI runs once. It must contain origin/main, and that is checked.
RELEASE_BASE ?= origin/main
# Extra guidance echoed after `release-branch`, repo-specific by nature.
RELEASE_BRANCH_NOTES ?=
# What `release-branch` does about the changelog: tell a human, unless
# HAS_CHANGELOG (below) replaces both with the assembly itself -- and asks,
# before anything is made, whether VERSION is the number the fragments call
# for (`_std_release_version_check`).
_std_release_version_check  =
_std_release_changelog      =
_std_release_changelog_note = @echo "  - edit CHANGELOG.md ([Unreleased] -> [$(VERSION)])"

$(call _std_require,BUMP_VERSION_CMD,HAS_RELEASE)
$(call _std_require,VERSION_PROBES,HAS_RELEASE)
$(call _std_require,RELEASE_WATCH_CMD,HAS_RELEASE)

# Where VERSION may come from, and where it may not.
#
# `VERSION` is one of the most commonly exported names there is -- CI systems,
# build wrappers and half the shell profiles in existence set it -- and make
# imports the environment as make variables. So a bare exported VERSION
# satisfies `ifndef VERSION` below and ARMS a release target that was invoked
# with no argument at all. Measured in doppler:
#
#     $ VERSION=9.9.9 make -n bump-version
#     sed -i 's/^version = "[^"]*"/version = "9.9.9"/' pyproject.toml
#     ...
#
# Every manifest rewritten to a number nobody typed, and `release-branch` would
# branch and bump on it too -- a wrong release, from a variable that may have
# been exported three shells ago for something else entirely.
#
# The fix is NOT to ban the environment, which would cost the perfectly good
# `VERSION=x make bump-version` habit. It is to insist the NAME carry evidence
# of intent, which `VERSION` cannot: nothing distinguishes one typed at the
# front of this command from one exported by a CI runner. So a repo declares
# its own PROJECT and the namespaced spelling is accepted:
#
#     make bump-version VERSION=1.2.3        # command line, always wins
#     JUST_BUILDIT_DOPPLER_VERSION=1.2.3 make bump-version
#     VERSION=1.2.3 make bump-version        # REFUSED, with both of the above
#
# `JUST_BUILDIT_<PROJECT>_VERSION` follows the convention the build backend
# already uses (JUST_BUILDIT_PYTHON, JUST_BUILDIT_OUTPUT_DIR), and PROJECT
# scopes it so one shell can carry versions for several repos at once without
# them colliding -- which is the situation that makes a bare VERSION dangerous
# in the first place.
#
# A repo that does not set PROJECT keeps command-line-only, which is the safe
# default rather than a silent downgrade.
PROJECT     ?=
VERSION_ENV ?= $(if $(PROJECT),JUST_BUILDIT_$(PROJECT)_VERSION)
VERSION_TARGETS ?= bump-version version-check release-branch tag-release \
                   release-watch ship

ifneq ($(origin VERSION),command line)
# The namespaced spelling, read INDIRECTLY: make imports the environment, so
# `$($(VERSION_ENV))` is that variable's value without naming it twice.
_std_version_env := $(if $(VERSION_ENV),$($(VERSION_ENV)))
ifneq ($(_std_version_env),)
override VERSION := $(_std_version_env)
else
ifneq ($(filter environment environment override,$(origin VERSION)),)
ifneq ($(filter $(VERSION_TARGETS),$(MAKECMDGOALS)),)
$(error VERSION=$(VERSION) came from the ENVIRONMENT, where the name carries \
no evidence that you meant it -- a release target invoked with no argument \
would act on it. Use `make <target> VERSION=$(VERSION)`$(if $(VERSION_ENV), \
or export $(VERSION_ENV) instead))
else
# Some other target in a shell that happens to export VERSION. Ignore it
# rather than fail: erroring here would make this guard worse than the bug.
override VERSION :=
endif
endif
endif
endif

bump-version: ## VERSION=x.y.z — write the version into the repo's manifests
ifndef VERSION
	@echo "usage: make bump-version VERSION=<x.y.z>"
	@exit 1
endif
	$(BUMP_VERSION_CMD)
	@echo "Bumped to $(VERSION)"

# Two jobs in one target, because they are the same question: do the manifests
# agree with each other, and (when asked) with the version being released?
# doppler answered only the first and just-makeit only the second under the
# same name, which is exactly the divergence this standard exists to end.
version-check: ## [VERSION=x.y.z] Verify version strings agree
	@printf '%s\n' "$$VERSION_PROBES" | grep -v '^[[:space:]]*$$' \
	 | while IFS='|' read -r label cmd; do \
	     got=$$(eval "$$cmd"); \
	     printf '  %-24s %s\n' "$$label" "$$got"; \
	     if [ -n "$(VERSION)" ] && [ "$$got" != "$(VERSION)" ]; then \
	         echo "ERROR: $$label has $$got, expected $(VERSION)"; exit 1; \
	     fi; \
	     if [ -n "$$first" ] && [ "$$got" != "$$first" ]; then \
	         echo "ERROR: $$label has $$got, but $$firstlabel has $$first"; \
	         exit 1; \
	     fi; \
	     first=$$got; firstlabel=$$label; \
	 done
	@echo "Version OK"

# Is HEAD, against BASE, a version bump and nothing else? A release commit
# changes a version string in a handful of manifests and a lockfile or two,
# and the full CI matrix then re-tests code its parent commit already passed:
# just-makeit measured a bump at 15m13s on main against 2m22s as a PR, for
# identical content, on every release. A workflow's `changes` job runs this
# and gates the matrix on its `src`; `CI passed` treats src=false as green.
#
# The rule is a SUBSTITUTION, not a list of files: every changed path, other
# than prose matching CI_INERT_RE, must equal its BASE copy with the old
# version string replaced by the new one on each line HEAD changed. So a new
# version site needs no declaration, and anything else -- a dependency
# moving in a lockfile, a second edit in a manifest, an added or deleted
# file -- fails the comparison and runs everything. The versions come from
# the first of the repo's own VERSION_PROBES, run in HEAD and in an export
# of BASE.
#
# Only on the lines HEAD changed, because the old version string is not
# only the project's: a dependency locked at the same version is a line a
# release leaves alone, and replacing it everywhere made a pure bump read as
# more (just-buildit.github.io#114). The expected copy is still built from
# BASE alone and compared byte for byte, so a changed line passes only as
# BASE's line with the version replaced. The version is matched as literal
# text, never as a pattern, so 1.2.3 does not match 1x2x3. A single line
# holding both the project's version and a dependency's at the same value
# cannot be split, and runs everything.
#
# A release can also move a version written in a form the probe does not
# print: doppler's package name `libdoppler-dsp0.85_0.85.0_amd64.deb`
# carries the ABI major.minor, which becomes `0.86` with `0.86.0`
# (just-buildit.github.io#239). CI_DERIVED_VERSION_TOKENS names such forms,
# whitespace-separated, each a template of the probed `X.Y.Z` over
# `{major}`, `{minor}` and `{patch}` (`libdoppler-dsp{major}.{minor}`).
# Each template is filled from the old version and from the new one, and a
# changed line is then expected to be BASE's line with the old version AND
# every filled old token replaced by its new counterpart, in one pass
# (leftmost match first, the longest at a tie), so a replacement is never
# itself replaced. Only a token as written is accepted: a bare `0.85` ->
# `0.86` elsewhere, as in `took 0.85 seconds`, still runs everything, and
# so does a changed line where a configured token stayed. Empty by default;
# a repo sets it in its own Makefile, and it reaches the recipe through the
# environment, so braces and quotes arrive untouched.
# Keep each template specific: a bare `{minor}` or `{major}.{minor}` is
# accepted on ANY changed line, source code included, so it widens what a
# bump may change to every such number in the tree.
#
# Each path is read from its `git diff --raw` record -- its old and new
# mode, and the two blobs compared -- never from a list of names: a name
# list has no modes, so a bump plus `chmod +x` on a script compared equal
# and read as a bump alone (just-buildit.github.io#117). Only a regular
# file whose mode did not change can be a bumped manifest. A mode change,
# an added or removed file (mode 000000 on one side), a symlink (its blob
# is a target path, which can read as a bumped line) and a submodule each
# run everything. Submodules are never ignored, since `ignore = all` in
# .gitmodules otherwise hides a moved pointer from the diff entirely.
#
# Fail-safe in every direction: an unreadable BASE, a probe that prints
# nothing, no version change, an empty diff, a temp directory that cannot
# be made (a gate would refuse there, #251) -- each answers src=true. The
# worst this can do wrong is run a matrix that was not needed.
#
# Prints `src=true|false` and appends it to $GITHUB_OUTPUT when set; the
# reason goes to stderr. BASE defaults to HEAD^ (a PR's merge commit, or a
# single pushed commit); a workflow passes the pushed range's `before`.
CI_INERT_RE ?= ^(CHANGELOG\.md|changelog\.d/.+)$$
CI_DERIVED_VERSION_TOKENS ?=
export CI_DERIVED_VERSION_TOKENS

ci-changes: ## [BASE=<rev>] src=false when HEAD is only a version bump over BASE
	@base="$${BASE:-HEAD^}"; \
	 say() { echo "src=$$1"; \
	         if [ -n "$$GITHUB_OUTPUT" ]; then echo "src=$$1" >> "$$GITHUB_OUTPUT"; fi; \
	         echo "ci-changes: $$2" >&2; exit 0; }; \
	 git rev-parse -q --verify "$$base^{commit}" >/dev/null \
	     || say true "base $$base is not in this clone -- cannot prove a bump"; \
	 probe=$$(printf '%s\n' "$$VERSION_PROBES" | grep -v '^[[:space:]]*$$' \
	          | head -n1 | cut -d'|' -f2-); \
	 [ -n "$$probe" ] || say true "no VERSION_PROBES to read a version with"; \
	 new=$$(eval "$$probe" 2>/dev/null); \
	 d=$${TMPDIR:-/tmp}; \
	 tmp=$$($(_STD_TMPDIR_QUIET)) \
	     || say true "cannot create a temp directory in $$d; running everything"; \
	 trap 'rm -rf "$$tmp"' EXIT; \
	 mkdir "$$tmp/base"; \
	 git archive "$$base" | tar -x -C "$$tmp/base"; \
	 old=$$(cd "$$tmp/base" && eval "$$probe" 2>/dev/null); \
	 [ -n "$$old" ] && [ -n "$$new" ] \
	     || say true "could not read the version at $$base or HEAD"; \
	 [ "$$old" != "$$new" ] || say true "version unchanged ($$new)"; \
	 git -c core.quotePath=false diff --raw --no-abbrev --no-renames \
	     --ignore-submodules=none "$$base" HEAD > "$$tmp/raw" \
	     || say true "cannot diff $$base against HEAD"; \
	 [ -s "$$tmp/raw" ] || say true "no changes"; \
	 tab=$$(printf '\t'); n=0; \
	 while IFS="$$tab" read -r meta f; do \
	     if printf '%s\n' "$$f" | grep -Eq '$(CI_INERT_RE)'; then continue; fi; \
	     set -- $$meta; was=$${1#:}; now=$$2; \
	     [ "$$was" = "$$now" ] \
	         || say true "$$f was added, removed or changed mode ($$was -> $$now)"; \
	     case "$$now" in 100644|100755) ;; \
	         *) say true "$$f is a symlink or submodule (mode $$now), not a file";; \
	     esac; \
	     git cat-file blob "$$3" > "$$tmp/was" \
	         && git cat-file blob "$$4" > "$$tmp/got" \
	         || say true "cannot read $$f at $$base or HEAD"; \
	     OLD="$$old" NEW="$$new" EOL=$$(tail -c1 "$$tmp/was" | wc -l) awk ' \
	       function lit(s, a, b,   o, i) { \
	         o = ""; \
	         while ((i = index(s, a)) > 0) { \
	           o = o substr(s, 1, i - 1) b; s = substr(s, i + length(a)); \
	         } \
	         return o s; \
	       } \
	       function fill(t, v,   p) { \
	         split(v, p, "."); \
	         return lit(lit(lit(t, "{major}", p[1]), "{minor}", p[2]), \
	                    "{patch}", p[3]); \
	       } \
	       BEGIN { \
	         np = 1; from[1] = ENVIRON["OLD"]; to[1] = ENVIRON["NEW"]; \
	         nt = split(ENVIRON["CI_DERIVED_VERSION_TOKENS"], tpl); \
	         for (k = 1; k <= nt; k++) { \
	           a = fill(tpl[k], from[1]); b = fill(tpl[k], to[1]); \
	           if (a != "" && a != b) { np++; from[np] = a; to[np] = b; } \
	         } \
	       } \
	       function bump(s,   o, i, k, at, w) { \
	         o = ""; \
	         for (;;) { \
	           at = 0; \
	           for (k = 1; k <= np; k++) { \
	             i = index(s, from[k]); \
	             if (i > 0 && (!at || i < at || (i == at \
	                 && length(from[k]) > length(from[w])))) { at = i; w = k; } \
	           } \
	           if (!at) return o s; \
	           o = o substr(s, 1, at - 1) to[w]; \
	           s = substr(s, at + length(from[w])); \
	         } \
	       } \
	       FILENAME == ARGV[1] { got[FNR] = $$0; next } \
	       { if (FNR > 1) printf "\n"; \
	         printf "%s", (((got[FNR] "") == ($$0 "")) ? $$0 : bump($$0)); } \
	       END { if (ENVIRON["EOL"] + 0) printf "\n" }' \
	       "$$tmp/got" "$$tmp/was" > "$$tmp/want" \
	     && cmp -s "$$tmp/want" "$$tmp/got" \
	         || say true "$$f changes more than the version string"; \
	     n=$$((n + 1)); \
	 done < "$$tmp/raw"; \
	 say false "a version bump alone ($$old -> $$new, $$n manifest(s)); the matrix can skip"

# The other change CI has already tested: a push whose tree is a merged PR's
# head, when that head already contained the tip the push replaced and passed
# $(CI_CHECK_NAME) as a PR. The PR's own run tested exactly this tree, so the
# push run would test it twice. A `changes` job runs this on `push` before
# ci-changes and, on tested=true, answers src=false -- the one skip path
# `CI passed` already knows. A branch rebased onto the tip before it merges
# therefore lands at no CI cost; a stale one gets the full run, which is the
# composition test it owes. All the logic, and why each condition is needed,
# is in the vendored script; it fails safe (tested=false) on any doubt.
#
# Prints `tested=true|false` and appends it to $GITHUB_OUTPUT when set. BEFORE
# is the push event's `before`; the workflow step needs GH_TOKEN for `gh api`.
VENDORED_FILES += scripts/ci-tree-tested.sh

ci-tree-tested: ## BEFORE=<sha> tested=true when HEAD's tree already passed CI as a merged PR
	@CI_CHECK_NAME='$(CI_CHECK_NAME)' bash scripts/ci-tree-tested.sh '$(BEFORE)'

# The third lighter lane: a diff that touches only the docs. `make ci-docs`
# prints docs= (did any changed path match CI_DOCS_RE) and code= (did
# anything else change). A `changes` job gates every job docs cannot break
# on `code`, and its aggregator lets them skip only on an explicit
# code=false. A deletion outside CI_DOCS_DIRS is never docs-only: a docs
# file can be READ by something that is not docs (pyproject's `readme`),
# and editing it cannot break that reader where removing it can. Any doubt
# -- an unreadable BASE, an empty diff -- answers code=true.
#
# CI_DOCS_RE minus CI_DOCS_EXCLUDE_RE is the repo's ONE declaration of what
# its docs are: include-minus-exclude, the C_INCLUDE_RE / C_EXCLUDE_RE shape,
# so no pattern needs a lookahead. A repo whose docs/ holds GENERATED copies
# of something that is not docs (just-makeit's docs/examples/, built from
# example .steps) excludes them, or a change to their source could read as
# docs-only.
CI_DOCS_RE         ?= ^(docs/|mkdocs[^/]*\.yml$$|CHANGELOG\.md$$|changelog\.d/|README\.md$$)
CI_DOCS_EXCLUDE_RE ?=
CI_DOCS_DIRS       ?= docs/ changelog.d/
VENDORED_FILES += scripts/ci-docs.py

ci-docs: ## [BASE=<rev>] docs=/code= for a diff -- code=false when only docs changed
	@$(STD_PYTHON) scripts/ci-docs.py --base '$(or $(BASE),HEAD^)' \
	    --re '$(CI_DOCS_RE)' --exclude '$(CI_DOCS_EXCLUDE_RE)' \
	    --dirs '$(CI_DOCS_DIRS)'

# ── the `changes` workflow, and the gate that it is wired ──────────────────
#
# ci-tree-tested, ci-changes and ci-docs are only answers; a workflow has to
# ask them. .github/workflows/changes.yml is the ONE job that does, vendored
# here so every repo asks the same way (it was born in just-makeit; jm and
# doppler wired copies, while just-bashit and just-buildit vendored the
# script and never asked, re-running the whole matrix on every merge of a
# tree their PR had already passed -- 2026-10-03).
VENDORED_FILES += .github/workflows/changes.yml

# The aggregator's check name for a workflow step, so changes.yml carries no
# second copy of it.
ci-check-name: ## Print CI_CHECK_NAME, the aggregate check's name
	@printf '%s\n' '$(CI_CHECK_NAME)'

# ── ci-changes-wiring-check ─────────────────────────────────────────────────
#
# Vendoring the job is half of it: GATES_CI_FILE must call it and every job
# must listen. Each job in that file is one of:
#
#   - the call itself (`uses: ./.github/workflows/changes.yml`);
#   - gated: it `needs:` that job and its text reads `needs.<id>.outputs`;
#   - the aggregator, the job whose `name:` is CI_CHECK_NAME -- it runs
#     always() and counts a skipped matrix as passed. Its `if:` is exactly
#     always(): a job whose `if:` is false still reports, as a SKIPPED
#     check of the required name, which branch protection counts as
#     passing, and an ABSENT `if:` is one that can be false -- the
#     aggregator `needs:` the matrix, so GitHub ANDs in success() and a
#     failed need skips it. Its `name:` is CI_CHECK_NAME literally, or an
#     expression that yields it on the gate only (`${{ <cond> && 'CI
#     passed' || ... || '<other>' }}`, just-buildit.github.io#241), so a
#     run that is not the gate -- doppler's minimal and skip pushes --
#     reports under another name. scripts/ci-gate-name.py inspects that
#     shape and never evaluates it. The same script decides WHICH job is
#     the aggregator, from every job's name, if: and lines, which this
#     walk hands it; names are compared trimmed and case aside, and a job
#     with no name is named its id. A name whose `${{ ... }}` holes, each
#     matching anything, cannot make CI_CHECK_NAME is cleared; one built
#     from `matrix.<key>[.<field>]` is resolved from the job's literal
#     strategy.matrix (lists, lists of maps, include:); one wholly an
#     expression holding 'CI_CHECK_NAME' is an aggregator expression.
#     Anything else that might be the name -- format(), a fromJSON
#     matrix, another context, a backslash escape in a double-quoted
#     name -- is refused, naming the job, and so are two jobs that can
#     carry it (just-buildit.github.io#243). So is a name this line walk
#     cannot read whole: one continued onto the next line or empty on
#     its own, an id line with an inline value, and any line at a job's
#     key depth that is not a plain id-shaped key, "name"/'name', or a
#     sequence item -- an ALLOW-list, since YAML spells the key `name` in
#     ways no pattern for it sees (`? name`, `"na\x6de"`, `!!str name`,
#     a flow mapping, a `<<:` merge). The walk marks those UNREAD; the
#     script refuses a block scalar, a tag, an anchor, an alias or an
#     unclosed quote by its first character. A job with MORE THAN ONE
#     `name:` line at key depth is UNREAD too: a mapping cannot repeat a
#     key, so all but one are text a multi-line quoted or flow value
#     swallowed (`- "x` / `name: build"`), and the walk cannot tell
#     which. That is enough because the walk is never blind to the real
#     name: YAML's name is always one of the key-depth name lines the walk
#     sees. With exactly one, it is the real name, or it was swallowed and
#     YAML has none -- the job is then named its id, which cannot hold a
#     space, so it cannot be a CI_CHECK_NAME such as 'CI passed';
#   - after the aggregator: it `needs:` it (a mirror trigger, a deploy) AND
#     its `if:` says always(). Without a status function GitHub ANDs in
#     success(), which is false when anything upstream was SKIPPED -- so on
#     exactly the merges this gate exists for, the job never runs. All
#     three repos' mirror triggers were skipped that way on the first
#     skipped merges (2026-10-03), leaving the CDN on its daily cron;
#   - declared always-run, in CI_ALWAYS_RUN_JOBS.
#
# Always-run is a POLICY, so it is the repo's to declare, not the gate's to
# forbid: doppler runs its image pin on every tree, version bumps included,
# on purpose. A job that must also run on a version bump, but not again on a
# push whose tree its PR tested, needs no entry here: it is wired to the call
# and its `if:` reads
#   github.event_name != 'push' || needs.changes.outputs.tested != 'true'
# A declared name that is not a job in GATES_CI_FILE is refused, so the list
# cannot outlive the jobs it excuses. Set it with the reason beside it.
#
# Anything else re-runs on a tree CI already tested, which is the waste this
# exists to stop, and is named. No call, no aggregator, or a file that parses
# no job at all is refused: a gate that matched nothing is indistinguishable
# from one that passed. POSIX awk with learned indentation, like
# workflow-timeout-check; `needs:` is read inline, as a flow list (on its
# line or the next -- just-buildit's aggregator writes it that way), or as a
# block list.
CI_ALWAYS_RUN_JOBS ?=
VENDORED_FILES += scripts/ci-gate-name.py

lint: ci-changes-wiring-check

ci-changes-wiring-check: ## Verify GATES_CI_FILE gates every job on the vendored changes job
	@ci='$(GATES_CI_FILE)'; \
	 if [ ! -f "$$ci" ]; then \
	     echo "ci-changes-wiring-check: no $$ci — nothing to check"; \
	     exit 0; \
	 fi; \
	 out=$$(awk -v always='$(CI_ALWAYS_RUN_JOBS)' ' \
	   function lead(s) { match(s, /^ */); return RLENGTH } \
	   function val(s) { sub(/^[^:]*:[[:space:]]*/, "", s); sub(/[[:space:]]+#.*$$/, "", s); \
	                     gsub(/^["\047]|["\047]$$/, "", s); return s } \
	   function rawval(s,  q, i, c) { sub(/^[^:]*:[[:space:]]*/, "", s); q = substr(s, 1, 1); \
	     if (q == "\"" || q == "\047") { \
	       for (i = 2; i <= length(s); i++) { c = substr(s, i, 1); \
	         if (q == "\"" && c == "\\") { i++; continue } \
	         if (c != q) continue; \
	         if (q == "\047" && substr(s, i + 1, 1) == "\047") { i++; continue } \
	         return substr(s, 1, i) } \
	       return s } \
	     sub(/[[:space:]]+#.*$$/, "", s); return s } \
	   function addneeds(j, s) { gsub(/[][,]/, " ", s); needs[j] = needs[j] " " s " " } \
	   /^[[:space:]]*(#|$$)/ { next } \
	   /^jobs:[[:space:]]*(#.*)?$$/ { injobs = 1; next } \
	   injobs && /^[^[:space:]]/ { injobs = 0; next } \
	   !injobs { next } \
	   { \
	     n = lead($$0); \
	     if (ji < 0 || ji == "") ji = n; \
	     if (n == ji) { \
	       job = $$0; sub(/^ */, "", job); rest = job; sub(/:.*/, "", job); \
	       sub(/^[^:]*:[[:space:]]*/, "", rest); sub(/[[:space:]]*#.*$$/, "", rest); \
	       order[++total] = job; ai = -1; inneeds = 0; nmline = 0; \
	       if (rest != "") unread[job] = "its id line holds an inline value: " rest; \
	       next \
	     } \
	     text[job] = text[job] " " $$0; print "L " job " " $$0; \
	     if (nmline && n > ai) unread[job] = "its name: continues on the next line"; \
	     nmline = 0; \
	     if (ai < 0) ai = n; \
	     if (n == ai) { \
	       inneeds = 0; \
	       if ($$0 !~ /^ *[A-Za-z0-9_-]+[[:space:]]*:([[:space:]]|$$)/ && \
	           $$0 !~ /^ *("name"|\047name\047)[[:space:]]*:([[:space:]]|$$)/ && \
	           $$0 !~ /^ *-([[:space:]]|$$)/ && \
	           !(job in unread)) \
	         { v = $$0; sub(/^ */, "", v); \
	           unread[job] = "a line at its key depth is not a plain key: " v } \
	       if ($$0 ~ /^ *uses:/) uses[job] = val($$0); \
	       else if ($$0 ~ /^ *(name|"name"|\047name\047)[[:space:]]*:([[:space:]]|$$)/) { \
	         if (++nnm[job] > 1) unread[job] = "it has more than one name: line at its key depth"; \
	         rawnm[job] = rawval($$0); nmline = 1; \
	         if (rawnm[job] == "") unread[job] = "its name: is empty on its own line" } \
	       else if ($$0 ~ /^ *if:/) iff[job] = rawval($$0); \
	       else if ($$0 ~ /^ *needs:/) { v = val($$0); if (v == "") inneeds = 1; else addneeds(job, v) } \
	       next \
	     } \
	     if (inneeds) { v = $$0; sub(/^ *(- *)?/, "", v); addneeds(job, v) } \
	   } \
	   END { \
	     print "TOTAL " total + 0; \
	     na = split(always, al, /[[:space:]]+/); \
	     for (i = 1; i <= na; i++) if (al[i] != "") isalways[al[i]] = 1; \
	     for (i = 1; i <= total; i++) seen[order[i]] = 1; \
	     for (k in isalways) if (!(k in seen)) print "STALE " k; \
	     for (i = 1; i <= total; i++) { j = order[i]; \
	       if (uses[j] ~ /^\.\/\.github\/workflows\/changes\.ya?ml$$/) c = j } \
	     if (c == "") { print "NOCALL"; exit } \
	     for (i = 1; i <= total; i++) { j = order[i]; \
	       print "NAME " j " " rawnm[j]; print "IF " j " " iff[j]; \
	       if (j in unread) print "UNREAD " j " " unread[j]; \
	       if (j == c || (j in isalways)) continue; \
	       print "CLS " j " " (index(text[j], "always()") > 0) " " \
	         (index(needs[j], " " c " ") && index(text[j], "needs." c ".outputs")) \
	         " " needs[j] } \
	   } \
	 ' ji=-1 "$$ci"); \
	 total=$$(printf '%s\n' "$$out" | sed -n 's/^TOTAL //p'); \
	 if [ "$${total:-0}" -eq 0 ]; then \
	     echo "ERROR: $$ci exists but no job was parsed under \`jobs:\`."; \
	     echo "  A gate that matched nothing is indistinguishable from one that"; \
	     echo "  passed. Fix the parse, or delete this gate deliberately."; \
	     exit 1; \
	 fi; \
	 if printf '%s\n' "$$out" | grep -q '^NOCALL'; then \
	     echo "ERROR: $$ci has no job calling ./.github/workflows/changes.yml."; \
	     echo "  Every merge then re-runs the matrix on a tree its PR already"; \
	     echo "  passed. Add, and make every job wait on it:"; \
	     echo "    changes:"; \
	     echo "      uses: ./.github/workflows/changes.yml"; \
	     echo "      permissions: { checks: read, contents: read }"; \
	     exit 1; \
	 fi; \
	 agg=$$(printf '%s\n' "$$out" | $(STD_PYTHON) scripts/ci-gate-name.py \
	     --check-name '$(CI_CHECK_NAME)' --file "$$ci") \
	     || { printf '%s\n' "$$agg"; exit 1; }; \
	 agg=$$(printf '%s\n' "$$agg" | sed -n 's/^AGG //p'); \
	 cls=$$(printf '%s\n' "$$out" | awk -v a="$$agg" ' \
	   $$1 == "CLS" && $$2 != a { na = 0; \
	     for (i = 5; i <= NF; i++) if ($$i == a) na = 1; \
	     if (na) { if (!$$3) print "NOALWAYS " $$2 } \
	     else if (!$$4) print "UNGATED " $$2 }'); \
	 stale=$$(printf '%s\n' "$$out" | sed -n 's/^STALE //p'); \
	 if [ -n "$$stale" ]; then \
	     echo "ERROR: CI_ALWAYS_RUN_JOBS names jobs $$ci does not have:"; \
	     printf '%s\n' "$$stale" | sed 's/^/  /'; \
	     echo "  An exemption that outlives its job is granted to whatever next"; \
	     echo "  takes the name. Drop it."; \
	     exit 1; \
	 fi; \
	 noalways=$$(printf '%s\n' "$$cls" | sed -n 's/^NOALWAYS //p'); \
	 if [ -n "$$noalways" ]; then \
	     echo "ERROR: $$ci jobs after '$(CI_CHECK_NAME)' that can never run on a skipped tree:"; \
	     printf '%s\n' "$$noalways" | sed 's/^/  /'; \
	     echo ""; \
	     echo "  With no status function GitHub adds success(), false whenever"; \
	     echo "  anything upstream was skipped -- the already-tested merges. Use"; \
	     echo "    if: always() && needs.<aggregator-job>.result == 'success' && ..."; \
	     exit 1; \
	 fi; \
	 bad=$$(printf '%s\n' "$$cls" | sed -n 's/^UNGATED //p'); \
	 if [ -n "$$bad" ]; then \
	     echo "ERROR: $$ci jobs that ignore the changes job:"; \
	     printf '%s\n' "$$bad" | sed 's/^/  /'; \
	     echo ""; \
	     echo "  Each re-runs on a tree CI already tested. Give it"; \
	     echo "    needs: [changes, ...]"; \
	     echo "    if: needs.changes.outputs.src == 'true'"; \
	     echo "  or make it need the '$(CI_CHECK_NAME)' job if it belongs after CI,"; \
	     echo "  or, if it must run on every tree by policy, name it in"; \
	     echo "  CI_ALWAYS_RUN_JOBS (Makefile) with the reason beside it."; \
	     exit 1; \
	 fi; \
	 ex=$$(echo $(CI_ALWAYS_RUN_JOBS) | wc -w); \
	 echo "ci-changes-wiring-check: $$total job(s) in $$ci, each gated on changes; $$ex declared always-run"

# The explicit origin/main start point matters: a bare `checkout -b` forks from
# whatever HEAD the invoker happens to be on (a feature branch, a stale main),
# silently building the release on the wrong base — the bump then misses
# everything merged since. RELEASE_BASE may name another start point, and is
# held to the same promise: it is refused unless it contains origin/main as
# just fetched. Empty is refused too, since git would read it as HEAD.
#
# The two checks come FIRST, before the branch and the bump: the bump
# rewrites the manifests before the assembly reads the fragments, so a number
# refused there would leave a half-made branch (just-buildit.github.io#125).
release-branch: ## VERSION=x.y.z [RELEASE_BASE=branch] — branch off origin/main and bump
ifndef VERSION
	@echo "usage: make release-branch VERSION=<x.y.z>"
	@exit 1
endif
	git fetch origin main
	@base='$(strip $(RELEASE_BASE))'; \
	 if [ -z "$$base" ]; then \
	     echo "ERROR: RELEASE_BASE is empty, so the release has no start point."; \
	     echo "  Name a branch, or leave it out for origin/main."; \
	     exit 1; \
	 fi; \
	 if ! git rev-parse --quiet --verify "$$base^{commit}" >/dev/null; then \
	     echo "ERROR: RELEASE_BASE=$$base is not a branch or commit here."; \
	     echo "  git fetch origin, or check the name."; \
	     exit 1; \
	 fi; \
	 if ! git merge-base --is-ancestor origin/main "$$base"; then \
	     echo "ERROR: RELEASE_BASE=$$base does not contain origin/main, so the"; \
	     echo "  release would miss what was merged since. Rebase it first:"; \
	     echo "    git rebase origin/main $$base"; \
	     exit 1; \
	 fi
	$(_std_release_version_check)
	git checkout -b chore/release-$(VERSION) $(RELEASE_BASE)
	@$(MAKE) bump-version VERSION=$(VERSION)
	$(_std_release_changelog)
	@echo ""
	@echo "Now:"
	$(_std_release_changelog_note)
	$(RELEASE_BRANCH_NOTES)
	@echo "  - git commit -am 'chore: release v$(VERSION)', push, open a PR"
	@echo "  - merge once green, then: git checkout main && git pull &&"
	@echo "    make ship VERSION=$(VERSION)"

# Tags an already-merged, CI-green main commit and pushes ONLY the tag. main is
# never pushed to directly, so the tag always points at code the required
# checks already passed.
tag-release: ## VERSION=x.y.z — tag merged main and push the tag
ifndef VERSION
	@echo "usage: make tag-release VERSION=<x.y.z>"
	@exit 1
endif
	@test "$$(git rev-parse --abbrev-ref HEAD)" = "main" || \
	    { echo "ERROR: not on main — tags only point at merged main"; exit 1; }
	@git fetch --quiet origin main
	@test "$$(git rev-parse HEAD)" = "$$(git rev-parse origin/main)" || \
	    { echo "ERROR: local main != origin/main — git pull first"; exit 1; }
	@$(MAKE) version-check VERSION=$(VERSION)
# Idempotent, so `ship` can be RE-RUN after its watch is interrupted. The tag
# push is the point of no return -- it starts the release -- but the watch that
# follows runs for tens of minutes, and anything cutting it short (a timeout, a
# dropped connection, Ctrl-C) used to leave `ship` unusable: `git tag` fails on
# an existing tag, so the way back was to know that `release-watch` is a
# separate target. Re-running the command you already ran is the obvious move,
# and it now works.
#
# An existing tag on a DIFFERENT commit is still refused. That is the case
# worth failing on: the artifacts were built from wherever the tag pointed when
# the workflow ran, so moving it makes the tag disagree with what was published.
# Refuse to tag a commit whose CI has already FAILED.
#
# `tag-release` checked everything about the TAG -- on main, in sync with
# origin, versions agreeing, not moving an existing tag -- and nothing about
# the tree it points at. A release tag must not move (see below), so a tag
# pushed onto a known-red commit cannot be walked back: the only way out is
# to burn a version number.
#
# ADVISORY when CI has not concluded, deliberately. Tagging ahead of CI is
# legitimate and is now the normal flow: a bump-only release commit skips the
# matrix and has nothing that can fail, and `release.yml`'s verify job waits
# for the result either way and refuses to publish a tree CI did not certify.
# So the cost of tagging early and being wrong is one pre-publish rerun, not
# a bad publish -- not a reason to block.
#
# FAIL-OPEN on everything else. No `gh`, no auth, no such check, an API that
# does not answer: the check is skipped and the release proceeds. A release
# must not become un-cuttable because a convenience check could not run, and
# the publish-side gate is the one that actually protects users.
# >>> ci-guard (extracted verbatim by ci.yml — keep the markers)
	@if command -v gh >/dev/null 2>&1 && gh auth status >/dev/null 2>&1; then \
	    slug=$$(gh repo view --json nameWithOwner -q .nameWithOwner 2>/dev/null); \
	    if [ -n "$$slug" ]; then \
	        concl=$$(gh api --paginate "repos/$$slug/commits/$$(git rev-parse HEAD)/check-runs" \
	            --jq '[.check_runs[]|select(.name=="$(CI_CHECK_NAME)")][0]|select(.status=="completed")|.conclusion' \
	            2>/dev/null | head -n1); \
	        case "$$concl" in \
	            failure|timed_out|cancelled|action_required) \
	                echo "ERROR: '$(CI_CHECK_NAME)' concluded '$$concl' for HEAD."; \
	                echo "  A release tag must not move, so tagging this commit"; \
	                echo "  spends a version number. Fix main and cut the next one."; \
	                exit 1 ;; \
	            success) ;; \
	            *) echo "tag-release: '$(CI_CHECK_NAME)' has not concluded for HEAD" \
	                    "— tagging ahead of it; the release will wait for it." ;; \
	        esac; \
	    fi; \
	fi
# <<< ci-guard
	@if git rev-parse -q --verify "refs/tags/v$(VERSION)" >/dev/null 2>&1; then \
	    test "$$(git rev-parse "v$(VERSION)^{commit}")" = "$$(git rev-parse HEAD)" || \
	        { echo "ERROR: v$(VERSION) exists and points at another commit."; \
	          echo "  A released tag must not move — its artifacts were built"; \
	          echo "  from where it pointed. Cut the next patch version."; \
	          exit 1; }; \
	    echo "tag-release: v$(VERSION) already tags HEAD — reusing it"; \
	else \
	    git tag -a "v$(VERSION)" -m "Release v$(VERSION)"; \
	fi
	@git push origin "v$(VERSION)"
	@echo "Tagged v$(VERSION) — release workflow starting on GitHub"

# "Did main's CI certify this commit?" -- ONE script answers it for both
# askers: a release workflow's verify job (`release-verify-ci`, before
# anything is published) and `release-watch.sh` when that job failed (is CI
# still running, green, red, or past repair?). Each used to carry its own
# poll, and they disagreed: the watch's read a failed API call as "CI
# finished" and spent the release's one recovery on a CI still queued
# (just-buildit.github.io#226, just-makeit v0.128.0). The waiting rule and
# every verdict: the script's docstring. The check name and the CI
# workflow's file are this file's variables, exported to both askers --
# through the environment, so a RELEASE_WATCH_CMD of any shape (an `@`
# prefix, a `define`) receives them untouched. A plain `export`, not a
# target-specific `export X := $(X)`: that expands where it is read, so a
# repo that sets CI_CHECK_NAME after `include standard.mk` would export the
# default; this exports whatever the variable holds when the recipe runs.
VENDORED_FILES += scripts/verify-ci.py
CI_WORKFLOW ?= $(notdir $(GATES_CI_FILE))
export CI_CHECK_NAME CI_WORKFLOW

# For a release workflow's verify step: REPO, SHA and GH_TOKEN (actions:
# read, checks: read) come from the step's env, and the job's own
# timeout-minutes is the only cap on waiting for a live run.
release-verify-ci: ## REPO= SHA= — wait while main's CI for SHA is alive, then require it green
	@$(STD_PYTHON) scripts/verify-ci.py

# An empty `+=` exports STD_PYTHON to this recipe alone and keeps it
# recursive, so an adopter's setting after the include still wins; `:=`
# would freeze the value the include saw. The trailing space it adds is
# split away by release-watch.sh.
release-watch: export STD_PYTHON +=
release-watch: ## VERSION=x.y.z — watch the release workflow and verify it
ifndef VERSION
	@echo "usage: make release-watch VERSION=<x.y.z>"
	@exit 1
endif
	$(RELEASE_WATCH_CMD)

ship: tag-release release-watch ## VERSION=x.y.z — tag-release then release-watch
endif

# ── HAS_CHANGELOG ────────────────────────────────────────────────────────────
# An entry is a FILE, `changelog.d/<section>/<slug>.md`, promoted into
# CHANGELOG.md once per release. Every open PR used to append to the top of
# `[Unreleased]`, so each merge knocked every other open PR to CONFLICTING:
# O(N^2) hand-resolutions, none about code, each restarting that PR's CI.
# doppler measured it with twelve PRs in flight and built this; just-makeit
# hit it with twenty in a day and adopted it from here rather than growing a
# second copy (just-buildit.github.io#50).
#
# All the logic is ONE vendored script, `scripts/changelog.py`, so the three
# questions below read the file with one parser. It is added to
# VENDORED_FILES here rather than left for the repo to list: turning the flag
# on is then all it takes to fetch it (`make standard-update`) and to hold it
# to canonical (`standard-check`).
#
#   CHANGELOG_CODE_PATHS  REQUIRED. The paths whose change needs an entry
#                         (`src native`); a docs-only branch needs none.
#   CHANGELOG_BASE        what "this branch" is measured against. CI passes
#                         the PR's base SHA and needs `fetch-depth: 0`.
#   CHANGELOG_SECTIONS    the section directories, in published order.
#                         `docs` is in the default because three of the four
#                         adopters already publish a `### Docs`.
ifeq ($(HAS_CHANGELOG),1)
STD_TARGETS += changelog-check changelog-sections-check changelog-assemble \
               changelog-assembled-check changelog-version-check

CHANGELOG_FILE       ?= CHANGELOG.md
CHANGELOG_DIR        ?= changelog.d
CHANGELOG_BASE       ?= origin/main
CHANGELOG_CODE_PATHS ?=
CHANGELOG_SECTIONS   ?= breaking added changed deprecated removed fixed \
                        security docs
CHANGELOG_PYTHON     ?= $(STD_PYTHON)
VENDORED_FILES       += scripts/changelog.py

$(call _std_require,CHANGELOG_CODE_PATHS,HAS_CHANGELOG)

_std_changelog = $(CHANGELOG_PYTHON) scripts/changelog.py \
    --file $(CHANGELOG_FILE) --dir $(CHANGELOG_DIR) \
    --sections "$(strip $(CHANGELOG_SECTIONS))"

# Both branch gates run in `lint`, so the one CI job that runs `make lint`
# enforces them and no workflow has to remember a second name.
lint: changelog-check changelog-sections-check

changelog-check: ## A branch that changes code adds a changelog.d/ fragment
	@$(_std_changelog) check $(CHANGELOG_BASE) $(CHANGELOG_CODE_PATHS)

# A released section is history. The one edit allowed is restoring a section
# to what its v<version> tag shipped, which is how a misplaced entry is taken
# back out. Comparing whole sections rather than diff hunks is what lets the
# release branch rename [Unreleased] with no carve-out for its name.
changelog-sections-check: ## A branch edits no released CHANGELOG section
	@$(_std_changelog) sections $(CHANGELOG_BASE)

# Stages what it did: the fragments are deleted in the worktree but still
# tracked, so the next `make lint` would hand the formatter paths that no
# longer exist and fail on a step that succeeded (doppler, cutting v0.44.0).
changelog-assemble: ## [VERSION=x.y.z] Promote changelog.d/ fragments into CHANGELOG.md
	@$(_std_changelog) assemble $(if $(VERSION),--version $(VERSION) $(_std_changelog_major))
	@git add -A $(CHANGELOG_DIR) $(CHANGELOG_FILE)

# The number a release may take, read from what it releases: a fragment under
# added/ makes the next MINOR, anything else the next PATCH, over the highest
# vX.Y.Z tag; a skipped number is refused. just-makeit proposed the wrong kind
# three times in ten days, each caught by hand, and its tags are immutable
# (just-buildit.github.io#125; the rule and its reasons head the `version`
# section of scripts/changelog.py). `changelog-assemble VERSION=` asks it too,
# before it writes.
#
# It reads RELEASE_BASE, the tree `release-branch` branches from, and every
# tag, fetched here: `git fetch origin main` brings no tags, and a tag missing
# locally would measure the release against an older one.
#
# A MAJOR -- 1.0.0 is one -- is never read from fragments. It is a decision,
# and `MAJOR=1` says so, honoured only on the command line for the reason
# VERSION is (above): a name in the environment carries no evidence of intent.
_std_major_typed     = $(filter command line,$(origin MAJOR))
_std_changelog_major = $(if $(and $(_std_major_typed),$(filter 1,$(MAJOR))),--major)

changelog-version-check: ## VERSION=x.y.z [MAJOR=1] — refuse a number changelog.d/ does not call for
ifndef VERSION
	@echo "usage: make changelog-version-check VERSION=<x.y.z>"
	@exit 1
endif
	@git fetch --quiet --tags origin main
	@$(_std_changelog) version $(VERSION) --rev $(RELEASE_BASE) $(_std_changelog_major)

# Not in `lint`: a feature branch legitimately carries fragments, so it would
# be red on every PR. The one moment the question means anything is the
# irreversible one, so it is a prerequisite of `tag-release` below. doppler,
# before it had this: 62 fragments outstanding would have published 5 entries
# out of 67.
changelog-assembled-check: ## Fail while any changelog.d/ fragment is unassembled
	@$(_std_changelog) assemble --check

ifeq ($(HAS_RELEASE),1)
tag-release: changelog-assembled-check
# `release-branch` promotes the fragments into the new version's section
# itself. Writing an entry is prose and stays prose; renaming a heading is a
# hand step, and hand steps are the ones that rot (doppler#996).
_std_release_version_check = @$(MAKE) --no-print-directory changelog-version-check VERSION=$(VERSION)
_std_release_changelog = @$(MAKE) --no-print-directory changelog-assemble VERSION=$(VERSION)
_std_release_changelog_note = @echo "  - review CHANGELOG.md: changelog.d/ was promoted into [$(VERSION)]"
endif
endif

# ── HAS_EXAMPLES ─────────────────────────────────────────────────────────────
ifeq ($(HAS_EXAMPLES),1)
STD_TARGETS += test-examples

TEST_EXAMPLES_CMD ?=

$(call _std_require,TEST_EXAMPLES_CMD,HAS_EXAMPLES)

test-examples: ## Run the end-to-end example builds
	$(TEST_EXAMPLES_CMD)
endif

# ── CI toolchain image (HAS_CI_IMAGE) ────────────────────────────────────────
# The Linux CI jobs run in one image per base, built from the vendored
# docker/ci.Dockerfile and pinned by digest in CI_IMAGE_PIN, with every input
# it was built from (apt snapshot, base digests, the just-runit installer
# release) pinned beside it -- so a rebuild reproduces it, and the toolchain a
# PR is tested with moves only when a commit says so. The vendored
# .github/workflows/ci-image.yml refreshes the inputs weekly and repins only
# when the package FINGERPRINT or the image's sources moved. Why each pin
# exists: scripts/ci-image.py's docstring.
#
#   CI_IMAGE_REPO          the registry repository, e.g. ghcr.io/<org>/<repo>-ci
#   CI_IMAGE_BASES         base images, one image each. Ubuntu, or a dnf distro
#                          (almalinux, rockylinux, fedora, with a version):
#                          a dnf image is the stock distro plus its groups and
#                          nothing else, from docker/dnf.Dockerfile, for a leg
#                          that stands in for a user's machine. Pin keys are
#                          the tag's digits; a dnf base's carries its distro
#                          (CI_IMAGE_ALMALINUX_8)
#   CI_IMAGE_GROUPS        bootstrap.toml groups the image installs, by default
#   CI_IMAGE_BASE_GROUPS   per base, the groups it installs instead: space-
#                          separated tag=group,group entries (e.g.
#                          ubuntu:26.10=dev,clang-rt,bench). The build and the
#                          base's source hash both read it (ci-image.py
#                          groups_for), so a base's pin moves only with its
#                          own groups
#   CI_IMAGE_SMOKE_TARGET  a make target run INSIDE each new image, on both
#                          arches, before it is pinned; empty runs none
#   CI_IMAGE_BASE_SMOKE    per base, a make target run on the HOST with
#                          IMAGE=<ref> instead: space-separated tag=target
#                          entries. Required for a dnf base, which lacks the
#                          git and checkout tools the default smoke uses
#   CI_IMAGE_LANDING       pr: open a repin PR (the org lets Actions);
#                          branch: push ci/repin-image and stop (it doesn't)
#   CI_IMAGE_CI_WORKFLOW   the workflow a repin dispatches when GITHUB_TOKEN
#                          pushed it: that push's `pull_request` run waits
#                          at action_required (#94). With the repin App's
#                          secrets (CI_IMAGE_APP_CLIENT_ID and
#                          CI_IMAGE_APP_PRIVATE_KEY) the PR's own run is the
#                          gate and nothing is dispatched (#324)
#   CI_IMAGE_USER          the uid ci-shell runs as (the runner's is 1001)
#   CI_IMAGE_BASE_REGISTRY where an official base is fetched from, e.g.
#                          public.ecr.aws/docker/library; empty: Docker Hub,
#                          as named, with no retry (the old behaviour)
#   CI_IMAGE_BASE_MIRROR   where it is fetched from when that registry stays
#                          unreachable (rate limit, quota), e.g.
#                          mirror.gcr.io/library; empty: no fallback
#
# The pin names each base registry-free (`ubuntu:24.04@sha256:...`): a
# digest is the same image on every registry carrying it, so setting or
# changing either registry owes no repin.
#
# The project's own extras -- a tool no package manager has -- go in an
# optional docker/ci-extra.sh, whose --fingerprint lines join the fingerprint.
ifeq ($(HAS_CI_IMAGE),1)
STD_TARGETS += ci-image-config ci-image-check ci-image-owing ci-image-build \
               ci-image-smoke ci-image-base ci-image-migrate ci-image-env ci-shell

CI_IMAGE_REPO         ?=
CI_IMAGE_BASES        ?= ubuntu:24.04
CI_IMAGE_GROUPS       ?= dev
CI_IMAGE_BASE_GROUPS  ?=
CI_IMAGE_SMOKE_TARGET ?=
CI_IMAGE_BASE_SMOKE   ?=
CI_IMAGE_LANDING      ?= pr
CI_IMAGE_CI_WORKFLOW  ?= ci.yml
CI_IMAGE_USER         ?= 1001
CI_IMAGE_BASE_REGISTRY ?=
CI_IMAGE_BASE_MIRROR   ?=
CI_IMAGE_PIN          := .github/ci-images.env
VENDORED_FILES        += scripts/ci-image.py docker/ci.Dockerfile \
                         docker/dnf.Dockerfile \
                         .github/workflows/ci-image.yml
-include $(CI_IMAGE_PIN)

$(call _std_require,CI_IMAGE_REPO,HAS_CI_IMAGE)

# The one environment every ci-image.py call runs in: the image's and the
# packager's. Make's recipes use it through the two names below, and the
# workflow takes the same values from `make ci-image-env`, so the script's
# answers cannot depend on which caller asked. The packager's variables are
# set exactly when HAS_PACKAGER_IMAGE=1, as the script reads them.
_std_ci_env = CI_IMAGE_BASES='$(CI_IMAGE_BASES)' \
    CI_IMAGE_GROUPS='$(CI_IMAGE_GROUPS)' \
    CI_IMAGE_BASE_GROUPS='$(CI_IMAGE_BASE_GROUPS)' \
    CI_IMAGE_BASE_SMOKE='$(CI_IMAGE_BASE_SMOKE)' \
    CI_IMAGE_BASE_REGISTRY='$(CI_IMAGE_BASE_REGISTRY)' \
    CI_IMAGE_BASE_MIRROR='$(CI_IMAGE_BASE_MIRROR)' \
    PACKAGER_IMAGE_ENABLED='$(if $(filter 1,$(HAS_PACKAGER_IMAGE)),1,0)' \
    PACKAGER_GROUPS='$(PACKAGER_GROUPS)' \
    PACKAGER_BASE_AMD64='$(PACKAGER_IMAGE_BASE_AMD64)' \
    PACKAGER_BASE_ARM64='$(PACKAGER_IMAGE_BASE_ARM64)'
_std_ci_image = $(_std_ci_env) $(STD_PYTHON) scripts/ci-image.py

# Offline: the pin is complete, well formed, and built from this tree's
# image sources. So it hangs off `lint` -- a PR that edits the Dockerfile,
# docker/ci-extra.sh or bootstrap.toml cannot merge on the old image.
lint: ci-image-check

ci-image-check: ## Fail unless CI_IMAGE_PIN pins an image built from this tree
	@$(_std_ci_image) check

# What the workflow reads, so the Makefile is the one place these are set.
ci-image-config: ## Print the CI image settings as KEY=VALUE (plumbing)
	@printf '%s\n' 'repo=$(CI_IMAGE_REPO)' 'bases=$(CI_IMAGE_BASES)' \
	    'groups=$(CI_IMAGE_GROUPS)' 'base_groups=$(CI_IMAGE_BASE_GROUPS)' \
	    'smoke=$(CI_IMAGE_SMOKE_TARGET)' \
	    'landing=$(CI_IMAGE_LANDING)' 'ci_workflow=$(CI_IMAGE_CI_WORKFLOW)' \
	    'base_registry=$(CI_IMAGE_BASE_REGISTRY)' \
	    'base_mirror=$(CI_IMAGE_BASE_MIRROR)' \
	    $(if $(filter 1,$(HAS_PACKAGER_IMAGE)),'packager=1' \
	      'packager_repo=$(PACKAGER_IMAGE_REPO)' \
	      'packager_base_amd64=$(PACKAGER_IMAGE_BASE_AMD64)' \
	      'packager_base_arm64=$(PACKAGER_IMAGE_BASE_ARM64)' \
	      'packager_groups=$(PACKAGER_GROUPS)')

# What the workflow rebuilds: the bases that owe, and whether the packager
# owes, as KEY=VALUE lines the workflow appends to its outputs. The workflow
# builds every base when CI_IMAGE_OWING_ALL=1 (a schedule, a dispatch, or a
# refresh); otherwise only what the committed pin says owes.
# The environment as `export` lines: the workflow evals it, so its steps and
# these recipes read the same values.
ci-image-env: ## Print the environment every ci-image.py call runs in (plumbing)
	@$(_std_ci_image) env

ci-image-owing: ## [CI_IMAGE_OWING_ALL=1] Print the bases and packager that owe a rebuild (plumbing)
	@o=$$($(_std_ci_image) owing $(if $(CI_IMAGE_OWING_ALL),--all)) || exit 1; \
	 $(if $(filter 1,$(HAS_PACKAGER_IMAGE)),p=$$($(_std_packager_image) packager-owes $(if $(CI_IMAGE_OWING_ALL),--all)) || exit 1,p=0); \
	 printf 'owing=%s\n' "$$o"; printf 'packager_owes=%s\n' "$$p"

# Builds the FIRST base for this machine's arch from the PINNED inputs, so a
# local image is the pinned one. BASE=<image> picks another listed base.
ci-image-build: ## [BASE=<image>] Build a CI image locally from the pinned inputs
	@base='$(or $(BASE),$(firstword $(CI_IMAGE_BASES)))'; \
	 k=$$($(_std_ci_image) key "$$base"); \
	 eval "$$($(_std_ci_image) inputs | sed 's/^/export /')"; \
	 ref=$$($(_std_ci_image) source "$$(eval echo "\$$CI_BASE_$$k")"); \
	 snap=$$($(_std_ci_image) snapshot "$$base"); \
	 groups=$$($(_std_ci_image) groups "$$base"); \
	 file=$$($(_std_ci_image) dockerfile "$$base"); \
	 docker buildx build --load -f "$$file" \
	   --build-arg BASE="$$ref" --build-arg APT_SNAPSHOT="$$snap" \
	   --build-arg JB_VERSION="$$CI_JB_VERSION" \
	   --build-arg JB_SHA256="$$CI_JB_SHA256" \
	   --build-arg CI_IMAGE_GROUPS="$$groups" \
	   -t "ci-image:$$k" .

# Where the build fetches a pinned base from: the base itself, or under
# CI_IMAGE_BASE_REGISTRY, or CI_IMAGE_BASE_MIRROR when the registry stays
# unreachable. A probe of the manifest under retry, pulling nothing: a buildx
# docker-container build pulls its FROM inside BuildKit, where nothing
# retries it, so the workflow asks here first and builds from the answer.
ci-image-base: ## REF=<pinned base> Print where to fetch a pinned base from
	@test -n '$(REF)' || { echo "usage: make ci-image-base REF=<base@digest>"; exit 1; }
	@$(_std_ci_image) source '$(REF)'

# Move a pin an older ci-image.py wrote -- the one CI_IMAGE_SOURCE_HASH, or
# hashes under its older reading of bootstrap.toml (#330) -- to this one's.
# No rebuild: refused unless each hash still matches this tree's sources
# under the reading that wrote it, which proves the pinned images were
# built from exactly those bytes.
ci-image-migrate: ## Rewrite CI_IMAGE_PIN's hashes for this script, no rebuild
	@$(_std_ci_image) migrate --out '$(CI_IMAGE_PIN)'

# Run INSIDE an image (IMAGE=<ref>), as CI_IMAGE_USER, on this checkout. A
# BASE that CI_IMAGE_BASE_SMOKE names is smoked by its own target instead.
ci-image-smoke: ## IMAGE=<ref> [BASE=<image>] Smoke an image: CI_IMAGE_SMOKE_TARGET inside it, or the base's own target
	@test -n '$(IMAGE)' || { echo "usage: make ci-image-smoke IMAGE=<ref>"; exit 1; }
	@t=; if [ -n '$(BASE)' ]; then t=$$($(_std_ci_image) smoke '$(BASE)') || exit 1; fi; \
	if [ -n "$$t" ]; then exec $(MAKE) "$$t" IMAGE='$(IMAGE)'; fi; \
	docker run --rm --user $(CI_IMAGE_USER) -v "$$PWD":/w -w /w '$(IMAGE)' \
	  bash -c 'cc --version | head -1 && git --version && \
	    $(if $(CI_IMAGE_SMOKE_TARGET),make $(CI_IMAGE_SMOKE_TARGET),true)'

ci-shell: ## [BASE=<image>] A shell in the pinned CI image, this checkout at /w
	@k=$$($(_std_ci_image) key '$(or $(BASE),$(firstword $(CI_IMAGE_BASES)))'); \
	 ref=$$(grep "^CI_IMAGE_$$k=" $(CI_IMAGE_PIN) | cut -d= -f2); \
	 test -n "$$ref" || { echo "no pinned image for key $$k"; exit 1; }; \
	 docker run --rm -it --user $(CI_IMAGE_USER) -v "$$PWD":/w -w /w "$$ref" bash
endif

# ── Packager image (HAS_PACKAGER_IMAGE) ──────────────────────────────────────
# A distro package build needs its tools baked into an image, so that CI never
# reaches a distro mirror for them. This is that image: built from the vendored
# docker/packager.Dockerfile on a manylinux_2_28 base, so the glibc 2.28 floor
# its packages claim holds, and pinned by digest in CI_IMAGE_PIN (CI_PACKAGER_*)
# beside the CI image. The vendored workflow refreshes it with the same weekly
# run, and a PR pulls the pinned digest, so no package manager runs at CI time.
#
# It needs HAS_CI_IMAGE: the two share one pin file and one installer release.
# Off by default: an adopter that never sets the flag keeps every pin, source
# hash and workflow output it had.
#
#   PACKAGER_IMAGE_REPO        the registry repository for the packager image
#   PACKAGER_IMAGE_BASE_AMD64  the manylinux_2_28 base for x86_64, by tag
#   PACKAGER_IMAGE_BASE_ARM64  the manylinux_2_28 base for aarch64, by tag
#   PACKAGER_GROUPS            bootstrap.toml groups the image installs
ifeq ($(HAS_PACKAGER_IMAGE),1)
ifneq ($(HAS_CI_IMAGE),1)
$(error HAS_PACKAGER_IMAGE is on, but HAS_CI_IMAGE is off -- the packager \
    shares the CI image's pin and installer)
endif
STD_TARGETS += packager-image-check packager-image-build packager-image-smoke

PACKAGER_IMAGE_REPO       ?=
PACKAGER_IMAGE_BASE_AMD64 ?= quay.io/pypa/manylinux_2_28_x86_64
PACKAGER_IMAGE_BASE_ARM64 ?= quay.io/pypa/manylinux_2_28_aarch64
PACKAGER_GROUPS           ?= packager
VENDORED_FILES            += docker/packager.Dockerfile
$(call _std_require,PACKAGER_IMAGE_REPO,HAS_PACKAGER_IMAGE)

_std_packager_image = $(_std_ci_image)

# Offline, like ci-image-check: a PR that edits the packager's Dockerfile or
# bootstrap.toml cannot merge on the old packager image.
lint: packager-image-check

packager-image-check: ## Fail unless CI_IMAGE_PIN pins a packager image built from this tree
	@$(_std_packager_image) check

# The build itself, on the daemon (the classic builder): the workflow calls it,
# so the workflow file holds no `docker build` of its own. A build in the
# workflow file is read as a buildx container-driver build wherever that file
# runs setup-buildx-action, and scripts/check_stock_images.py refuses it as new.
# IMAGE is the tag to build; BASE the manylinux_2_28 ref the pin names.
packager-image-build: ## IMAGE=<tag> BASE=<ref> Build the packager image from the pinned inputs
	@test -n '$(IMAGE)' -a -n '$(BASE)' || { echo "usage: make packager-image-build IMAGE=<tag> BASE=<manylinux ref>"; exit 1; }
	docker build -f docker/packager.Dockerfile \
	  --build-arg BASE='$(BASE)' \
	  --build-arg JB_VERSION='$(CI_JB_VERSION)' \
	  --build-arg JB_SHA256='$(CI_JB_SHA256)' \
	  --build-arg PACKAGER_GROUPS='$(PACKAGER_GROUPS)' \
	  -t '$(IMAGE)' .

# Run INSIDE a packager image (IMAGE=<ref>): the tool the package build calls,
# and the glibc floor the packages claim.
packager-image-smoke: ## IMAGE=<ref> Check a packager image: rpmbuild, and the glibc floor
	@test -n '$(IMAGE)' || { echo "usage: make packager-image-smoke IMAGE=<ref>"; exit 1; }
	docker run --rm --user $(CI_IMAGE_USER) -v "$$PWD":/w -w /w '$(IMAGE)' \
	  bash -c 'rpmbuild --version >/dev/null || \
	      { echo "packager: rpmbuild is missing" >&2; exit 1; }; \
	    libc=$$(getconf GNU_LIBC_VERSION); \
	    [ "$$libc" = "glibc 2.28" ] || \
	      { echo "packager: glibc is $$libc, not the manylinux_2_28 floor" >&2; exit 1; }'
endif

# ── Gates ────────────────────────────────────────────────────────────────────
# Three invariants that review has been shown not to catch, each failing rather
# than warning. A gate that cannot run has not passed.

# Two classes of tracked path that nothing else here can see, both found the
# expensive way and neither by CI.
#
# A path a PERSON meant contains letters, digits, dot, dash, underscore and
# slash. A path a SHELL produced by accident carries the punctuation of the
# command that leaked -- a space, a paren, a semicolon, `>`, `+`, a comma. One
# repo carried `fm_stream_sink_close (self->h);,+25p`, a 1500-line stale copy
# of a CLI source, in its root for a week. It compiled nowhere so no build
# broke; it matched no formatter's glob so no linter opened it; and a drift
# gate reads the manifest rather than the tree. The NAME is what makes the
# class findable, so the rule is the character set, exact rather than
# heuristic.
#
# And two paths differing only in CASE are one path on Windows and on macOS's
# default filesystem: a checkout there keeps one of the pair and reports the
# other as a modification nobody made. One repo shipped test_Resampler.py
# beside test_resampler.py for months, found by a Windows checkout rather than
# by anything in CI -- which is the point. Every machine that would notice is
# the machine the author is not using.
#
# Always the WHOLE tree, never the changed files: a collision is a relation
# between two names, and a run handed one of them cannot see the other.
tracked-paths-check: ## Tracked paths are typeable, and none differ only in case
	@bad=$$(git ls-files | grep -vE '^[A-Za-z0-9._/-]+$$' || true); \
	 if [ -n "$$bad" ]; then \
	     echo "tracked-paths-check: FAIL — tracked path(s) outside [A-Za-z0-9._/-]:" >&2; \
	     printf '%s\n' "$$bad" | sed 's/^/  /' >&2; \
	     echo "  A name like this is a shell fragment, not a decision: find the" >&2; \
	     echo "  command that created it, delete the file, and re-run." >&2; \
	     exit 1; \
	 fi; \
	 collide=$$(git ls-files | awk '{ k = tolower($$0); n[k]++; m[k] = m[k] "\n  " $$0 } \
	                                END { for (k in n) if (n[k] > 1) print substr(m[k], 2) }'); \
	 if [ -n "$$collide" ]; then \
	     echo "tracked-paths-check: FAIL — tracked paths that differ only in case:" >&2; \
	     printf '%s\n' "$$collide" >&2; \
	     echo "  Windows and macOS keep one of each group, so the checkout shows" >&2; \
	     echo "  a phantom edit nobody made. Keep one name." >&2; \
	     exit 1; \
	 fi; \
	 echo "tracked-paths-check: $$(git ls-files | grep -c .) tracked path(s), every name typeable, none differ only in case"

STD_TARGETS += standard-check standard-update standard-files help-check ghost-check hook-dispatch-check
STD_TARGETS += hook-stage-check tracked-paths-check workflow-timeout-check \
               workflow-dispatch-check

# A temp file, portably: bare `mktemp` is a GNU extension, and the BSD one
# macOS ships requires a template. The gates parse make's own database, which
# is far too big to hold in a shell variable comfortably.
#
# Every temp file or directory in this file comes from one of these two, used
# as `x=$$($(_STD_TMP)) || exit 1;`. When mktemp fails (TMPDIR names a
# directory that is missing or read-only) the recipe refuses there, saying
# so, before it fetches or compares anything. An empty `$$tmp` used to reach
# `curl -o ""`, and standard-check blamed the network for every vendored file
# ("cannot fetch <url>"), with mktemp's own error buried between the fetch
# errors (just-buildit.github.io#251). The one exception is ci-changes, whose
# contract is fail-safe: it uses _STD_TMPDIR_QUIET, which prints nothing,
# and answers `|| say true` with one line (run everything) -- never a red
# changes job, and no ERROR above a job that carried on.
# tests/test_std_tmp.py holds every site to this form.
_STD_TMP_REFUSE = { \
    echo "ERROR: cannot create a temp file in $${TMPDIR:-/tmp} (TMPDIR)." >&2; \
    echo "  This is the local temp directory, not what the gate checks:" >&2; \
    echo "  nothing was fetched or compared. Point TMPDIR at a writable" >&2; \
    echo "  directory and re-run." >&2; \
    exit 1; }
_STD_TMP = mktemp "$${TMPDIR:-/tmp}/std.XXXXXX" || $(_STD_TMP_REFUSE)
_STD_TMPDIR = mktemp -d "$${TMPDIR:-/tmp}/std.XXXXXX" || $(_STD_TMP_REFUSE)
_STD_TMPDIR_QUIET = mktemp -d "$${TMPDIR:-/tmp}/std.XXXXXX" 2>/dev/null

# The rule for the target named in the calling recipe's `t`, read from the
# files named after the macro, with the name matched as a LITERAL string:
#   _STD_RULE_LINES  the text after `<t>:` on each line that starts with it
#   _STD_RULE_BLOCK  each such line and the lines after it, up to a blank
#                    one: that rule's entry in make's `-p` database
#   _STD_DB_PREREQS  the prerequisites of `t` in the database `$$db`, the
#                    order-only ones (after `|`) dropped
# Every lookup of a target by name goes through these. A name is not a
# pattern: pasted into `sed "s/^$$t:..."`, a prerequisite that is a path
# ended the expression (sed: unknown option to `s'), so it was never walked,
# and a `.` matched any character, so `v1.2-check` also read the rule of a
# `v1x2-check` and gates-check passed a CI target `gates` never ran (#122).
# ENVIRON rather than `awk -v`, which expands backslash escapes in a value.
_STD_RULE_LINES = T="$$t" awk 'index($$0, ENVIRON["T"] ":") == 1 \
	{ print substr($$0, length(ENVIRON["T"]) + 2) }'
_STD_RULE_BLOCK = T="$$t" awk 'index($$0, ENVIRON["T"] ":") == 1 { on = 1 } \
	on { print; if ($$0 == "") on = 0 }'
_STD_DB_PREREQS = $(_STD_RULE_LINES) "$$db" | sed 's/^ *//; s/|.*//'

# The `make <target>` invocations in the workflow file $$ci, one per line,
# unsorted. ONE extractor because `gates-check` and `gates-home-check` are the
# two directions of a single claim, and two copies of a scan is how the
# directions come to disagree about what CI runs -- and the same one again
# verifies each GATES_CI_EXTRA home, run over every workflow in
# GATES_WORKFLOW_DIR, so "what a `make` line is" has exactly one answer.
# Takes `make` only at a command position
# (start of a `run:` line or block-scalar body, or after ; & |), so neither
# `cmake` nor a `make X` inside a comment or a `name:` counts, and the first
# token only, so a target invoked with arguments still does. Reads `ci` from
# the calling recipe's shell.
#
# `\#`, not a bare `#`: in a variable definition make takes `#` as the start
# of a comment and truncates the pipeline mid-regex, which the shell then
# reports as `Unterminated quoted string` -- a syntax error with no syntax
# error in it. Bracketing it as `[#]` does NOT help; make does not know a
# regex from a comment. In a recipe LINE, where this lived before, `#` is
# passed through untouched, which is why the move needed the escape.
# The same applies to a shell `$${var\#pattern}` further down: make sees a
# `#`, not a parameter expansion.
#
# The matrix arm is why this could not stay a plain grep. doppler runs its
# sanitizers as `run: make $${{ matrix.san.target }}`, with `test-asan` /
# `test-ubsan` / `test-tsan` listed in the matrix -- so there is no literal
# `make test-asan` anywhere. A missed CI target is a harmless under-count for
# `gates-check` (it demands less of `gates`); for `gates-home-check` the same
# blind spot is a FALSE FINDING against three targets that do run, on the very
# repo the check was written for. The interpolation names the key that supplies
# it, so the values are resolved rather than guessed at: `matrix.san.target`
# reads `target:` under `san:`, and a flat `matrix.thing` reads the list.
_STD_MAKE_RUNS = { sed -E 's/(^|[[:space:]])\#.*$$//' "$$ci" \
	     | grep -hoE '(^[[:space:]]*(- )?run:[[:space:]]*make|^[[:space:]]*make|[;&|][[:space:]]*make)[[:space:]]+[a-zA-Z_][a-zA-Z0-9_-]*' \
	     | grep -oE 'make[[:space:]]+[a-zA-Z_][a-zA-Z0-9_-]*$$' \
	     | sed -E 's/make[[:space:]]+//'; \
	   for _e in $$(sed -E 's/(^|[[:space:]])\#.*$$//' "$$ci" \
	       | grep -oE 'make[[:space:]]+\$$\{\{[[:space:]]*matrix\.[a-zA-Z0-9_.]+' \
	       | sed -E 's/.*matrix\.//' | LC_ALL=C sort -u); do \
	     _k=$${_e%%.*}; _f=$${_e\#*.}; \
	     if [ "$$_f" = "$$_e" ]; then \
	       sed -n "/^[[:space:]]*$$_k:[[:space:]]*$$/,/^[[:space:]]*[a-zA-Z_-]*:[[:space:]]*$$/p" "$$ci" \
	         | grep -oE '^[[:space:]]*-[[:space:]]*[a-zA-Z_][a-zA-Z0-9_-]*[[:space:]]*$$' \
	         | sed -E 's/[[:space:]]*-[[:space:]]*//;s/[[:space:]]*$$//'; \
	     else \
	       sed -n "/^[[:space:]]*$$_k:[[:space:]]*$$/,/^[[:space:]]*[a-zA-Z_-]*:[[:space:]]*$$/p" "$$ci" \
	         | grep -oE "[{,][[:space:]]*$$_f:[[:space:]]*[a-zA-Z_][a-zA-Z0-9_-]*|^[[:space:]]*$$_f:[[:space:]]*[a-zA-Z_][a-zA-Z0-9_-]*" \
	         | sed -E "s/.*$$_f:[[:space:]]*//"; \
	     fi; \
	   done; \
	 }

# What CI runs, as both gates read it: the scan of GATES_CI_FILE plus the
# GATES_CI_EXTRA names, sorted and unique. The extras are trusted HERE only
# because `gates-home-check` verifies each against a real workflow line.
_STD_CI_TARGETS = { $(_STD_MAKE_RUNS); \
	   for _x in $(GATES_CI_EXTRA); do echo "$$_x"; done; \
	 } | LC_ALL=C sort -u

# The goal the gates hand to their database dump, and the only reason it
# exists. `-p` prints the full database whatever the goal is, but with NO goal
# named the sub-make builds `.DEFAULT_GOAL` — and `-n` still EXECUTES recipe
# lines containing $(MAKE), by the documented recursion rule. In a repo that
# configures `ALL_DEPS` to reach `lint` (which skills://makefile-convention
# prescribes for shell repos: `all: lint test`), the gates then re-enter
# themselves, twice per level, until the machine gives up — measured at ~900
# processes on a bare `make`. Naming an inert goal pins the dump to something
# with no prerequisites, so the default goal is irrelevant.
#
# Dot-prefixed so both gates' scrapes skip it, as they already do for make's
# own special targets, and so it never reaches `help`.
.std-db-goal: ; @:

# Resolve one target's help text, for both `help` and `help-check`. Defined
# once here so the two can never disagree about what counts as documented.
#
# The `## description` on the rule line is the source. The dispatch rules are
# the one exception: they are stamped out by `$(eval)`, so their source text
# reads `lint-$(1):` and no scrape can find them by name — their description
# comes from the macro that generated them.
_STD_DESC = d=$$($(_STD_RULE_LINES) $(MAKEFILE_LIST) \
                | sed -n 's/.*\#\# *//p' | head -1); \
            case "$$t" in \
                lint-*) [ -n "$$d" ] \
                    || d="Run $${t\#lint-} (pre-commit dispatch target)";; \
            esac

# Section for a target, resolved from its name — used only by `help` to
# group the listing. Mirrors the file's own block structure (Core, then one
# section per HAS_* feature, in file order), so a reader who already knows
# the file knows the menu. Anything unmatched (i.e. LOCAL_TARGETS) falls
# into "Local", the correct home for repo-specific targets.
_STD_SECTION = case "$$t" in \
    all|help|setup|pre-commit-hook-impl|clean|test|test-fast|lint|format|\
    install-deps) \
        tsec="Core";; \
    lint-*) tsec="Lint";; \
    test-all|gates|gates-check|gates-home-check) tsec="Aggregates";; \
    build|debug|release|pyext|compile-commands|tidy) tsec="C";; \
    wheel|test-python) tsec="Python";; \
    test-rust) tsec="Rust";; \
    docs|docs-serve|docs-check) tsec="Docs";; \
    doxygen|doxygen-check) tsec="Doxygen";; \
    bench|bench-save|bench-compare) tsec="Bench";; \
    coverage|coverage-gate) tsec="Coverage";; \
    bump-version|version-check|release-branch|tag-release|release-watch \
        |ship|ci-changes|ci-tree-tested|ci-docs|ci-check-name|ci-runner \
        |ci-changes-wiring-check|pr-watch|train|train-retire \
        |release-verify-ci) tsec="Release";; \
    changelog-check|changelog-sections-check|changelog-assemble \
        |changelog-assembled-check|changelog-version-check) tsec="Changelog";; \
    test-examples) tsec="Examples";; \
    ci-image-config|ci-image-env|ci-image-check|ci-image-owing|ci-image-migrate|ci-image-build|ci-image-smoke|ci-image-base|ci-shell) \
        tsec="CI-image";; \
    packager-image-check|packager-image-build|packager-image-smoke) tsec="Packager-image";; \
    standard-check|standard-update|standard-files|help-check|ghost-check|hook-dispatch-check|hook-stage-check|tracked-paths-check|workflow-timeout-check|workflow-dispatch-check|close-keywords-check|self-hosted-check) \
        tsec="Gates";; \
    *) tsec="Local";; \
esac

_STD_SECTION_ORDER = Core Lint Aggregates C Python Rust Docs Doxygen Bench \
                      Coverage Release Changelog Examples CI-image Packager-image Gates Local

# Drift. Fetches canonical EVERY time, with no cache: a cache would mean the
# most likely failure — the fetch failing while the network is fine (CDN
# outage, bad deploy, a 404 after a rename) — silently degrades into "compared
# against something older", and one bad deploy would disable the drift gate
# across every repo at once with nothing going red.
#
# It walks a LIST, not a single file, because standard.mk is not the only thing
# vendored verbatim from canonical. `release-watch.sh` proved the point: two
# repos wired the same filename to the same target and the scripts silently
# forked, one growing a CI-repair path the other never got. Sharing the target
# name while hand-copying the file it runs shares nothing.
#
# One gate rather than two. A second target with its own fetch-and-diff loop
# would be a peer implementation of this one, which is the duplication the list
# exists to end.
# The FIX half of the drift gate. `standard-check` reports drift and its
# message said to run `curl -fsSL <url> -o <file>` by hand -- so the only way
# to act on this gate was outside make, which is the exact shape this file
# exists to stamp out. Measured the day it was written: four repos re-vendored
# by hand-run curl, in a session whose other two commits were about not
# bypassing make.
#
# It shares VENDORED_FILES and the URL derivation with the check rather than
# restating either, so the two cannot disagree about what is vendored or where
# it comes from. It re-runs the check afterwards: a fetch that leaves the tree
# still drifted has not updated anything, and saying so is the point.
# Every path this repo holds verbatim from canonical: standard.mk plus
# VENDORED_FILES, one per line. Plumbing for the adopter bot
# (notify-adopters.yml), which stages exactly these and nothing else a
# checkout happens to hold (just-buildit.github.io#84); the list is read from
# the repo's own make, because its Makefile is the only thing that knows
# what it vendors.
standard-files: ## Print standard.mk and every vendored file (plumbing)
	@printf '%s\n' $(STANDARD_FILE) $(VENDORED_FILES)

# standard-update, in four steps (#305, #308, #310). The notes live here and
# not in the recipe: a native Windows make hands the shell the whole recipe
# as one command line, which is cut at 8191 characters, so every character
# in the recipe counts (tests/test_std_modes.py holds its size).
#
# 1. Fetch every file into a staging dir and read its mode: the content rule
#    from the FETCHED copy, tracked / intent-to-add / unmerged from git, for
#    the real path. A failed fetch or a broken git leaves everything as it
#    was. The mode follows the content even when the bytes already match (a
#    file can have the wrong bit, #289).
# 2. Take git's index.lock exclusively (another git running is a refusal,
#    before any file is touched), copy the index into it, re-read what step 1
#    decided from that copy and refuse if it differs (another git changed the
#    index in between), read each oid and flag from the copy, and edit it.
#    Only the index MODE changes: --cacheinfo keeps the entry's blob, where
#    --chmod would stage the file's new bytes (#295). --cacheinfo drops the
#    entry's flags; ls-files -v shows S skip-worktree, h assume-unchanged, s
#    both (#299), and they are put back. The path git prints is relative to
#    the cwd, so it is made absolute here (--path-format=absolute needs git
#    2.31; the floor is 2.25).
# 3. Replace the files; every step fails the run. A failure here can leave
#    some files replaced under the old index (ordinary drift: the run exits
#    non-zero, the lock is removed, standard-check names what differs).
# 4. Rename the lock over the index and only then report the mode changes.
#    The rename is the commit point: signals are ignored from there, so an
#    update that has succeeded is reported as one, not as 130 or 143.
#    Exit 0 is guaranteed when the signal reaches only the recipe's shell. A
#    terminal Ctrl-C also kills make, which then exits 130; the update is
#    complete either way.
#
# dash skips an EXIT trap on a fatal signal, so each signal exits by hand. The
# cleanup ignores signals first (a second one during it would make dash
# abandon it, and removes the lock before the slower stage. lock_owned is not
# cleared after the lock goes: the cleanup runs once, from the EXIT trap only,
# with signals ignored. Right after the final rename succeeds the EXIT trap is
# disarmed and signals stay ignored (`trap '' ...`, not `trap - ...`, which
# would restore the defaults): whatever fails after the rename, even a `cat`
# under a shell run with -e, cannot reach the cleanup and remove a lock some
# other git took right after ours was renamed away. Creating the lock and
# owning it is one step, with signals ignored, so no empty lock is left
# unowned.
#
# A pass that replaced standard.mk re-runs in a FRESH make, which re-parses
# it: the list was parsed from the OLD one, so a canonical that adds a
# vendored file needed two passes and the adopter bot runs one
# (just-buildit.github.io#76). The second pass finds standard.mk unchanged,
# so it cannot loop.
# standard-check fails on an EDIT, never on being behind. It used to fail on
# any difference from the published copy, so every merge to canonical turned
# every adopter's lint red at that moment, through no change of theirs; #328
# did it to doppler between its release bump and its tag. Now a difference
# is looked up in canonical's history (_std_behind): when the WHOLE vendored
# set is exactly what canonical held at one commit, the run passes and says
# which commit, and the re-vendor PR is what brings the repo up to date. One
# commit for the whole set, not any old version of each file: a mix of two
# versions was never published together, so nothing ever tested it.
#
# A file canonical has since removed or renamed can no longer be fetched, so
# a failed fetch is looked up the same way.
#
# Fails closed: an edit, a mix, a file canonical never held, or a history
# that cannot be read is the old error. The history is fetched only when
# something differs, without file contents (--filter=blob:none): the compare
# is of blob ids, at the commits that touched a vendored path. A pre-commit
# hook runs with GIT_DIR and GIT_INDEX_FILE set, which would point the lookup
# at the adopter's own repository, so it unsets them, in a subshell of its
# own. GIT_TERMINAL_PROMPT=0 makes a private or misspelled STANDARD_REPO fail
# instead of waiting for a username nobody sees asked for. dash skips an EXIT
# trap on a fatal signal, so each signal exits by hand, there and here.
#
# _std_behind sets `at` to the newest matching commit, as `<sha> <date>`,
# or to nothing.
_std_signals = trap 'exit 129' HUP; trap 'exit 130' INT; \
    trap 'exit 143' TERM
_std_behind = at=$$( \
    unset $$(git rev-parse --local-env-vars); \
    h=$$($(_STD_TMPDIR)) || exit 1; trap 'rm -rf "$$h"' EXIT; \
    $(_std_signals); \
    GIT_TERMINAL_PROMPT=0 git clone -q --bare --filter=blob:none \
        "$(STANDARD_REPO)" "$$h/c" 2>/dev/null </dev/null || exit 0; \
    set --; ps=; \
    for f in $$_STD_FILES; do \
        $(_std_vendor_src); p="$${u\#"$(VENDOR_BASE_URL)"}"; \
        b=$$(git -C "$$h/c" hash-object --stdin < "$$f") || exit 0; \
        set -- "$$@" "$$b:$$p"; ps="$$ps $$p"; \
    done; \
    for c in $$(git -C "$$h/c" rev-list HEAD -- $$ps); do \
        for e in "$$@"; do \
            [ "$$(git -C "$$h/c" rev-parse -q --verify "$$c:$${e\#*:}")" \
                = "$${e%%:*}" ] || continue 2; \
        done; \
        git -C "$$h/c" show -s --date=short --format='%h %cd' "$$c"; \
        break; \
    done)

# The vendored list reaches both recipes through the environment, not
# inline: a repo with many vendored files would otherwise push them past the
# Windows command-line limit above (the list is also not repeated per loop).
standard-update standard-check: export _STD_FILES = $(STANDARD_FILE) $(VENDORED_FILES)

standard-update: ## Re-fetch every vendored file from canonical
	@if [ -z "$(STANDARD_URL)" ]; then \
	    echo "standard-update: STANDARD_URL is empty — nothing is vendored"; \
	    echo "  in this repo, so there is nothing to update."; \
	    exit 0; \
	fi; \
	std_changed=0; \
	stage=$$($(_STD_TMPDIR)) || exit 1; \
	lock_owned=; lock=; need_idx=; \
	traps_on() { trap 'exit 130' INT; trap 'exit 143' TERM; \
	             trap 'exit 129' HUP; trap 'exit 141' PIPE; }; \
	traps_off() { trap "" INT TERM HUP PIPE; }; \
	trap 'traps_off; if [ -n "$$lock_owned" ]; then rm -f "$$lock"; fi; rm -rf "$$stage"' EXIT; \
	traps_on; \
	i=0; : > "$$stage/plan"; \
	for f in $$_STD_FILES; do \
	    $(_std_vendor_src); \
	    i=$$((i + 1)); new="$$stage/$$i"; \
	    if ! curl -fsSL "$$u" -o "$$new" 2>/dev/null; then \
	        echo "standard-update: cannot fetch $$u — refusing to leave a"; \
	        echo "  half-updated tree. Fix the fetch and re-run."; \
	        exit 1; \
	    fi; \
	    real="$$f"; f="$$new"; $(_std_want); f="$$real"; $(_std_have); \
	    if [ "$$have" != '?' ] && [ "$$want" != "$$have" ]; then \
	        need_idx=1; \
	    fi; \
	    printf '%s|%s|%s|%s\n' "$$f" "$$new" "$$want" "$$have" \
	        >> "$$stage/plan"; \
	done; \
	: > "$$stage/msgs"; \
	if [ -n "$$need_idx" ]; then \
	    idx=$$(git rev-parse --git-path index) || exit 1; \
	    case "$$idx" in /*|[A-Za-z]:*) ;; *) idx="$$PWD/$$idx" ;; esac; \
	    lock="$$idx.lock"; \
	    traps_off; \
	    if ( set -C; : > "$$lock" ) 2>/dev/null; then lock_owned=1; fi; \
	    traps_on; \
	    if [ -z "$$lock_owned" ]; then \
	        if [ -e "$$lock" ]; then \
	            echo "standard-update: $$lock exists, so another git may be"; \
	            echo "  running. Nothing was changed. Wait for it, or remove"; \
	            echo "  the lock if it is stale, and re-run."; \
	        else \
	            echo "standard-update: cannot create $$lock (read-only .git,"; \
	            echo "  or a missing directory). Nothing was changed."; \
	        fi; \
	        exit 1; \
	    fi; \
	    cp "$$idx" "$$lock" || exit 1; \
	    while IFS='|' read -r f new want h1; do \
	        GIT_INDEX_FILE="$$lock"; export GIT_INDEX_FILE; \
	        $(_std_have); \
	        unset GIT_INDEX_FILE; \
	        if [ "$$have" != "$$h1" ]; then \
	            echo "standard-update: the index changed under it ($$f was"; \
	            echo "  '$$h1', now '$$have'). Nothing was changed. Re-run."; \
	            exit 1; \
	        fi; \
	    done < "$$stage/plan"; \
	    while IFS='|' read -r f new want have; do \
	        if [ "$$have" != '?' ] && [ "$$want" != "$$have" ]; then \
	            mode=100644; [ "$$want" = x ] && mode=100755; \
	            oid=$$(GIT_INDEX_FILE="$$lock" git ls-files -s -- "$$f" | cut -d' ' -f2); \
	            path=$$(GIT_INDEX_FILE="$$lock" git ls-files --full-name -- "$$f"); \
	            flag=$$(GIT_INDEX_FILE="$$lock" git ls-files -v -- "$$f" | cut -c1); \
	            GIT_INDEX_FILE="$$lock" git update-index \
	                --cacheinfo "$$mode,$$oid,$$path" || exit 1; \
	            case "$$flag" in S|s) \
	                GIT_INDEX_FILE="$$lock" git update-index \
	                    --skip-worktree -- "$$f" || exit 1 ;; \
	            esac; \
	            case "$$flag" in h|s) \
	                GIT_INDEX_FILE="$$lock" git update-index \
	                    --assume-unchanged -- "$$f" || exit 1 ;; \
	            esac; \
	            printf '  mode    %s (%s)\n' "$$f" "$$([ "$$want" = x ] && echo 'starts with #!, now executable' || echo 'no #!, now not executable')" >> "$$stage/msgs"; \
	        fi; \
	    done < "$$stage/plan"; \
	fi; \
	while IFS='|' read -r f new want have; do \
	    if ! cmp -s "$$new" "$$f" 2>/dev/null; then \
	        mkdir -p "$$(dirname "$$f")" || exit 1; \
	        mv "$$new" "$$f" || exit 1; \
	        echo "  updated $$f"; \
	        if [ "$$f" = "$(STANDARD_FILE)" ]; then std_changed=1; fi; \
	    fi; \
	    chmod 644 "$$f" || exit 1; \
	    if [ "$$want" = x ]; then chmod +x "$$f" || exit 1; fi; \
	done < "$$stage/plan"; \
	if [ -n "$$lock_owned" ]; then \
	    traps_off; \
	    mv "$$lock" "$$idx" || exit 1; \
	    trap - EXIT; trap '' INT TERM HUP PIPE; \
	fi; \
	cat "$$stage/msgs"; \
	rm -rf "$$stage"; trap - EXIT INT TERM HUP PIPE; \
	if [ "$$std_changed" = 1 ]; then \
	    echo "standard-update: $(STANDARD_FILE) changed — re-running with it"; \
	    exec $(MAKE) --no-print-directory standard-update; \
	fi; \
	$(MAKE) --no-print-directory standard-check

standard-check: ## Verify every vendored file matches canonical
	@if [ -z "$(STANDARD_URL)" ]; then \
	    echo "standard-check: OFF — STANDARD_URL is empty, so drift is NOT"; \
	    echo "  checked in this repo. That is a deliberate opt-out, not a"; \
	    echo "  pass; unset it only if you mean it."; \
	    exit 0; \
	fi; \
	n=0; fail=0; untracked=0; skipped=; asked=; at=; tmp=; \
	trap 'rm -f "$$tmp"' EXIT; $(_std_signals); \
	for f in $$_STD_FILES; do \
	    $(_std_vendor_src); \
	    if [ ! -f "$$f" ]; then \
	        echo "ERROR: $$f is vendored but missing from this repo."; \
	        echo "  A gate that compares nothing has not passed. Fetch it:"; \
	        echo "    curl -fsSL $$u -o $$f"; \
	        fail=1; continue; \
	    fi; \
	    tmp=$$($(_STD_TMP)) || exit 1; \
	    got=1; curl -fsSL "$$u" -o "$$tmp" 2>/dev/null || got=; \
	    same=; if [ -n "$$got" ] && cmp -s "$$tmp" "$$f"; then same=1; fi; \
	    if [ -z "$$same$$asked" ]; then \
	        asked=1; \
	        if [ -n "$(STANDARD_REPO)" ]; then $(_std_behind); fi; \
	    fi; \
	    if [ -z "$$same$$at$$got" ]; then \
	        rm -f "$$tmp"; \
	        echo "ERROR: cannot fetch $$u"; \
	        echo "  A gate that cannot reach its reference has not passed;"; \
	        echo "  it has not run. Fix the fetch, do not skip the gate."; \
	        fail=1; continue; \
	    fi; \
	    if [ -z "$$same$$at" ]; then \
	        echo "ERROR: $$f differs from $$u"; \
	        diff -u "$$tmp" "$$f" | head -40; \
	        rm -f "$$tmp"; \
	        echo ""; \
	        echo "  Vendored files are verbatim. Per-repo variation is"; \
	        echo "  configuration in the Makefile; change canonical, not this."; \
	        echo "  Did not edit it? Then one of this repo's formatters rewrote"; \
	        echo "  it. ruff skips every vendored .py on its own (see"; \
	        echo "  STD_RUFF_EXCLUDE); any other (shfmt, mdformat,"; \
	        echo "  clang-format...) must exclude it. Then"; \
	        echo "  \`make standard-update\` restores it (#83)."; \
	        if [ -n "$(STANDARD_REPO)" ]; then \
	            echo "  (Nor are the vendored files, together, any older"; \
	            echo "  version in $(STANDARD_REPO), or it was unreachable.)"; \
	        fi; \
	        fail=1; continue; \
	    fi; \
	    rm -f "$$tmp"; \
	    $(_std_mode); \
	    if [ "$$have" = '?' ]; then \
	        untracked=$$((untracked + 1)); skipped="$$skipped $$f"; \
	    elif [ "$$want" != "$$have" ]; then \
	        if [ "$$want" = x ]; then \
	            echo "ERROR: $$f starts with #! but is not executable."; \
	            echo "  Fix: make standard-update (it sets the index mode and"; \
	            echo "  leaves the file's content unstaged)."; \
	        else \
	            echo "ERROR: $$f has no #! but is executable."; \
	            echo "  Fix: make standard-update (it sets the index mode and"; \
	            echo "  leaves the file's content unstaged)."; \
	        fi; \
	        echo "  The mode of a vendored file follows its content: the"; \
	        echo "  fetch carries bytes, not modes (#289)."; \
	        fail=1; continue; \
	    fi; \
	    n=$$((n + 1)); \
	done; \
	[ "$$fail" -eq 0 ] || exit 1; \
	if [ "$$n" -eq 0 ]; then \
	    echo "ERROR: standard-check compared 0 files — it did not run."; \
	    exit 1; \
	fi; \
	if [ -n "$$at" ]; then \
	    echo "standard-check: $$n vendored file(s) match canonical as of"; \
	    echo "  $$at, unedited but BEHIND the published copy, or"; \
	    echo "  that could not be fetched. Not a failure: merge the"; \
	    echo "  re-vendor PR, or make standard-update."; \
	else \
	    echo "standard-check: $$n vendored file(s) match canonical (content)"; \
	fi; \
	if [ "$$untracked" -gt 0 ]; then \
	    echo "  mode compared on $$((n - untracked)) of $$n; NOT checked on"; \
	    echo "  $$untracked untracked or intent-to-add file(s):$$skipped"; \
	    echo "  git add them (not -N), or their executable bit is never"; \
	    echo "  compared (#296)."; \
	fi

# Help completeness, both directions: every listed target carries a
# description, and every target that exists is listed.
#
# The second direction is deliberately NOT "does each listed target exist" —
# that check cannot fail, because `.PHONY` alone is enough to put a name in the
# make database, so a name with nothing behind it still looks like a target.
# The case that DOES happen is the reverse: a rule gets added without being
# named in STD_TARGETS/LOCAL_TARGETS, so `help` silently omits it. Whether the
# targets `help` lists actually do anything is ghost-check's job.
#
# The THIRD direction is the section menu. `gates-home-check` was added to
# STD_TARGETS and given a recipe and a description, and every check above
# passed -- it is a real target, it is documented, and help lists it. It was
# listed under "Local", because _STD_SECTION never got a matching arm and the
# fallthrough is Local by design. So the standard shipped a shared target that
# every adopter's `make help` advertised as repo-specific, which is precisely
# backwards: just-makeit's own CLAUDE.md tells readers that `make help`'s Local
# section is the authoritative answer to which targets are that repo's alone.
#
# One direction only. A menu arm with no STD_TARGETS member is NOT an error --
# most arms name feature-gated targets (`build`, `test-rust`, `doxygen`) that a
# repo with that HAS_* flag off never defines, so the reverse check would fire
# in almost every repo for nothing.
help-check: ## Verify help documents every target, and every target is listed
	@rc=0; \
	 db=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$db"' EXIT; \
	 $(MAKE) -rpn --no-print-directory .std-db-goal >"$$db" 2>/dev/null; \
	 for t in $(ALL_TARGETS); do \
	     $(_STD_DESC); \
	     if [ -z "$$d" ]; then \
	         echo "ERROR: '$$t' has no '## description', so help omits it"; \
	         rc=1; \
	     fi; \
	 done; \
	 nsec=0; \
	 for t in $(STD_TARGETS); do \
	     $(_STD_SECTION); \
	     if [ "$$tsec" = "Local" ]; then \
	         echo "ERROR: '$$t' is a STANDARD target, but help files it under"; \
	         echo "  Local. A shared target advertised as repo-local is the"; \
	         echo "  drift this file exists to prevent, and it is how a repo"; \
	         echo "  comes to believe it owns something it merely vendors."; \
	         echo "  Give it an arm in _STD_SECTION, beside its siblings."; \
	         rc=1; \
	     else nsec=$$((nsec + 1)); fi; \
	 done; \
	 withrecipe=$$(awk '/^[a-zA-Z0-9_.-]+:/ { n = $$0; sub(/:.*/, "", n); \
	                                          b = 1; r = 0; next } \
	      b && / to execute/ { r = 1 } \
	      b && /^$$/ { if (r) print n; b = 0 } \
	      END { if (b && r) print n }' "$$db" | LC_ALL=C sort -u); \
	 if [ -z "$$withrecipe" ]; then \
	     echo "ERROR: parsed no rules out of make's database"; \
	     echo "  This half of the gate did not run, so it has not passed."; \
	     rc=1; \
	 fi; \
	 for t in $$withrecipe; do \
	     case " $(ALL_TARGETS) " in *" $$t "*) continue;; esac; \
	     case "$$t" in .*) continue;; esac; \
	     if [ -e "$$t" ]; then continue; fi; \
	     echo "ERROR: '$$t' has a rule but help does not list it"; \
	     echo "  add it to LOCAL_TARGETS (or STD_TARGETS, if it is shared)"; \
	     rc=1; \
	 done; \
	 if [ $$rc -eq 0 ]; then \
	     echo "help-check: $(words $(ALL_TARGETS)) targets documented,"\
	          "$$nsec standard target(s) filed"; \
	 fi; \
	 exit $$rc

# Ghost targets: declared .PHONY with no recipe AND no prerequisites, so they
# exit 0 having done nothing. doppler shipped `make wheel` in this state
# through a lint gate, CI on every PR, and a help entry advertising it.
#
# The prerequisite half of that test is what keeps the aggregates legitimate:
# `all: test`, `test-all: ...` and `ship: ...` carry no recipe by design and do
# their work entirely through what they depend on.
#
# EVERY `sort` AND THE `comm` BELOW PIN LC_ALL=C, AND THAT IS LOAD-BEARING.
# Target names are hyphen- and underscore-heavy, and a UTF-8 collation ignores
# punctuation at the primary weight — so this gate broke two ways at once on a
# developer box running en_US.UTF-8 (doppler, 2026-08-18):
#
#   `sort -u` DROPS DISTINCT NAMES. Under en_US, `test-stubs`, `teststubs` and
#   `test_stubs` all compare equal, so three targets dedup to one and two
#   vanish from the gate's input before anything is compared.
#
#   `comm` DESYNCS. It compares byte-wise while `sort` ordered by locale, so it
#   printed `comm: input is not in sorted order` on every run and silently
#   skipped matches in the disordered window.
#
# Net effect: a genuine ghost (`.PHONY`, no recipe, `make X` says "Nothing to
# be done" and exits 0) sailed through as `ghost-check: no ghost targets`,
# exit 0. Two of four probe names were missed — unreliable rather than
# uniformly broken, which is why it looked fine for so long. CI mostly runs
# C.UTF-8, so the gate was WEAKER on a workstation than in CI, backwards from
# what a pre-commit gate should be.
#
# The same reasoning applies to the other pinned sites in this file: any
# `sort -u` deduping names or paths can silently drop entries, so the gates
# that dedup CI targets, tidy file lists and hook stages pin it too.
ghost-check: ## Verify every .PHONY target has a recipe
	@db=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$db"' EXIT; \
	 phony=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$db" "$$phony"' EXIT; \
	 norecipe=$$($(_STD_TMP)) || exit 1; \
	 trap 'rm -f "$$db" "$$phony" "$$norecipe"' EXIT; \
	 $(MAKE) -rpn --no-print-directory .std-db-goal >"$$db" 2>/dev/null; \
	 sed -n 's/^\.PHONY:[ ]*//p' "$$db" | tr ' ' '\n' | sed '/^$$/d' \
	     | LC_ALL=C sort -u >"$$phony"; \
	 awk '/^[a-zA-Z0-9_.-]+:/ { n = $$0; sub(/:.*/, "", n); \
	                            p = $$0; sub(/^[^:]*:/, "", p); \
	                            b = 1; r = 0; next } \
	      b && / to execute/ { r = 1 } \
	      b && /^$$/ { if (!r && p !~ /[^[:space:]]/) print n; b = 0 } \
	      END { if (b && !r && p !~ /[^[:space:]]/) print n }' "$$db" \
	     | LC_ALL=C sort -u >"$$norecipe"; \
	 ghosts=$$(LC_ALL=C comm -12 "$$phony" "$$norecipe"); \
	 if [ -n "$$ghosts" ]; then \
	     echo "ERROR: .PHONY targets with no recipe behind them:"; \
	     printf '  %s\n' $$ghosts; \
	     echo ""; \
	     echo "  These exit 0 having done nothing."; \
	     exit 1; \
	 fi; \
	 echo "ghost-check: no ghost targets"

# Every `entry: make -s <target>` in .pre-commit-config.yaml must name a target
# make actually defines.
#
# The convention is that hooks dispatch through make, so the config holds make
# TARGET NAMES -- and nothing checked they resolve. doppler pointed a hook at
# `make -s lint-clang-tidy` and pinned clang-tidy in its dev group, but never
# added it to LINT_TOOLS. The target did not exist, so the hook could only die
# with "No rule to make target", and the commit that introduced it said "every
# pre-commit hook dispatches through make". It stayed broken because three
# things hid it at once: `ghost-check` looks for a .PHONY with no recipe and an
# UNDECLARED target is not a ghost, the hook was `stages: [pre-push]` while
# `setup` installs only the pre-commit stage, and `lint` runs pre-commit at the
# default stage so CI never reached it either. Filed as
# just-buildit/just-makeit#943.
#
# Reads make's DATABASE rather than trying each target: `make -n <target>`
# expands recipes and, by the documented recursion rule, still EXECUTES lines
# containing $(MAKE). Probing a target must not run it.
#
# Inert with no config file, so a repo without pre-commit is not asked to care.
# Pre-commit hooks that run their own tool rather than `make -s lint-<tool>`,
# each a declared exception (hook id). The gate refuses an undeclared one and
# an exemption that no longer names a non-dispatching hook, so the list can
# only shrink toward the rule. Set it with the reason beside it.
HOOK_DISPATCH_EXEMPT ?=

hook-dispatch-check: ## Verify every pre-commit hook dispatches to a real `make` target
	@cfg=.pre-commit-config.yaml; \
	 if [ ! -f "$$cfg" ]; then \
	     echo "hook-dispatch-check: no $$cfg — nothing to check"; \
	     exit 0; \
	 fi; \
	 db=$$($(_STD_TMP)) || exit 1; trap 'rm -f "$$db"' EXIT; \
	 $(MAKE) -rpn --no-print-directory .std-db-goal >"$$db" 2>/dev/null; \
	 n=0; missing=""; \
	 for t in $$(sed -n "s/^[[:space:]]*entry:[[:space:]]*[\"']\{0,1\}make[[:space:]]\{1,\}\(-s[[:space:]]\{1,\}\)\{0,1\}\([a-zA-Z0-9_.-]\{1,\}\).*/\2/p" "$$cfg"); do \
	     n=$$((n + 1)); \
	     $(_STD_RULE_BLOCK) "$$db" | grep -q . || missing="$$missing $$t"; \
	 done; \
	 if [ -n "$$missing" ]; then \
	     echo "ERROR: pre-commit dispatches to make targets that do not exist:"; \
	     printf '  %s\n' $$missing; \
	     echo ""; \
	     echo "  Each hook runs \`make <target>\` and can only fail with"; \
	     echo "  'No rule to make target'. Add the target, or fix the entry."; \
	     exit 1; \
	 fi; \
	 : "A config that exists and matched NOTHING is a disarmed gate, not a"; \
	 : "clean one. Quoting every entry -- a valid YAML rewrite -- moved the"; \
	 : "shape out from under the pattern and took all 8 dispatches with it,"; \
	 : "green: the thesis of this gate, reproduced inside the gate."; \
	 if [ "$$n" -eq 0 ]; then \
	     echo "ERROR: $$cfg exists but no \`make\` dispatch matched."; \
	     echo ""; \
	     echo "  Either no hook dispatches through make -- in which case delete"; \
	     echo "  this gate deliberately -- or the \`entry:\` shape has moved and"; \
	     echo "  the pattern no longer sees it. A gate matching nothing is"; \
	     echo "  indistinguishable from a gate passing, which is what it was"; \
	     echo "  written to prevent."; \
	     exit 1; \
	 fi; \
	 : "Every hook dispatches, or is declared not to (just-makeit#1801 item"; \
	 : "4). Counting only the hooks that DO dispatch reported 7 resolving"; \
	 : "while uv-lock ran upstream's own uv, pinned apart from the repo's:"; \
	 : "the second source of truth this standard exists to end. A hook from"; \
	 : "a remote repo has no entry: at all, so it is per hook, by id."; \
	 verdict=$$(awk -v exempt="$(HOOK_DISPATCH_EXEMPT)" ' \
	   function flush() { \
	     if (id != "" && ent !~ /^make[[:space:]]/) nodisp[id] = 1; \
	     id = ""; ent = "" \
	   } \
	   /^[[:space:]]*#/ { next } \
	   /^[[:space:]]*-[[:space:]]*id:/ { \
	     flush(); v = $$0; sub(/^[^:]*:[[:space:]]*/, "", v); \
	     sub(/[[:space:]]*#.*/, "", v); gsub(/["\047]/, "", v); id = v; next \
	   } \
	   /^[[:space:]]*-[[:space:]]*repo:/ { flush(); next } \
	   id != "" && /^[[:space:]]*entry:/ { \
	     v = $$0; sub(/^[^:]*:[[:space:]]*/, "", v); gsub(/["\047]/, "", v); \
	     ent = v; next \
	   } \
	   END { \
	     flush(); n = split(exempt, ex, /[[:space:]]+/); \
	     for (i = 1; i <= n; i++) if (ex[i] != "") isex[ex[i]] = 1; \
	     for (h in nodisp) if (!(h in isex)) print "undeclared " h; \
	     for (h in isex) if (!(h in nodisp)) print "stale " h; \
	   } \
	 ' "$$cfg"); \
	 undeclared=$$(printf '%s\n' "$$verdict" | sed -n 's/^undeclared //p'); \
	 stale=$$(printf '%s\n' "$$verdict" | sed -n 's/^stale //p'); \
	 if [ -n "$$undeclared" ]; then \
	     echo "ERROR: pre-commit hooks that do not dispatch through make:"; \
	     printf '  %s\n' $$undeclared; \
	     echo ""; \
	     echo "  A hook that runs its own tool at its own pin is a second source"; \
	     echo "  of truth for how that tool runs. Route it through a"; \
	     echo "  \`make -s lint-<tool>\` target, or name it in"; \
	     echo "  HOOK_DISPATCH_EXEMPT, with the reason beside it, as a known"; \
	     echo "  exception the list may only shrink from."; \
	     exit 1; \
	 fi; \
	 if [ -n "$$stale" ]; then \
	     echo "ERROR: HOOK_DISPATCH_EXEMPT names hooks that are not exceptions:"; \
	     printf '  %s\n' $$stale; \
	     echo ""; \
	     echo "  Each is no hook here, or now dispatches through make. Drop it:"; \
	     echo "  an exemption that outlives its reason is granted to whatever"; \
	     echo "  next takes the name."; \
	     exit 1; \
	 fi; \
	 ex=$$(echo $(HOOK_DISPATCH_EXEMPT) | wc -w); \
	 echo "hook-dispatch-check: $$n make dispatch(es) resolve; $$ex declared exception(s)"

# ── workflow-timeout-check ──────────────────────────────────────────────────
#
# Every job in .github/workflows/ declares `timeout-minutes` (just-makeit#1801,
# modification 6). An aggregator counts `cancelled` as a failure, but a job
# with no ceiling is not cancelled for SIX HOURS, GitHub's default: a hung
# job holds every PR's required check that long, and the third instance of
# jm#1792 was exactly that (nco_tone). The ceiling is what turns a hang into a
# prompt, attributable red.
#
# Job level only: a step's `timeout-minutes` bounds that step, not the job.
# A job that is a reusable-workflow call (`uses:` at job level) is exempt --
# its jobs live in the callee, which this gate reads too.
#
# POSIX awk, not a YAML library: a C-only repo has no Python YAML. Indentation
# is LEARNED per file (the first key under `jobs:` sets the job indent, the
# first deeper line of each job its attribute indent), so 2- and 4-space files
# both parse, and a flow-style or unparseable job is reported, never passed.
workflow-timeout-check: ## Verify every workflow job declares timeout-minutes
	@dir=.github/workflows; \
	 set -- $$dir/*.yml $$dir/*.yaml; \
	 files=""; for f in "$$@"; do [ -f "$$f" ] && files="$$files $$f"; done; \
	 if [ -z "$$files" ]; then \
	     echo "workflow-timeout-check: no workflows — nothing to check"; \
	     exit 0; \
	 fi; \
	 out=$$(awk ' \
	   function lead(s) { match(s, /^ */); return RLENGTH } \
	   function done_job() { \
	     if (job != "" && !has_t && !has_u) print jfile ": " job; \
	     job = ""; has_t = 0; has_u = 0; ai = -1 \
	   } \
	   FNR == 1 { done_job(); injobs = 0; ji = -1 } \
	   /^[[:space:]]*(#|$$)/ { next } \
	   /^jobs:[[:space:]]*(#.*)?$$/ { injobs = 1; next } \
	   injobs && /^[^[:space:]]/ { done_job(); injobs = 0; next } \
	   !injobs { next } \
	   { \
	     n = lead($$0); \
	     if (ji < 0) ji = n; \
	     if (n == ji) { \
	       done_job(); k = $$0; sub(/^ */, "", k); sub(/:.*/, "", k); \
	       job = k; jfile = FILENAME; total++; next \
	     } \
	     if (job == "") next; \
	     if (ai < 0) ai = n; \
	     if (n != ai) next; \
	     if ($$0 ~ /^ *timeout-minutes:/) has_t = 1; \
	     if ($$0 ~ /^ *uses:/) has_u = 1; \
	   } \
	   END { done_job(); print "TOTAL " total + 0 } \
	 ' $$files); \
	 total=$$(printf '%s\n' "$$out" | sed -n 's/^TOTAL //p'); \
	 missing=$$(printf '%s\n' "$$out" | grep -v '^TOTAL ' || true); \
	 if [ "$$total" -eq 0 ]; then \
	     echo "ERROR: workflows exist but no job was parsed under \`jobs:\`."; \
	     echo "  A gate that matched nothing is indistinguishable from one that"; \
	     echo "  passed. Fix the parse, or delete this gate deliberately."; \
	     exit 1; \
	 fi; \
	 if [ -n "$$missing" ]; then \
	     echo "ERROR: workflow jobs without timeout-minutes:"; \
	     printf '%s\n' "$$missing" | sed 's/^/  /'; \
	     echo ""; \
	     echo "  A job with no ceiling hangs for GitHub's six-hour default before"; \
	     echo "  anything reports it. Give each job a timeout-minutes that bounds"; \
	     echo "  its real worst case (a reusable-workflow call is exempt)."; \
	     exit 1; \
	 fi; \
	 echo "workflow-timeout-check: $$total job(s), each with timeout-minutes"

# ── workflow-dispatch-check ─────────────────────────────────────────────────
#
# A workflow that runs on its own can also be started by hand (moved here
# from just-makeit#1799 by just-makeit#1801: an org-wide rule). A run that
# fails before any job starts -- a startup_failure -- CANNOT be re-run ("This
# workflow run cannot be retried"). On 2026-10-02 an Actions policy change
# made every push to jm's main fail that way, and docs.yml, on push and
# pull_request alone, had no other way to start: Pages stayed two merges
# stale. `workflow_dispatch` is the way back in.
#
# "Runs on its own" = push, pull_request, schedule or workflow_run. A purely
# reusable workflow (workflow_call alone) never does, and is exempt. All
# three `on:` spellings parse: a scalar, a flow list, and a block map; and a
# walk that finds workflows but parses no trigger is refused, because a gate
# that matched nothing is indistinguishable from one that passed.
workflow-dispatch-check: ## Verify every self-triggered workflow can be dispatched
	@dir=.github/workflows; \
	 set -- $$dir/*.yml $$dir/*.yaml; \
	 files=""; for f in "$$@"; do [ -f "$$f" ] && files="$$files $$f"; done; \
	 if [ -z "$$files" ]; then \
	     echo "workflow-dispatch-check: no workflows — nothing to check"; \
	     exit 0; \
	 fi; \
	 out=$$(awk ' \
	   function lead(s) { match(s, /^ */); return RLENGTH } \
	   function add(list,   n, i, a) { \
	     gsub(/[][,]/, " ", list); n = split(list, a, /[[:space:]]+/); \
	     for (i = 1; i <= n; i++) if (a[i] != "") { trig[a[i]] = 1; got = 1 } \
	   } \
	   function verdict() { \
	     if (file == "") return; \
	     if (got) parsed++; \
	     own = ("push" in trig) || ("pull_request" in trig) || \
	           ("schedule" in trig) || ("workflow_run" in trig); \
	     if (own && !("workflow_dispatch" in trig)) print file; \
	     delete trig; got = 0 \
	   } \
	   FNR == 1 { verdict(); file = FILENAME; inon = 0; oi = -1 } \
	   /^[[:space:]]*(#|$$)/ { next } \
	   /^("on"|\047on\047|on|true):/ { \
	     v = $$0; sub(/^[^:]*:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*/, "", v); \
	     if (v != "") { add(v); inon = 0 } else { inon = 1; oi = -1 } \
	     next \
	   } \
	   inon && /^[^[:space:]]/ { inon = 0; next } \
	   inon { \
	     n = lead($$0); if (oi < 0) oi = n; if (n != oi) next; \
	     v = $$0; sub(/^ *(- *)?/, "", v); sub(/[:[:space:]#].*/, "", v); add(v) \
	   } \
	   END { verdict(); print "PARSED " parsed + 0 } \
	 ' $$files); \
	 parsed=$$(printf '%s\n' "$$out" | sed -n 's/^PARSED //p'); \
	 missing=$$(printf '%s\n' "$$out" | grep -v '^PARSED ' || true); \
	 if [ "$$parsed" -eq 0 ]; then \
	     echo "ERROR: workflows exist but no \`on:\` trigger was parsed."; \
	     echo "  A gate that matched nothing is indistinguishable from one that"; \
	     echo "  passed. Fix the parse, or delete this gate deliberately."; \
	     exit 1; \
	 fi; \
	 if [ -n "$$missing" ]; then \
	     echo "ERROR: workflows that run on their own but cannot be dispatched:"; \
	     printf '%s\n' "$$missing" | sed 's/^/  /'; \
	     echo ""; \
	     echo "  A run that fails at startup cannot be re-run, so without"; \
	     echo "  \`workflow_dispatch:\` there is no way to redo it short of"; \
	     echo "  another push. Add it to each workflow's \`on:\`."; \
	     exit 1; \
	 fi; \
	 echo "workflow-dispatch-check: $$parsed workflow(s); each that runs on its own can be dispatched"

# ── hook-stage-check ────────────────────────────────────────────────────────
#
# `hook-dispatch-check` above proves each hook names a real target. It says
# NOTHING about whether the hook is ever reached, and that is the hole that let
# two of doppler's gates run nowhere for months (doppler#737).
#
# The mechanism, which is worth stating because every part of it reads healthy
# on its own:
#
#   * a hook at `stages: [pre-push]` is installed by `pre-commit install` ONLY
#     when the config also declares `default_install_hook_types`. Without it,
#     plain `pre-commit install` writes `.git/hooks/pre-commit` and nothing
#     else, so the pre-push hook has no git hook to fire from;
#   * `make lint` runs pre-commit at the DEFAULT stage, so CI does not reach it
#     either.
#
# Both halves are individually reasonable. Together they produce a hook that is
# configured, dispatches correctly, passes `hook-dispatch-check`, and executes
# on no machine and in no pipeline. Its findings count is zero because it never
# looked -- a dead gate that happens to be green, which is the one failure mode
# nothing downstream can distinguish from success.
#
# THE TRAP, recorded because it cost a wrong plan once: clearing a backlog does
# not revive such a gate. The backlog is why it cannot be switched on; it is
# not why it does not run. A repo that fixes every finding still runs the tool
# nowhere.
#
# Checked STATICALLY, from the config alone, because that is the property that
# survives a fresh clone: CI has no `.git/hooks` to inspect, and a check that
# passes only on a developer machine that happens to have run `make setup` is
# the same class of illusion being fixed.
#
# `manual` is exempt and deliberately so: it means "never run automatically",
# which is a choice rather than an accident. A `manual` hook that no target
# invokes is still dead, but that is not knowable from this file.
hook-stage-check: ## Verify every pre-commit hook stage is actually installed
	@cfg=.pre-commit-config.yaml; \
	 if [ ! -f "$$cfg" ]; then \
	     echo "hook-stage-check: no $$cfg — nothing to check"; \
	     exit 0; \
	 fi; \
	 : "Both YAML spellings, because either is valid and a gate that reads"; \
	 : "only one goes quietly blind the day someone reformats the file --"; \
	 : "which is exactly how hook-dispatch-check lost all 8 dispatches."; \
	 parsed=$$(awk ' \
	   function emit(kind, list,   n, i, arr) { \
	     gsub(/[][]/, " ", list); gsub(/,/, " ", list); \
	     n = split(list, arr, /[[:space:]]+/); \
	     for (i = 1; i <= n; i++) if (arr[i] != "") print kind "\t" arr[i]; \
	   } \
	   /^[[:space:]]*#/ { next } \
	   /^[[:space:]]*$$/ { next } \
	   /^[[:space:]]*default_install_hook_types:/ { \
	     v = $$0; sub(/^[^:]*:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*/, "", v); \
	     if (v ~ /[[]/) { emit("install", v); mode = "" } else { mode = "install" } \
	     next \
	   } \
	   /^[[:space:]]*stages:/ { \
	     v = $$0; sub(/^[^:]*:[[:space:]]*/, "", v); sub(/[[:space:]]*#.*/, "", v); \
	     if (v ~ /[[]/) { emit("stage", v); mode = "" } else { mode = "stage" } \
	     next \
	   } \
	   mode != "" && /^[[:space:]]*-[[:space:]]*/ { \
	     v = $$0; sub(/^[[:space:]]*-[[:space:]]*/, "", v); sub(/[[:space:]]*#.*/, "", v); \
	     if (v != "") print mode "\t" v; \
	     next \
	   } \
	   { mode = "" } \
	 ' "$$cfg"); \
	 : "Old pre-commit spelled these without the prefix, and a config using"; \
	 : "the legacy name is correctly wired -- normalise rather than fail it."; \
	 norm() { \
	     case "$$1" in \
	         commit) echo pre-commit ;; \
	         push) echo pre-push ;; \
	         merge-commit) echo pre-merge-commit ;; \
	         *) echo "$$1" ;; \
	     esac; \
	 }; \
	 installed=$$(printf '%s\n' "$$parsed" | sed -n 's/^install\t//p'); \
	 : "No declaration means pre-commit installs the pre-commit type ALONE."; \
	 : "That default is the whole bug: it is silent, and it is not nothing."; \
	 if [ -z "$$installed" ]; then installed=pre-commit; declared=0; else declared=1; fi; \
	 inst=""; for s in $$installed; do inst="$$inst $$(norm $$s)"; done; \
	 n=0; orphan=""; \
	 for s in $$(printf '%s\n' "$$parsed" | sed -n 's/^stage\t//p' | LC_ALL=C sort -u); do \
	     s=$$(norm "$$s"); \
	     [ "$$s" = manual ] && continue; \
	     n=$$((n + 1)); \
	     case " $$inst " in *" $$s "*) ;; *) orphan="$$orphan $$s" ;; esac; \
	 done; \
	 if [ -n "$$orphan" ]; then \
	     echo "ERROR: pre-commit hooks are configured at a stage nothing installs:"; \
	     printf '  %s\n' $$orphan; \
	     echo ""; \
	     if [ "$$declared" = 0 ]; then \
	         echo "  $$cfg declares no \`default_install_hook_types\`, so"; \
	         echo "  \`pre-commit install\` writes .git/hooks/pre-commit and nothing"; \
	         echo "  else. \`make lint\` runs the default stage, so CI does not reach"; \
	         echo "  these either. They run NOWHERE — zero findings because they"; \
	         echo "  never looked."; \
	     else \
	         echo "  $$cfg declares default_install_hook_types ($$inst )"; \
	         echo "  but not the stage(s) above, so nothing installs them."; \
	     fi; \
	     echo ""; \
	     echo "  Fix by giving them an execution home, then PROVE IT BY SABOTAGE:"; \
	     echo "    default_install_hook_types: [pre-commit,$$orphan]"; \
	     echo "  or run the stage from a make target CI invokes:"; \
	     echo "    \$$(PRE_COMMIT) run --all-files --hook-stage <stage>"; \
	     echo ""; \
	     echo "  Clearing the tool's findings does NOT fix this. A backlog is why"; \
	     echo "  a gate cannot be switched on; it is not why it does not run."; \
	     exit 1; \
	 fi; \
	 echo "hook-stage-check: $$n non-default stage(s) have an execution home"

# ── close-keywords-check ────────────────────────────────────────────────────
#
# A pull request closes only the issues it says it closes
# (just-buildit.github.io#124). GitHub reads a closing keyword followed by an
# issue reference as "close it" wherever the pair reaches the default branch
# -- the PR text, or a commit message, which a COMMIT_MESSAGES squash copies
# onto main -- and it reads nothing else: "filed, not fixed" before gh-1960
# closed just-makeit#1960, and scanning history found the same shape closing
# other issues in just-makeit and doppler. The rule, the evidence and what
# counts as declaring an issue are in the vendored script's docstring.
#
# In `lint`, and on in every repo, because CI runs `make lint` on every pull
# request and that is all it needs: the PR's title, body, head and base come
# from the event file Actions gives every step (GITHUB_EVENT_PATH), so no
# workflow passes anything, and a shallow checkout is deepened by the script
# rather than by a `fetch-depth` each repo must remember. On any other event
# it is inert -- a closing keyword acts when it merges, so only the PR run can
# stop one. Outside CI it prints notes and never fails: without the PR's
# title and body it cannot know what the PR declares.
#
#   CLOSE_KEYWORDS_BASE   outside CI only: what the branch's commits are
#                         read against for those notes.
CLOSE_KEYWORDS_BASE ?= origin/main
STD_TARGETS    += close-keywords-check
VENDORED_FILES += scripts/close-keywords.py

lint: close-keywords-check

close-keywords-check: ## A PR's commits, title and body close only the issues it declares
	@$(STD_PYTHON) scripts/close-keywords.py --base '$(CLOSE_KEYWORDS_BASE)'

# ── pipefail-readers: no pipe into a reader that stops early ───────────────
#
# Under pipefail, `producer | grep -q` (or head, sed 1q, awk exit) fails when
# the reader exits before the producer has finished writing (SIGPIPE, rc
# 141), and a `!` in front inverts that; whether it happens is timing. The
# rules are the vendored script's docstring. It is vendored to every repo so
# there is one copy of them; a repo runs it over its own pipefail shell, e.g.
#     python3 scripts/pipefail-readers.py --pipefail-only src/*.sh
# This file's recipes are exempt: make runs them under /bin/sh, no pipefail.
VENDORED_FILES += scripts/pipefail-readers.py

# ── self-hosted runners: ci-runner and self-hosted-check ───────────────────
#
# A self-hosted runner takes the legs GitHub-hosted capacity cancels or never
# assigns, and a fork's pull request must never reach one: the repositories
# are public, so its code would run on our machine (just-buildit.github.io
# #203). Both halves are the vendored script; its docstring has the rules.
#
# `ci-runner` is a FILTER over a planner's $GITHUB_OUTPUT lines: each
# `name=<matrix in include form>` line comes back with a `runs_on` on every
# leg, and the job reads `runs-on: ${{ matrix.runs_on }}`. A leg gets the
# self-hosted labels only when the run is not fork-driven, the repository
# opted in (the variable JB_SELF_HOSTED_MACOS is `true`), a matching runner
# is online per the org runner API, read with the secret
# JB_RUNNER_READ_TOKEN (GITHUB_TOKEN cannot read org runners), and the
# runners' backlog would finish the leg sooner than the hosted queue would,
# from this repository's jobs (read with GITHUB_TOKEN, `actions: read`;
# just-buildit.github.io#265). Any doubt keeps the hosted label. The
# planner runs in a step of its own, so the token never reaches it:
#
#   permissions: {contents: read, actions: read}
#   steps:
#     - id: legs
#       run: make -s <planner> >> "$GITHUB_OUTPUT"
#     - id: runners
#       env:
#         LEGS: ${{ steps.legs.outputs.matrix }}
#         JB_SELF_HOSTED_MACOS: ${{ vars.JB_SELF_HOSTED_MACOS }}
#         JB_RUNNER_READ_TOKEN: ${{ secrets.JB_RUNNER_READ_TOKEN }}
#         GITHUB_TOKEN: ${{ github.token }}
#       run: >-
#         printf 'matrix=%s\n' "$LEGS"
#         | make -s ci-runner >> "$GITHUB_OUTPUT"
#
# printf cannot fail, so the pipe needs no pipefail. self-hosted-check
# trusts that step only in exactly this shape -- printf of literals and
# "$VARS", piped into `make ci-runner [NAME=value...] >> "$GITHUB_OUTPUT"`
# -- with no earlier step that can change its environment, no `${{ }}` in
# the script (GitHub pastes it in before bash reads it), and no PYTHON*,
# LD_*, DYLD_*, GITHUB_* (but GITHUB_TOKEN) or RUNNER_* variable set. On a
# workflow a fork can drive other than by plain pull_request (pull_request
# _target, workflow_run, issue_comment, a review, or workflow_call), only
# plain checkouts may come before it: declare the legs in the step's env.
#
#   CI_RUNNER_KEY           the leg keys naming its hosted label, first one
#                           present wins.
#   CI_RUNNER_WORKFLOW      the workflow file whose jobs the plan feeds
#                           (`.github/workflows/ci.yml`). A runner group
#                           restricted to selected workflows counts only for
#                           it, and only when it is the run's own workflow;
#                           empty, such a group never counts.
#   SELF_HOSTED_CHECK_DIRS  where self-hosted-check reads workflows.
#
# `self-hosted-check` is in `lint`, on in every repo: it refuses a job whose
# runs-on can resolve to a self-hosted runner -- any label no GitHub-hosted
# image carries -- unless it comes from ci-runner or the job's `if:` is
# false for every fork-driven event (pull requests, workflow_run,
# issue_comment). It is a guard
# against our own mistakes, not against a fork: a pull_request run uses the
# fork's copy of the workflows, so the runner group's repository access and
# the fork-PR approval policy are what stop a hostile one.
CI_RUNNER_KEY          ?= runs_on os
CI_RUNNER_WORKFLOW     ?=
SELF_HOSTED_CHECK_DIRS ?= .github/workflows
STD_TARGETS    += self-hosted-check ci-runner
VENDORED_FILES += scripts/ci-runner.py

lint: self-hosted-check

self-hosted-check: ## Verify no fork can reach a self-hosted runner
	@$(STD_PYTHON) scripts/ci-runner.py check $(SELF_HOSTED_CHECK_DIRS)

ci-runner: ## Give each matrix leg on stdin a runs_on, self-hosted when sooner
	@$(STD_PYTHON) scripts/ci-runner.py pick --key '$(CI_RUNNER_KEY)' \
	    --workflow '$(CI_RUNNER_WORKFLOW)'

# ── Help ─────────────────────────────────────────────────────────────────────
# Generated from the `## description` on each active target's rule line. Never
# hand-maintained: a hand-written list is how `make wheel` stayed advertised
# for as long as it did.
help: ## Show this message
	@if [ -t 1 ]; then \
	     c_title=$$(printf '\033[1;36m'); c_target=$$(printf '\033[32m'); \
	     c_reset=$$(printf '\033[0m'); \
	 else \
	     c_title=''; c_target=''; c_reset=''; \
	 fi; \
	 w=0; for t in $(ALL_TARGETS); do [ $${#t} -gt $$w ] && w=$${#t}; done; \
	 echo ""; \
	 echo "$${c_title}$(notdir $(CURDIR)) — make targets$${c_reset}"; \
	 for s in $(_STD_SECTION_ORDER); do \
	     ts=""; \
	     for t in $(ALL_TARGETS); do \
	         $(_STD_SECTION); \
	         [ "$$tsec" = "$$s" ] && ts="$$ts $$t"; \
	     done; \
	     [ -z "$$ts" ] && continue; \
	     echo ""; \
	     echo "$${c_title}$$s:$${c_reset}"; \
	     for t in $$(printf '%s\n' $$ts | LC_ALL=C sort); do \
	         $(_STD_DESC); \
	         printf "  $${c_target}%-*s$${c_reset}  %s\n" "$$w" "$$t" "$$d"; \
	     done; \
	 done; \
	 echo ""

# ── local.mk ─────────────────────────────────────────────────────────────────
# May only ADD targets. Redefining a standard one makes it the fork this file
# exists to prevent — and make would warn about the override anyway.
-include local.mk

# ── ruff skips the vendored files ────────────────────────────────────────────
# Documented at LINT_TOOLS. Here, after every `VENDORED_FILES +=` and after
# local.mk, so a LINT_ruff set with `:=` still sees the whole list.
# STD_RUFF_EXCLUDE is recursive for the same reason: VENDORED_FILES
# accumulates down this file. ONE derivation, from the list standard-check
# walks, so what ruff skips and what the drift gate holds cannot disagree.
_std_empty :=
_std_space := $(_std_empty) $(_std_empty)
_std_comma := ,
_std_ruff_vendored = $(sort $(filter %.py %.pyi,$(VENDORED_FILES)))
STD_RUFF_EXCLUDE = --force-exclude$(if $(_std_ruff_vendored), --config \
    'extend-exclude=[$(subst $(_std_space),$(_std_comma),$(strip \
    $(patsubst %,"%",$(_std_ruff_vendored))))]')

# Appended only where the command is set, and not where it already names
# STD_RUFF_EXCLUDE (a multi-line `define` that placed it itself).
_std_ruff_append = $(if $(value $(1)),$(if $(findstring \
    STD_RUFF_EXCLUDE,$(value $(1))),,$(eval $(1) += $$(STD_RUFF_EXCLUDE))))
$(foreach _v,LINT_ruff LINT_ruff-format,$(call _std_ruff_append,$(_v)))

# Repo-local targets are named in LOCAL_TARGETS (in the Makefile or local.mk),
# which puts them in `.PHONY` and in `help` — and so under the same gates as
# the standard ones. Criterion 2 is "help lists EVERY target", not "every
# standard target": a local target that help omits is exactly as invisible.
ALL_TARGETS = $(STD_TARGETS) $(LOCAL_TARGETS)

.PHONY: $(ALL_TARGETS)
