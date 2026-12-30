package main

import (
	"context"
	"crypto/subtle"
	"io"
	"net"
	"net/netip"
	"slices"
	"strings"
	"time"

	"tailscale.com/ipn/ipnstate"
	"tailscale.com/net/tsaddr"
)

const sessionPort = 49271

// Only the selected desktop on the bound tailnet can receive a connection.
// The local socket supplies no destination and carries only Fommi TLS bytes.
func visiblePeer(s *ipnstate.Status, binding, id string, ip netip.Addr) bool {
	if binding == "" || scope(s) != binding || id == "" || ip.Is4In6() || !tsaddr.IsTailscaleIP(ip) ||
		ip.Zone() != "" || ip == tsaddr.TailscaleServiceIP() || ip == tsaddr.TailscaleServiceIPv6() {
		return false
	}
	for _, p := range s.Peer {
		if p != nil && p.Online && string(p.ID) == id && p.ID != s.Self.ID && slices.Contains(p.TailscaleIPs, ip) {
			switch strings.ToLower(p.OS) {
			case "macos", "darwin", "mac os x", "windows":
				return true
			}
		}
	}
	return false
}

// The relay is single-use. Authenticate the local caller before dialing.
func relay(ticket [32]byte, dial func(context.Context) (net.Conn, error)) (uint16, error) {
	listener, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		return 0, err
	}
	deadline := time.Now().Add(5 * time.Second)
	if err := listener.SetDeadline(deadline); err != nil {
		listener.Close()
		return 0, err
	}
	go func() {
		local, err := listener.AcceptTCP()
		listener.Close()
		if err != nil {
			return
		}
		defer local.Close()
		var received [32]byte
		if local.SetReadDeadline(deadline) != nil {
			return
		}
		if _, err := io.ReadFull(local, received[:]); err != nil || subtle.ConstantTimeCompare(received[:], ticket[:]) != 1 {
			return
		}
		if local.SetReadDeadline(time.Time{}) != nil {
			return
		}
		ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
		remote, err := dial(ctx)
		cancel()
		if err != nil {
			return
		}
		defer remote.Close()
		done := make(chan struct{}, 2)
		copyTo := func(dst, src net.Conn) { _, _ = io.Copy(dst, src); done <- struct{}{} }
		go copyTo(local, remote)
		go copyTo(remote, local)
		<-done
	}()
	return uint16(listener.Addr().(*net.TCPAddr).Port), nil
}
