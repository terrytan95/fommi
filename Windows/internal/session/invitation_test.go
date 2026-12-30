package session

import (
	"context"
	"crypto/tls"
	"net"
	"net/netip"
	"testing"
	"time"
)

func TestSingleRedemptionWithOverlappingCandidates(t *testing.T) {
	host, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	client, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	invite, err := NewInvitation(host, "Test PC", []netip.Addr{netip.MustParseAddr("192.168.1.25")})
	if err != nil {
		t.Fatal(err)
	}
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	finished := make(chan error, 1)
	go func() { finished <- invite.Serve(ctx, l, host) }()
	digest := host.Fingerprint()
	cfg, err := client.config(false, &digest)
	if err != nil {
		t.Fatal(err)
	}
	dial := func() *tls.Conn {
		d := tls.Dialer{Config: cfg}
		c, err := d.DialContext(ctx, "tcp", l.Addr().String())
		if err != nil {
			t.Fatal(err)
		}
		deadline, _ := ctx.Deadline()
		c.SetDeadline(deadline)
		t.Cleanup(func() { c.Close() })
		return c.(*tls.Conn)
	}
	// Keep the prior TLS connection open while two scans redeem the same code.
	earlier := dial()
	a, b := dial(), dial()
	complete := make(chan bool, 2)
	for _, c := range []*tls.Conn{a, b} {
		go func() {
			if err := send(c, packet{Type: "pair", Ticket: invite.ticket[:]}, nil); err != nil {
				complete <- false
				return
			}
			reply, err := read(c)
			complete <- err == nil && reply.Type == "paired"
		}()
	}
	if first, second := <-complete, <-complete; first == second {
		t.Fatalf("want one successful pairing, got %v/%v", first, second)
	}
	if err = <-finished; err != nil {
		t.Fatal(err)
	}
	if _, err = read(earlier); err == nil {
		t.Fatal("unrelated candidate received a reply")
	}
}
