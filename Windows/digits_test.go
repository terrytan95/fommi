package main

import (
	"github.com/terrytan95/fommi/paircode"
	"testing"
	"time"
)

func TestRotatingCode(t *testing.T) {
	now := time.Now()
	var c rotatingCode
	if !c.refresh(now) || !paircode.Valid(c.value) {
		t.Fatal("generation")
	}
	value, original := c.reserve(now)
	if !c.refresh(original) || c.value == value || c.consume(original, original) {
		t.Fatal("rotation")
	}
	_, current := c.reserve(original)
	if !c.consume(current, original) || c.consume(current, original) || c.refresh(original) {
		t.Fatal("consumption")
	}
	c = rotatingCode{}
	c.refresh(now)
	for i := range 5 {
		if !c.refresh(now) {
			t.Fatal("early close")
		}
		if s, _ := c.reserve(now); s == "" {
			t.Fatal("failed reservation", i)
		}
		now = now.Add(5 * time.Second)
	}
	if s, _ := c.reserve(now); s != "" || c.refresh(now.Add(time.Minute)) {
		t.Fatal("attempt budget")
	}
	c = rotatingCode{}
	c.refresh(now)
	if c.refresh(now.Add(5 * time.Minute)) {
		t.Fatal("lifetime")
	}
}
