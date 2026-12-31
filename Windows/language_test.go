package main

import (
	"go/ast"
	"go/parser"
	"go/token"
	"path/filepath"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"testing"
)

func TestLanguagePreferences(t *testing.T) {
	for id, want := range map[uint16]string{0x0804: "zh-Hans", 0x1004: "zh-Hans", 0x0404: "zh-Hant", 0x0c04: "zh-Hant", 0x1404: "zh-Hant", 0x0409: "en"} {
		if preferredLanguage("", id) != want || preferredLanguage("en", id) != "en" {
			t.Errorf("unexpected language for %x", id)
		}
	}
	saved := language
	defer func() { language = saved }()
	formats := regexp.MustCompile(`%(?:\.[0-9]+)?[sdvf]`)
	for key, translations := range labels {
		for i, candidate := range translations {
			language = languageIDs[i+1]
			if candidate == "" || tr(key) != candidate ||
				!slices.Equal(formats.FindAllString(key, -1), formats.FindAllString(candidate, -1)) {
				t.Errorf("invalid translation for %q", key)
			}
		}
	}
	files, err := filepath.Glob("*_windows.go")
	if err != nil || len(files) == 0 {
		t.Fatal("missing Windows sources", err)
	}
	for _, file := range append(files, "updates.go") {
		src, err := parser.ParseFile(token.NewFileSet(), file, nil, 0)
		if err != nil {
			t.Fatal(err)
		}
		ast.Inspect(src, func(node ast.Node) bool {
			call, ok := node.(*ast.CallExpr)
			if !ok || len(call.Args) == 0 {
				return true
			}
			id, ok := call.Fun.(*ast.Ident)
			if !ok || !slices.Contains([]string{"tr", "label", "button"}, id.Name) {
				return true
			}
			key, ok := call.Args[0].(*ast.BasicLit)
			if !ok || key.Kind != token.STRING {
				return true
			}
			value, err := strconv.Unquote(key.Value)
			if _, found := labels[value]; !found || err != nil || strings.TrimSpace(value) == "" {
				t.Errorf("%s missing translation %q", file, value)
			}
			return true
		})
	}
}
