package main

import (
	"context"
	"sync"
	"sync/atomic"
)

type uiQueue struct {
	mu       sync.Mutex
	reserved chan struct{}
	work     chan func()
}

func newUIQueue(size int) *uiQueue {
	return &uiQueue{reserved: make(chan struct{}, size), work: make(chan func(), size)}
}

func (q *uiQueue) post(done <-chan struct{}, notify func() bool, f func()) bool {
	select {
	case <-done:
		return false
	case q.reserved <- struct{}{}:
	}
	q.mu.Lock()
	defer q.mu.Unlock()
	select {
	case <-done:
		<-q.reserved
		return false
	default:
	}
	// PostMessage is asynchronous. Dispatch cannot race publication.
	if !notify() {
		<-q.reserved
		return false
	}
	q.work <- f
	return true
}

func (q *uiQueue) dispatch() {
	q.mu.Lock()
	select {
	case f := <-q.work:
		<-q.reserved
		q.mu.Unlock()
		f()
	default:
		q.mu.Unlock()
	}
}

func runOnUI(ctx context.Context, done <-chan struct{}, post func(func()) bool, work func()) bool {
	var claimed atomic.Bool
	result := make(chan bool, 1)
	if !post(func() {
		if claimed.Swap(true) {
			return
		}
		if ctx.Err() != nil {
			result <- false
			return
		}
		work()
		result <- true
	}) {
		return false
	}
	select {
	case ok := <-result:
		return ok
	case <-ctx.Done():
	case <-done:
	}
	// Once execution starts the UI owns the resource. Wait for its result.
	if !claimed.Swap(true) {
		return false
	}
	return <-result
}
