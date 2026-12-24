#!/bin/sh
#
# Raise Go modules in the k3s checkout in the current directory to fixed releases, and never
# lower one: later k3s releases already carry some of them at newer versions than the floors
# core/k3s/Makefile sets, and the build would otherwise take them back down.
#
#   raise-modules.sh "<path>=<path>@<version> ..." "<path>@<version> ..."
#
# The first list sets replace directives. Each is set unless the module's version in the build,
# its replacement if it has one and its requirement if not, already meets it. The second is for
# go get. Each is taken unless the module is required at that version or newer already, or not
# required at all (go mod tidy would drop it again).
#
# Run with GOTOOLCHAIN=local and GOFLAGS=-mod=mod, as the Makefile's GOMOD step exports them.
set -eu

# $1 is $2 or newer
meets() {
    [ "$(printf '%s\n' "$1" "$2" | sort -V | tail -1)" = "$1" ]
}

edits=
for r in $1; do
    path=${r%%=*}
    want=${r##*@}
    have=$(go list -m -f '{{if .Replace}}{{.Replace.Version}}{{else}}{{.Version}}{{end}}' "$path" 2>/dev/null || true)
    if [ -n "$have" ] && meets "$have" "$want"; then
        echo "  $path: $have already meets $want"
    else
        edits="$edits -replace $r"
    fi
done

gets=
for g in $2; do
    path=${g%@*}
    want=${g#*@}
    have=$(go list -m -f '{{.Version}}' "$path" 2>/dev/null || true)
    if [ -z "$have" ]; then
        echo "  $path: not required, skipped"
    elif meets "$have" "$want"; then
        echo "  $path: $have already meets $want"
    else
        gets="$gets $g"
    fi
done

[ -z "$edits" ] || go mod edit $edits
[ -z "$gets" ] || go get $gets
go mod tidy
