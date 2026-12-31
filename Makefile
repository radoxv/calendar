SHELL := /bin/bash
.SHELLFLAGS := -eu -o pipefail -c
export V_C_ERROR_BUG_REPORT_DISABLED := 1

# Verified compiler baseline is pinned in .v-version and tools/v-commit.
# If bootstrapping a local compiler archive under .toolchain/v, verify its
# SHA-256 before extraction and remove .toolchain/v/AGENTS.md after unzipping.
V ?= $(or $(wildcard .toolchain/v/v),$(shell command -v v))
VLINT ?= $(shell command -v vlint)
DRIFT ?= $(shell command -v drift)
VERSION := $(shell sed -n "s/^[[:space:]]*version: '\(.*\)'[[:space:]]*$$/\1/p" v.mod)
EPOCH := $(shell git log -1 --format=%ct 2>/dev/null || date +%s)
OUT ?= .build/dist
BIN ?=
MODULE_DIRS := cron rrule
FMT_TARGETS := $(wildcard *.v) $(MODULE_DIRS) examples
VMODULES_PATH := $(shell dirname '$(CURDIR)'):$(HOME)/.vmodules
VMOD_ROOT := $(CURDIR)/.build/vmodules
VMODULES_PATH := $(VMOD_ROOT):$(VMODULES_PATH)

# calendar.v only declares constants.
COVERAGE_FILES := cron/cron.v format.v rrule/rrule.v zone.v

.PHONY: vmod-shim test coverage test-tools fmt vet lsan tsan check-ci lint check-imports check-docs ext-probe drift-check drift-gate bridge-provenance check package clean

vmod-shim:
	@mkdir -p '$(VMOD_ROOT)'
	@ln -sfn '$(CURDIR)' '$(VMOD_ROOT)/calendar'

test: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/test.py

coverage: vmod-shim
	rm -rf -- .build/cover
	mkdir -p .build/cover
	V_C_ERROR_BUG_REPORT_DISABLED=1 VMODULES='$(VMODULES_PATH)' '$(V)' -coverage .build/cover test $(wildcard *_test.v) $(MODULE_DIRS)
	'$(V)' cover --json .build/cover/report.json .build/cover
	@expected=(); for file in $(COVERAGE_FILES); do \
		path=$$(realpath -e -- "$$file"); expected+=(--expect "$$path"); \
	done; python3 tools/check_v_coverage.py .build/cover/report.json --fail-under 85 "$${expected[@]}"

test-tools:
	python3 -m unittest -v tools/test_compile_zone.py

fmt:
	'$(V)' fmt -verify $(FMT_TARGETS)

vet: vmod-shim
	@out=$$(VMODULES='$(VMODULES_PATH)' '$(V)' vet $(FMT_TARGETS) 2>&1); \
	if [ -n "$$out" ]; then echo "$$out" >&2; exit 1; fi

# Compile and run every module test binary AND public example directly under
# -gc none + ASan/LSan/UBSan to verify 0 leaks without instrumenting vtest.
lsan: vmod-shim
	@mkdir -p .build/lsan
	@mapfile -t test_files < <(find . \( -path './tools' -o -path './.build' -o -path './.vendor' -o -path './.drift*' -o -path './.toolchain' \) -prune -o -type f -name '*_test.v' -print | sed 's|^\./||' | sort); \
	if [ "$${#test_files[@]}" -eq 0 ]; then echo "no *_test.v files found" >&2; exit 1; fi; \
	for f in "$${test_files[@]}"; do \
		slug="$${f%.v}"; \
		slug="$${slug//\//_}"; \
		out=".build/lsan/$$slug"; \
		echo "[lsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -skip-running -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined' -o "$$out" "$$f"; \
		ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 LSAN_OPTIONS=exitcode=23 \
		UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$$out"; \
	done
	@shopt -s nullglob; examples=(examples/*/main.v); \
	if [ "$${#examples[@]}" -eq 0 ]; then echo "no examples/*/main.v files found" >&2; exit 1; fi; \
	for f in "$${examples[@]}"; do \
		dir="$${f%/main.v}"; \
		out=".build/lsan/$${dir//\//_}"; \
		echo "[lsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined' -o "$$out" "$$dir"; \
		ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 LSAN_OPTIONS=exitcode=23 \
		UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$$out" >/dev/null; \
	done


TSAN_TESTS := calendar_test.v cron/cron_test.v rrule/rrule_test.v

tsan: vmod-shim
	@mkdir -p .build/tsan
	@for f in $(TSAN_TESTS); do \
		slug="$${f%.v}"; \
		out=".build/tsan/$${slug//\//_}"; \
		echo "[tsan] $$f"; \
		VMODULES='$(VMODULES_PATH)' '$(V)' -nocache -skip-running -gc none -cc gcc -cflags '-O1 -g -fno-omit-frame-pointer -fsanitize=thread' -o "$$out" "$$f"; \
		TSAN_OPTIONS=halt_on_error=1:second_deadlock_stack=1 setarch "$$(uname -m)" -R "$$out"; \
	done

# Verify an isolated external VMODULES consumer can import calendar, calendar.cron,
# and calendar.rrule, compile AND execute cleanly under both default GC and -gc none + ASan/LSan/UBSan.
ext-probe: vmod-shim
	@tmp=$$(mktemp -d); \
	trap 'rm -rf "$$tmp"' EXIT; \
	printf 'module main\nimport base.clock as bclock\nimport base.errors\nimport calendar\nimport calendar.cron\nimport calendar.rrule\nimport tasks.schedule\nfn probe() ! {\n\t_ = calendar.version\n\tmut trs := []calendar.ZoneTransition{len: 2}\n\tdefer { unsafe { trs.free() } }\n\ttrs[0] = calendar.ZoneTransition{\n\t\tutc_sec: 1774746000\n\t\told_offset_sec: 3600\n\t\tnew_offset_sec: 7200\n\t}\n\ttrs[1] = calendar.ZoneTransition{\n\t\tutc_sec: 1792890000\n\t\told_offset_sec: 7200\n\t\tnew_offset_sec: 3600\n\t}\n\tmut z := calendar.new_zone_table('\''Europe/Rome'\'', '\''2026a'\'', 1767225600, 1798761600, 3600, trs)!\n\tdefer { z.destroy() }\n\tblob := z.encode()!\n\tdefer { unsafe { blob.free() } }\n\tdig := z.digest()\n\tmut dig_slice := []u8{len: 32}\n\tdefer { unsafe { dig_slice.free() } }\n\tfor i in 0 .. 32 {\n\t\tdig_slice[i] = dig[i]\n\t}\n\tmut z2 := calendar.open_zone_table(blob, dig_slice, 4)!\n\tdefer { z2.destroy() }\n\th := cron.Horizon{\n\t\tfrom_utc: 1767225600\n\t\tuntil_utc: 1798761600\n\t\tmax_transitions: 4\n\t\tmax_candidates: 400\n\t}\n\tmut bs := cron.compile('\''30 2 29 3 *'\'', &z2, h, schedule.DstPolicy.shift_forward_and_first_ambiguous)!\n\tdefer { bs.destroy() }\n\tafter := bclock.parse('\''2026-03-29T00:00:00Z'\'')!\n\tnext_ts := bs.next_after(after)!\n\tassert next_ts.unix_seconds() == 1774747800\n\tassert next_ts.offset_minutes() == 120\n\trep := cron.first_divergence('\''0 9 * * *'\'', &z, &z2, h, schedule.DstPolicy.shift_forward_and_first_ambiguous, after, 5)!\n\tassert rep.status == .agreed && rep.checked_count == 5\n\trh := rrule.Horizon{\n\t\tfrom_utc: 1767225600\n\t\tuntil_utc: 1798761600\n\t\tmax_transitions: 4\n\t\tmax_candidates: 64\n\t}\n\tdtstart := bclock.parse('\''2026-01-31T09:00:00+01:00'\'')!\n\tmut br := rrule.compile('\''FREQ=MONTHLY;BYMONTHDAY=31'\'', dtstart, &z2, rh, schedule.DstPolicy.shift_forward_and_first_ambiguous)!\n\tdefer { br.destroy() }\n\tmar31 := br.next_after(dtstart)!\n\tassert mar31.unix_seconds() == 1774940400 && mar31.offset_minutes() == 120\n\tmut ex_inst := []bclock.Timestamp{len: 1}\n\tdefer { unsafe { ex_inst.free() } }\n\tex_inst[0] = mar31\n\tempty_dates := []rrule.CivilDate{}\n\tmut ex := rrule.new_exdate_set(ex_inst, empty_dates)!\n\tdefer { ex.destroy() }\n\tmut br_ex := rrule.compile_with_exdates('\''FREQ=MONTHLY;BYMONTHDAY=31'\'', dtstart, &ex, &z2, rh, schedule.DstPolicy.shift_forward_and_first_ambiguous)!\n\tdefer { br_ex.destroy() }\n\tmay31 := br_ex.next_after(dtstart)!\n\tassert may31.unix_seconds() == 1780210800 && may31.offset_minutes() == 120\n}\nfn main() {\n\tprobe() or {\n\t\terrors.destroy_error(err)\n\t\texit(1)\n\t}\n}\n' > "$$tmp/ext_probe.v"; \
	(cd "$$tmp" && VMODULES='$(VMODULES_PATH)' '$(V)' -W -o "$$tmp/ext_gc" "$$tmp/ext_probe.v" && "$$tmp/ext_gc"); \
	(cd "$$tmp" && VMODULES='$(VMODULES_PATH)' '$(V)' -W -nocache -gc none -cc gcc -cflags '-O0 -fsanitize=address,leak,undefined' -o "$$tmp/ext_lsan" "$$tmp/ext_probe.v" && \
	ASAN_OPTIONS=detect_leaks=1:halt_on_error=1 LSAN_OPTIONS=exitcode=23 UBSAN_OPTIONS=halt_on_error=1:print_stacktrace=1 "$$tmp/ext_lsan")

lint:
	@test -n '$(VLINT)' || { echo 'vlint not found in PATH' >&2; exit 2; }
	'$(VLINT)' check-config --config vlint.toml .
	'$(VLINT)' --config vlint.toml --fail-on-warn --check-suppressions .

check-imports:
	python3 tools/check_imports.py

check-docs: vmod-shim
	V='$(V)' VMODULES='$(VMODULES_PATH)' python3 tools/check_docs.py --check-snippets

drift-check:
	@test -n '$(DRIFT)' || { echo 'drift not found in PATH' >&2; exit 2; }
	'$(DRIFT)' check .drift

drift-gate: bridge-provenance vmod-shim
	@test -n '$(DRIFT)' || { echo 'drift not found in PATH' >&2; exit 2; }
	@rm -rf .build/events .build/mut-events .build/resolved
	@mkdir -p .build/resolved .build/events .build/mut-events
	'$(DRIFT)' show .drift/contracts --as json --out .build/resolved >/dev/null
	'$(DRIFT)' mutants .drift/contracts --out .build/mutants.json >/dev/null
	VJOBS=1 VMODULES='$(VMODULES_PATH):$(CURDIR)/tools/drift/bridges' DRIFT_CLI='$(DRIFT)' \
		DRIFT_RESOLVED=.build/resolved DRIFT_EVENTS=.build/events \
		DRIFT_MUTANTS=.build/mutants.json DRIFT_MUTATION_EVENTS=.build/mut-events \
		'$(V)' -W -gc none test tools/drift/tests
	'$(DRIFT)' gate .drift/contracts --events .build/events \
		--mutants .build/mutants.json --mutation-events .build/mut-events --explain

bridge-provenance:
	sha256sum -c --quiet tools/drift/bridges/drift_v/PROVENANCE.sha256

check: check-imports check-docs ext-probe fmt vet test test-tools lsan lint drift-check drift-gate bridge-provenance

check-ci: check tsan

package:
	tools/package.sh calendar '$(VERSION)' '$(EPOCH)' '$(OUT)' $(if $(BIN),'$(BIN)')

clean:
	rm -rf .build dist
