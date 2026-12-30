package paircode

import (
	"bytes"
	"testing"
)

func TestCode(t *testing.T) {
	for _, code := range []string{"12345", "1234567", "123４56", "+00001", " 12345", "1 2345"} {
		if Valid(code) {
			t.Fatal("accepted invalid digits")
		}
	}
	host := bytes.Repeat([]byte{1}, 32)
	peer := bytes.Repeat([]byte{2}, 32)
	other := bytes.Repeat([]byte{3}, 32)
	const good = "001234"
	if _, _, err := Start(good, host, host); err == nil {
		t.Fatal("self")
	}
	if _, _, err := Respond(good, host, peer, []byte{1}); err == nil {
		t.Fatal("malformed")
	}
	for _, v := range []struct {
		name, code string
		h, c       []byte
	}{{"match", good, host, peer}, {"wrong", "909090", host, peer},
		{"changedHost", good, other, peer}, {"changedController", good, host, other}} {
		t.Run(v.name, func(t *testing.T) {
			viewer, one, err := Start(v.code, host, peer)
			if err != nil {
				t.Fatal(err)
			}
			defer viewer.Close()
			server, two, err := Respond(good, v.h, v.c, one)
			if err != nil {
				t.Fatal(err)
			}
			defer server.Close()
			three, err := viewer.Finish(two)
			if v.name != "match" {
				if err == nil || len(three) != 0 {
					t.Fatal("unverified host")
				}
				return
			}
			if err != nil {
				t.Fatal(err)
			}
			if _, err = server.Finish(three); err != nil {
				t.Fatal(err)
			}
			if _, err = server.Finish(three); err == nil {
				t.Fatal("replay")
			}
		})
	}
}
