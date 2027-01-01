package main

import (
	"context"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"strconv"
	"sync/atomic"
	"testing"
	"time"

	"tailscale.com/ipn/ipnstate"
	"tailscale.com/types/key"
)

func TestOnlySelectedDesktopInBoundAccount(t *testing.T) {
	ip := netip.MustParseAddr("100.65.0.2")
	peer := &ipnstate.PeerStatus{ID: "desktop", OS: "macOS", Online: true, TailscaleIPs: []netip.Addr{ip}}
	s := &ipnstate.Status{
		BackendState: "Running", CurrentTailnet: &ipnstate.TailnetStatus{StableID: "net1"},
		Self: &ipnstate.PeerStatus{ID: "self", UserID: 2},
		Peer: map[key.NodePublic]*ipnstate.PeerStatus{{}: peer},
	}
	const binding = "embedded:net1:2:self"
	visible := func() bool { return visiblePeer(s, binding, "desktop", ip) }
	if !visible() || visiblePeer(s, binding, "other", ip) || visiblePeer(s, binding, "desktop", ip.Next()) {
		t.Fatal("wrong device scope")
	}
	for _, change := range []func(){
		func() { s.Self.ID = "other" }, func() { s.Self.UserID++ }, func() { s.CurrentTailnet.StableID = "net2" },
		func() { s.BackendState = "NeedsLogin" }, func() { peer.Online = false }, func() { peer.OS = "iOS" },
	} {
		change()
		if visible() {
			t.Error("stale or ineligible peer accepted")
		}
		s.Self.ID, s.Self.UserID, s.CurrentTailnet.StableID, s.BackendState, peer.Online, peer.OS = "self", 2, "net1", "Running", true, "macOS"
	}
	for _, invalid := range []string{"192.168.1.1", "127.0.0.1", "100.100.100.100", "fd7a:115c:a1e0::53", "::ffff:100.65.0.2"} {
		ip = netip.MustParseAddr(invalid)
		peer.TailscaleIPs[0] = ip
		if visible() {
			t.Errorf("unexpected address %s", invalid)
		}
	}
}

// The Swift interop test supplies its loopback-only TLS listener.
func TestRelayToAppleHost(t *testing.T) {
	raw := os.Getenv("FOMMI_TEST_RELAY_PORT")
	if raw == "" {
		t.Skip("needs the Swift peer")
	}
	port, err := strconv.ParseUint(raw, 10, 16)
	if err != nil || port == 0 {
		t.Fatal("invalid port")
	}
	var token [32]byte
	for i := range token {
		token[i] = byte(i)
	}
	var control net.Addr
	local, err := relay(token, func(ctx context.Context) (net.Conn, error) {
		var d net.Dialer
		conn, err := d.DialContext(ctx, "tcp4", net.JoinHostPort("127.0.0.1", raw))
		if err == nil {
			control = conn.LocalAddr()
		}
		return conn, err
	}, func(ctx context.Context) (net.Conn, error) {
		return pairedMedia(net.ListenPacket, control, netip.MustParseAddrPort("127.0.0.1:"+raw))
	})
	if err != nil {
		t.Fatal(err)
	}
	fmt.Println(local)
	_, _ = io.Copy(io.Discard, os.Stdin)
}

func TestPairedMediaPinsBothEndpoints(t *testing.T) {
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	open := func() *net.UDPConn {
		conn, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { conn.Close() })
		return conn
	}
	host, other := open(), open()
	media, err := pairedMedia(net.ListenPacket, listener.Addr(), host.LocalAddr().(*net.UDPAddr).AddrPort())
	if err != nil {
		t.Fatal(err)
	}
	defer media.Close()
	if media.LocalAddr().String() != listener.Addr().String() {
		t.Fatal("mismatched media port")
	}
	deadline := time.Now().Add(2 * time.Second)
	media.SetDeadline(deadline)
	host.SetDeadline(deadline)
	if _, err = media.Write([]byte("one")); err != nil {
		t.Fatal(err)
	}
	var buf [32]byte
	n, src, err := host.ReadFromUDP(buf[:])
	if err != nil || string(buf[:n]) != "one" || src.String() != listener.Addr().String() {
		t.Fatal("wrong destination", err)
	}
	other.WriteToUDP([]byte("wrong"), src)
	host.WriteToUDP([]byte("two"), src)
	n, err = media.Read(buf[:])
	if err != nil || string(buf[:n]) != "two" {
		t.Fatal("wrong peer", err)
	}
}

func TestSingleUseLocalRelay(t *testing.T) {
	for _, allow := range []bool{false, true} {
		local, peer := net.Pipe()
		defer peer.Close()
		defer local.Close()
		var calls atomic.Int32
		var token [32]byte
		token[0] = 9
		port, err := relay(token, func(context.Context) (net.Conn, error) { calls.Add(1); return local, nil })
		if err != nil {
			t.Fatal(err)
		}
		dst := netip.AddrPortFrom(netip.MustParseAddr("127.0.0.1"), port).String()
		c, err := net.DialTimeout("tcp4", dst, time.Second)
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		deadline := time.Now().Add(3 * time.Second)
		c.SetDeadline(deadline)
		peer.SetDeadline(deadline)
		if !allow {
			token[0]++
		}
		if _, err = c.Write(token[:]); err != nil {
			t.Fatal(err)
		}
		b := make([]byte, 4)
		if !allow {
			if n, e := c.Read(b); n != 0 || e == nil || calls.Load() != 0 {
				t.Fatal("invalid ticket opened remote connection")
			}
			continue
		}
		if _, err = c.Write([]byte("ping")); err != nil {
			t.Fatal(err)
		}
		if _, err = io.ReadFull(peer, b); err != nil || string(b) != "ping" {
			t.Fatalf("forward: %v", err)
		}
		if _, err = peer.Write([]byte("pong")); err != nil {
			t.Fatal(err)
		}
		if _, err = io.ReadFull(c, b); err != nil || string(b) != "pong" || calls.Load() != 1 {
			t.Fatalf("reply: %v", err)
		}
		if again, e := net.DialTimeout("tcp4", dst, time.Second); e == nil {
			again.Close()
			t.Fatal("relay reused")
		}
	}
}

func TestMediaBoundToLoopbackPeerAndParent(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	loop := net.IPv4(127, 0, 0, 1)
	listen := func() *net.UDPConn {
		c, e := net.ListenUDP("udp4", &net.UDPAddr{IP: loop})
		if e != nil {
			t.Fatal(e)
		}
		return c
	}
	src, other, reserve := listen(), listen(), listen()
	defer src.Close()
	defer other.Close()
	dst := reserve.LocalAddr().(*net.UDPAddr)
	reserve.Close()
	addr := func(port int) *net.TCPAddr { return &net.TCPAddr{IP: loop, Port: port} }
	client, server := net.Pipe()
	defer client.Close()
	defer server.Close()
	done := make(chan struct{})
	go func() {
		defer close(done)
		relayMedia(ctx, addr(dst.Port), addr(src.LocalAddr().(*net.UDPAddr).Port), func(context.Context) (net.Conn, error) { return client, nil })
	}()
	deadline := time.Now().Add(3 * time.Second)
	server.SetDeadline(deadline)
	src.SetDeadline(deadline)
	go func() {
		for time.Now().Before(deadline) {
			other.WriteToUDP([]byte("bad"), dst)
			src.WriteToUDP(make([]byte, 2049), dst)
			src.WriteToUDP(make([]byte, 2048), dst)
			select {
			case <-ctx.Done():
				return
			case <-time.After(10 * time.Millisecond):
			}
		}
	}()
	var b [2049]byte
	if n, err := server.Read(b[:]); err != nil || n != 2048 {
		t.Fatal("forward size", n, err)
	}
	if _, err := server.Write(b[:]); err != nil {
		t.Fatal(err)
	}
	if _, err := server.Write(b[:2048]); err != nil {
		t.Fatal(err)
	}
	if n, err := src.Read(b[:]); err != nil || n != 2048 {
		t.Fatal("reply size", n, err)
	}
	cancel()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		t.Fatal("relay survived TCP cancellation")
	}
}

func TestIdleRelayClosesBothEnds(t *testing.T) {
	a, b := net.Pipe()
	c, d := net.Pipe()
	defer a.Close()
	defer d.Close()
	go forward(b, c, 50*time.Millisecond)
	for _, peer := range []net.Conn{a, d} {
		peer.SetReadDeadline(time.Now().Add(time.Second))
		if _, err := peer.Read(make([]byte, 1)); err != io.EOF {
			t.Fatal(err)
		}
	}
}
