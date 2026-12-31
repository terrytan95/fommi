package main

import (
	"strings"
	"testing"
)

func TestDesktopVersionCheck(t *testing.T) {
	if versionPatch("0.0.1") != 1 || versionPatch("0.0.65535") != 65535 {
		t.Fatal("valid version rejected")
	}
	for _, value := range []string{"", "0.0.0", "0.0.01", "0.0.+1", "0.0.65536", "0.0.2.0", "0.1.1", "v0.0.1"} {
		if versionPatch(value) != 0 {
			t.Errorf("accepted %q", value)
		}
	}
	if versionResult(0, "0.0.1") != "" || versionResult(1, "  ") != "" {
		t.Fatal("comparison without both versions")
	}
	for _, test := range []struct {
		installed   uint64
		input, want string
	}{
		{9, "MARKETING_VERSION = 0.0.10\r\n", "The entered version is newer."},
		{10, "0.0.9", "Your version is newer."},
		{16, "0.0.16", "The version numbers match."},
		{16, "0.0.16", "Versions alone can’t confirm compatibility."},
		{14, "0.0.16", "requires 0.0.15 or later"},
		{16, "0.0.15", "compare both fingerprints"},
		{9, "BUILD = 0.0.2", "Enter a version"},
		{9, "0.0.10\nhttps://example.org", "Enter a version"},
		{9, "MARKETING_VERSION = 0.0.1-beta", "Enter a version"},
	} {
		if got := versionResult(test.installed, test.input); !strings.Contains(got, test.want) {
			t.Errorf("version %d with %q: got %q, want %q", test.installed, test.input, got, test.want)
		}
	}
}
