# AI Generated
#
# Thin build front-end for the Fortran Neural Network library. The actual
# compilation and dependency ordering is delegated to fpm (Fortran Package
# Manager, see fpm.toml). This Makefile keeps the historical target names and
# does exactly two things: (a) inject the version (VERSION -> generated
# src/mVersion.f90), and (b) invoke fpm for the requested profile. Conventions
# come from AGENTS.md: gfortran on Fortran 2008, artifacts confined to build/,
# automatic discovery of sources (src/) and tests (test/).

# Toolchain note: fpm drives gfortran itself. The per-profile optimization and
# checked flags come from fpm's built-in profiles (`--profile release` ~= -O2,
# `--profile debug` ~= -g -fcheck=all -Wall -Wextra). The project's Fortran
# 2008 rule is enforced by passing FFLAGS to every fpm invocation below, since
# fpm 0.12 has no manifest key selecting the standard.
FFLAGS := -std=f2008

BUILD := build

# --- Version as the single source of truth ----------------------------------
# The root VERSION file is the sole authority for the library version. The
# first non-blank token, with all whitespace stripped, becomes VERSION_TEXT;
# it is injected into a generated Fortran module (mVersion) and into the FORD
# configuration at build time so no version literal is hand-maintained.
VERSION_TEXT := $(shell awk '{gsub(/[[:space:]]/,""); if ($$0!="") {print; exit}}' VERSION)

# Parse-time guard: abort make immediately, before any rule runs, when the
# version cannot be derived (VERSION missing or empty). The in-recipe check in
# the generated-mVersion rule below stays as a secondary safety net.
ifeq ($(strip $(VERSION_TEXT)),)
$(error VERSION file at repo root is missing or empty; cannot derive the library version)
endif

# The generated version module lives in src/ so fpm compiles it as part of the
# library. It is derived from VERSION and is git-ignored (never committed).
VERSION_MODULE := src/mVersion.f90

# --- Host detection: pick the test runner for the platform -------------------
# GNU make predefines OS=Windows_NT on native Windows and leaves it unset
# everywhere else, which is the most reliable branch available: no subprocess,
# no dependence on `uname` existing.
#
# Each platform gets its own runner script, because one bash script cannot
# serve both:
#   * the bash behind the MSYS toolchain that ships with gmake is 3.1.23,
#     which has neither `mapfile` nor process substitution (what
#     scripts/run_tests.sh needs), and
#   * fpm's Windows test executables carry a `.exe` suffix, which the bash
#     script's executable lookup does not match.
#   Linux/macOS/WSL -> scripts/run_tests.sh  (bash >= 4.4)
#   Windows         -> scripts/run_tests.ps1 (PowerShell 5.1+; pwsh 7 preferred)
ifeq ($(OS),Windows_NT)
    # Prefer PowerShell 7 (`pwsh`) when it actually runs here, else fall back to
    # Windows PowerShell. The probe has to *run* pwsh rather than just look it
    # up: on Windows 10/11 `where pwsh` also finds the Microsoft Store app-exec
    # alias (a zero-byte reparse point in WindowsApps), which cmd.exe and
    # PowerShell can launch but MSYS sh cannot (it fails with "- Cannot open").
    # -NoProfile keeps startup fast and deterministic; the execution-policy
    # bypass lets the script run under the default (Undefined) policy.
    POWERSHELL := $(if $(shell pwsh -NoProfile -Command "exit" >/dev/null 2>&1 && echo pwsh),pwsh,powershell)
    TEST_RUNNER := $(POWERSHELL) -NoProfile -ExecutionPolicy Bypass -File scripts/run_tests.ps1

    # Everything except the runner (version-module generation, the FORD config
    # rewrite, clean) is written for a POSIX shell. On Windows that means make
    # must have found one; when it has not, fail here with an explanation
    # instead of letting cmd.exe choke on `test`, `sed` and `printf`.
    ifeq (,$(findstring sh,$(SHELL)))
        $(error The Makefile recipes need a POSIX shell. Run GNU make from MSYS/MSYS2 or Git Bash so that SHELL resolves to sh or bash (current SHELL=$(SHELL)))
    endif
else
    TEST_RUNNER := bash scripts/run_tests.sh
endif

# --- Top-level targets (thin wrappers over fpm) ------------------------------
# Each profile target first (re)generates the version module from VERSION, then
# hands off to fpm. fpm owns compilation, module dependency ordering and the
# build/ output tree. The historical target names are preserved.

release: $(VERSION_MODULE)
	fpm build --profile release --flag "$(FFLAGS)"

debug: $(VERSION_MODULE)
	fpm build --profile debug --flag "$(FFLAGS)"

# The suite is driven by the platform runner selected above (run_tests.sh on
# POSIX hosts, run_tests.ps1 on Windows): fpm builds and lists the discovered
# tests (auto-discovery of test/test<Name>.f90 stays intact, so a new test
# needs no Makefile or script edits), then the script runs every test
# executable from the repo root (tests like testVersion read ./VERSION) with
# stdout+stderr captured. The console shows one PASS/FAIL line per test plus a
# final summary; the deliberately fail-fast tests (they re-invoke themselves as
# a child that must `error stop`) no longer spray expected error text and
# backtraces around the PASS lines, and captured output is replayed only for
# tests that truly fail. Every test runs even after a failure and the target
# exits non-zero if any test failed.
test: $(VERSION_MODULE)
	$(TEST_RUNNER) --flag "$(FFLAGS)"

# FORD HTML API documentation, rendered from the `!!` doc comments into
# build/docs (inside $(BUILD), so `clean` removes it along with everything).
# The version shown in the docs is substituted from VERSION into build/ford.md
# (generated from ford.md.in), keeping the rendered version in sync.
docs: $(VERSION_MODULE)
	mkdir -p $(BUILD)
	sed 's/@NN_VERSION@/$(VERSION_TEXT)/g' ford.md.in > $(BUILD)/ford.md
	ford $(BUILD)/ford.md

# --- Generated version module -----------------------------------------------
# src/mVersion.f90 is regenerated from VERSION whenever VERSION changes, so
# editing VERSION triggers a regeneration and a downstream fpm rebuild. The
# recipe aborts on a missing/empty VERSION, then emits a tiny module holding
# the version constant with the same FORD doc comments as before.
$(VERSION_MODULE): VERSION
	@ver='$(VERSION_TEXT)'; \
	if [ -z "$$ver" ]; then \
		echo "ERROR: VERSION file at repo root is missing or empty; cannot derive library version." >&2; \
		exit 1; \
	fi; \
	printf '%s\n' \
		'! AI Generated' \
		'! Generated from the VERSION file at build time. Do not edit by hand.' \
		'module mVersion' \
		'    !! Library version constant.' \
		'    !!' \
		'    !! Single source of truth for the library version: derived at build' \
		'    !! time from the VERSION file at the repository root. Do not edit this' \
		'    !! generated file directly; change VERSION instead.' \
		'    !!' \
		"    !! @author Fortran-Neural-Network project" \
		"    !! @version $$ver" \
		'    !! @license MIT' \
		'    implicit none' \
		'' \
		'    private' \
		'' \
		'    public :: library_version' \
		'' \
		"    character(len=*), parameter :: library_version = \"$$ver\"  !! Library version string" \
		'end module mVersion' > $@

# fpm clean operates on its own build tree; --skip avoids its interactive
# confirmation prompt so the target stays automatable. Also remove build/ (and
# thus any legacy build/generated, build/version.stamp) and the generated module
# for a full reset.
clean:
	fpm clean --skip || true
	rm -rf $(BUILD)
	rm -f $(VERSION_MODULE)
	# Remove stray compiler artifacts left at the repo root by out-of-band
	# manual gfortran runs. They are git-ignored, but a stale .mod file in
	# the working directory shadows freshly generated modules (gfortran
	# searches the CWD first), so they must not survive a clean.
	rm -f *.o *.mod *.smod *.smod95

.PHONY: release debug test docs clean
