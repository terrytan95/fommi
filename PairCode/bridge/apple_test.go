//go:build darwin && cgo

package bridge

import (
	"runtime/cgo"
	"testing"
)

func TestInvalidExchange(t *testing.T) {
	h := cgo.NewHandle("other type")
	if exchange(h) != nil {
		t.Fatal("wrong type")
	}
	h.Delete()
	if exchange(h) != nil || exchange(0) != nil {
		t.Fatal("invalid handle")
	}
}
