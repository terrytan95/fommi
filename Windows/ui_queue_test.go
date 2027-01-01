package main

import (
	"context"
	"testing"
)

func TestFailedPostIsNeverDispatched(t *testing.T) {
	q := newUIQueue(1)
	var ran bool
	if q.post(nil, func() bool { return false }, func() { t.Fatal("stale") }) {
		t.Fatal("posted")
	}
	if !q.post(nil, func() bool { return true }, func() { ran = true }) {
		t.Fatal("not posted")
	}
	q.dispatch()
	if !ran {
		t.Fatal("lost subsequent task")
	}
}

func TestCancelUI(t *testing.T) {
	for _, before := range []bool{true, false} {
		ctx, cancel := context.WithCancel(context.Background())
		tasks := make(chan func(), 1)
		result := make(chan bool, 1)
		ran := false
		go func() {
			result <- runOnUI(ctx, nil, func(f func()) bool { tasks <- f; return true }, func() { cancel(); ran = true })
		}()
		f := <-tasks
		if before {
			cancel()
		}
		f()
		if <-result != ran || ran == before {
			t.Fatal("ownership mismatch")
		}
		cancel()
	}
}
