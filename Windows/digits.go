package main

import (
	"crypto/rand"
	"fmt"
	"math/big"
	"time"
)

// Owned by the window thread, including across network callbacks.
type rotatingCode struct {
	value           string
	expires, closes time.Time
	attempts        int
}

func (c *rotatingCode) refresh(now time.Time) bool {
	if c.closes.IsZero() {
		c.closes = now.Add(5 * time.Minute)
	}
	if !now.Before(c.closes) {
		return false
	}
	if !now.Before(c.expires) {
		if c.attempts >= 5 {
			return false
		}
		old := c.value
		for c.value == old {
			n, err := rand.Int(rand.Reader, big.NewInt(1000000))
			if err != nil {
				return false
			}
			c.value = fmt.Sprintf("%06d", n.Int64())
		}
		c.expires = now.Add(time.Minute)
		if c.closes.Before(c.expires) {
			c.expires = c.closes
		}
	}
	return true
}

func (c *rotatingCode) reserve(now time.Time) (string, time.Time) {
	if !now.Before(c.expires) || c.attempts >= 5 {
		return "", time.Time{}
	}
	c.attempts++
	return c.value, c.expires
}

func (c *rotatingCode) consume(expiry, now time.Time) bool {
	if c.value == "" || !now.Before(expiry) || !expiry.Equal(c.expires) {
		return false
	}
	c.value = ""
	c.expires = time.Time{}
	c.closes = now
	return true
}
