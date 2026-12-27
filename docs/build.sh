#!/usr/bin/env bash
# Builds the manual of every module (sidera's .specs/sidera-docs.md §1),
# MODULE/manual.adoc, into build/docs/sidera-module-NAME-manual-VERSION.pdf,
# NAME being the module's directory with - for /: AsciiDoc set as a tagged
# PDF (PDF/UA-1) by aldvs, at a pinned version, in the sidera theme of
# aldvs-themes, pinned by its SHA-256.
#
#   docs/build.sh
#
# DOCS_VERSION sets the version printed in the manual (default: git
# describe). Needs Go, curl, sha256sum and unzip: aldvs is installed into
# build/tools, and the theme pack is downloaded into build/themes.
set -euo pipefail

readonly ALDVS_VERSION=v0.21.1
readonly THEME=sidera THEME_VERSION=1.1.1
readonly THEME_SHA256=85bcc4649c70ff2d8aa7269ba3b653729af48fa9a06973db0cdff66c0f90b40d
readonly THEME_URL="https://raw.githubusercontent.com/dihedron/aldvs-themes/main/themes/$THEME-$THEME_VERSION.zip"

die() {
	echo "docs: $*" >&2
	exit 1
}

repo="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo"

version="${DOCS_VERSION:-$(git describe --tags --always --dirty 2>/dev/null || echo dev)}"
version="${version#v}"
date="$(date -u +%Y-%m-%d)"

tools="$repo/build/tools"
aldvs="$tools/aldvs-$ALDVS_VERSION"
if [[ ! -x "$aldvs" ]]; then
	echo "docs: installing aldvs $ALDVS_VERSION"
	GOBIN="$tools" go install "github.com/dihedron/aldvs/cmd/aldvs@$ALDVS_VERSION"
	mv "$tools/aldvs" "$aldvs"
fi

# the pack is checked by its pinned hash, so no index on the network is trusted
themes="$repo/build/themes"
pack="$themes/$THEME-$THEME_VERSION.zip"
mkdir -p "$themes"
if [[ ! -f "$pack" ]] || ! sha256sum --status -c <<<"$THEME_SHA256  $pack"; then
	echo "docs: downloading the theme $THEME $THEME_VERSION"
	curl -fsSL --retry 5 --proto '=https' -o "$pack.part" "$THEME_URL"
	mv "$pack.part" "$pack"
fi
sha256sum --quiet -c <<<"$THEME_SHA256  $pack" || die "$pack: not the pinned theme (sha256 $THEME_SHA256)"

# the title pages take their logo from docs/common/artwork: the pack's,
# read from the checked pack (gitignored)
mkdir -p docs/common/artwork
unzip -p "$pack" images/logo.png >docs/common/artwork/logo.png

out=build/docs
mkdir -p "$out"
manuals="$(find . -name manual.adoc -not -path './build/*' -not -path './.sidera/*' | sort)"
[[ -n "$manuals" ]] || die "no manual.adoc"
for m in $manuals; do
	module="${m#./}"
	module="${module%/manual.adoc}"
	pdf="$out/sidera-module-${module//\//-}-manual-$version.pdf"
	echo "docs: $pdf"
	# aldvs reads images by a path relative to the manual, inside the repository
	artwork="$(realpath --relative-to="$(dirname "$m")" docs/common/artwork)"
	log="$("$aldvs" document compile -f pdf -O pdfua=1 --allow-parents=2 --progress=never \
		--theme-dir "$themes" --theme "$THEME@$THEME_VERSION" \
		-a revnumber="$version" -a revdate="$date" -a imagesdir="$artwork" -o "$pdf" "$m" 2>&1)" ||
		die "$m: $log"
	! grep -q 'warning:' <<<"$log" || die "$m: $(grep 'warning:' <<<"$log")"
done
