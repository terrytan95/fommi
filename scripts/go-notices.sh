#!/bin/bash
# Include only dependency modules linked for this platform.
set -euo pipefail
echo "Go runtime"
goroot=$(go env GOROOT)
if [[ -f "$goroot/LICENSE" ]]; then cat "$goroot/LICENSE"; else cat "$goroot/../LICENSE"; fi
go list -mod=readonly -deps -f '{{with .Module}}{{if and (not .Main) (ne .Path "github.com/terrytan95/fommi/paircode")}}{{.Path}} {{.Version}}|{{.Dir}}{{end}}{{end}}' "$@" |
    LC_ALL=C sort -u | while IFS='|' read -r name dir; do
        [[ -n "$name" ]] || continue
        printf '\n\n%s\n' "$name"
        cat "$dir"/LICENSE*
        if [[ -f "$dir/NOTICE" ]]; then cat "$dir/NOTICE"; fi
    done
