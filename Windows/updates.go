package main

import (
	"strconv"
	"strings"
)

// Match scripts/version.sh. Zero means missing or invalid metadata.
func versionPatch(version string) uint64 {
	patch, err := strconv.ParseUint(strings.TrimPrefix(version, "0.0."), 10, 16)
	if err != nil || version != "0.0."+strconv.FormatUint(patch, 10) {
		return 0
	}
	return patch
}

func versionResult(installed uint64, input string) string {
	line := strings.TrimSpace(input)
	if line == "" || installed == 0 {
		return ""
	}
	other := versionPatch(strings.TrimPrefix(line, "MARKETING_VERSION = "))
	if other == 0 {
		return tr("Enter a version from 0.0.1 to 0.0.65535.")
	}
	status := tr("The version numbers match.")
	if other > installed {
		status = tr("The entered version is newer.")
	} else if other < installed {
		status = tr("Your version is newer. Avoid downgrading.")
	}
	hint := tr("Versions alone can’t confirm compatibility. Follow the prompts on both devices.")
	if lower := min(installed, other); lower < 15 {
		hint = tr("Long-term trust with a pairing code requires 0.0.15 or later on both devices.")
	} else if lower == 15 {
		hint = tr("When pairing for long-term trust with 0.0.15, compare both fingerprints.")
	}
	return status + " " + hint
}
