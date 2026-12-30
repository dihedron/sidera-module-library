#!/bin/sh
# preflight-modules.sh SIDERA MODULE...: course preflight of modules that have no course.
# A course that only loads one shows what sidera would refuse in it, for whoever loads it.
set -eu
sidera=$1
shift
mkdir -p build
for module; do
	# the first name that a course can load
	name=$(sed -n -e 's/^def \([A-Za-z][A-Za-z0-9_]*\)(.*/\1/p' -e 's/^\([A-Za-z][A-Za-z0-9_]*\) = .*/\1/p' "$module" |
		grep -vx -e REQUIRES -e TOOLS -e PARAMS | sed -n 1p)
	cat >build/preflight.star <<END
"""Loads a module, for its preflight."""

load("//${module#./}", LOADED = "$name")

REQUIRES = requires(sidera = "[0.18.0,)")

def main(ctx):
    print(LOADED)
END
	"$sidera" course preflight build/preflight.star >/dev/null || {
		echo "preflight failed: $module"
		exit 1
	}
done
echo "preflight: $# modules without a course ok"
