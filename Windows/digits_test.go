package main

import (
	"net"
	"slices"
	"testing"
	"time"

	"github.com/terrytan95/fommi/paircode"
	"github.com/terrytan95/fommi/windows/internal/session"
)

func TestMatchCodePeerBeforeAuthentication(t *testing.T) {
	pin := session.Fingerprint{1}
	previous := computer{Name: "Workstation", Nickname: "Studio", Pin: &pin,
		Addresses: []string{"studio.local", "100.64.1.1"}, Picture: session.Picture{Resolution: "hd", Rate: 60}}
	records := []computer{previous}
	idx, linked, err := matchCodePeer(records, "192.168.0.10", pin)
	if err != nil || idx != 0 || linked.Nickname != previous.Nickname || linked.Picture != previous.Picture ||
		!slices.Equal(linked.Addresses, []string{"192.168.0.10", "studio.local", "100.64.1.1"}) {
		t.Error("same certificate on a new address must reuse the saved computer and settings")
	}
	if len(records[0].Addresses) != 2 {
		t.Error("checking a candidate modified the vault")
	}
	if _, _, err = matchCodePeer(records, "studio.local", session.Fingerprint{2}); err == nil {
		t.Error("changed certificate")
	}
	records = append(records, computer{Addresses: []string{"192.168.0.10"}})
	if _, _, err = matchCodePeer(records, "192.168.0.10", pin); err == nil {
		t.Error("ambiguous record")
	}
	records = records[:1]
	records[0].Addresses = []string{"a", "b", "c", "d", "e", "f", "g", "h"}
	if _, _, err = matchCodePeer(records, "i", pin); err == nil {
		t.Error("full address list")
	}
	if _, known, err := matchCodePeer(records, "c", pin); err != nil || len(known.Addresses) != 8 {
		t.Error("existing address rejected")
	}
}

func TestNearbyAddress(t *testing.T) {
	v4 := net.ParseIP("192.168.1.3")
	ula := net.ParseIP("fd00::7")
	if a := nearbyAddress([]net.IP{ula, v4}); a != v4.String() {
		t.Error("prefer a private IPv4 route on dual stack")
	}
	if a := nearbyAddress([]net.IP{net.ParseIP("fe80::2"), ula}); a != ula.String() {
		t.Error("allow ULA when IPv4 is absent")
	}
	if a := nearbyAddress([]net.IP{net.ParseIP("203.0.113.8")}); a != "" {
		t.Error("public address")
	}
}

func TestRotatingCode(t *testing.T) {
	now := time.Now()
	var c rotatingCode
	if !c.refresh(now) || !paircode.Valid(c.value) {
		t.Fatal("generation")
	}
	if c.remaining(now) != 60 || c.remaining(now.Add(time.Millisecond)) != 60 || c.remaining(now.Add(time.Minute-time.Millisecond)) != 1 {
		t.Error("expected countdown from 60 to 1")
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
