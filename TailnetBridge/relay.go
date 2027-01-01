package main

import (
	"context"
	"crypto/subtle"
	"fmt"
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
const maxDatagram = 2048

func scope(s *ipnstate.Status) string {
	if s == nil || s.BackendState != "Running" || s.CurrentTailnet == nil || s.CurrentTailnet.StableID == "" ||
		s.Self == nil || s.Self.UserID <= 0 || s.Self.ID == "" {
		return ""
	}
	return fmt.Sprintf("embedded:%s:%d:%s", s.CurrentTailnet.StableID, s.Self.UserID, s.Self.ID)
}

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
type relayDial func(context.Context) (net.Conn, error)

// ListenPacket is unconnected. Expose only the previously checked peer to the
// local relay, matching Dial's read and write semantics on both IP families.
type mediaConn struct {
	net.PacketConn
	peer *net.UDPAddr
}

func pairedMedia(listen func(string, string) (net.PacketConn, error), control net.Addr, peer netip.AddrPort) (net.Conn, error) {
	local, err := netip.ParseAddrPort(control.String())
	if err != nil || local.Port() == 0 || local.Addr().IsUnspecified() || local.Addr().Is4() != peer.Addr().Is4() {
		return nil, net.ErrClosed
	}
	socket, err := listen("udp", local.String())
	if err != nil {
		return nil, err
	}
	return &mediaConn{socket, net.UDPAddrFromAddrPort(peer)}, nil
}

func (c *mediaConn) RemoteAddr() net.Addr        { return c.peer }
func (c *mediaConn) Write(p []byte) (int, error) { return c.WriteTo(p, c.peer) }
func (c *mediaConn) Read(p []byte) (int, error) {
	for {
		n, from, err := c.ReadFrom(p)
		if err != nil {
			return 0, err
		}
		if src, ok := from.(*net.UDPAddr); ok && src.Port == c.peer.Port && src.IP.Equal(c.peer.IP) {
			return n, nil
		}
	}
}

func relay(ticket [32]byte, dial relayDial, media ...relayDial) (uint16, error) {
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
		if len(media) == 1 {
			ctx, stop := context.WithCancel(context.Background())
			defer stop()
			go relayMedia(ctx, local.LocalAddr().(*net.TCPAddr), local.RemoteAddr().(*net.TCPAddr), media[0])
		}
		forward(local, remote, 2*time.Minute)
	}()
	return uint16(listener.Addr().(*net.TCPAddr).Port), nil
}

// Traffic in either direction keeps the relay alive during one-way transfers.
type idleWriter struct {
	dst     net.Conn
	timer   *time.Timer
	timeout time.Duration
}

func (w idleWriter) Write(p []byte) (int, error) {
	n, err := w.dst.Write(p)
	if n > 0 {
		w.timer.Reset(w.timeout)
	}
	return n, err
}

func forward(local, remote net.Conn, timeout time.Duration) {
	timer := time.AfterFunc(timeout, func() { local.Close(); remote.Close() })
	defer timer.Stop()
	done := make(chan struct{}, 2)
	copyTo := func(dst, src net.Conn) {
		_, _ = io.Copy(idleWriter{dst, timer, timeout}, src)
		done <- struct{}{}
	}
	go copyTo(local, remote)
	go copyTo(remote, local)
	<-done
	local.Close()
	remote.Close()
	<-done
}

// Mirror the authenticated TCP endpoint pair on loopback UDP. Only QUIC from
// that source can trigger a second dial to the same pinned tailnet destination.
func relayMedia(ctx context.Context, local, peer *net.TCPAddr, dial relayDial) {
	socket, err := net.ListenUDP("udp4", &net.UDPAddr{IP: local.IP, Port: local.Port})
	if err != nil {
		return
	}
	defer socket.Close()
	cancelRead := context.AfterFunc(ctx, func() { socket.Close() })
	defer cancelRead()
	src := &net.UDPAddr{IP: peer.IP, Port: peer.Port}
	var remote net.Conn
	buf := make([]byte, maxDatagram+1)
	for {
		n, addr, err := socket.ReadFromUDP(buf)
		if err != nil {
			return
		}
		if addr.Port != src.Port || !addr.IP.Equal(src.IP) || n == 0 || n > maxDatagram {
			continue
		}
		if remote == nil {
			timeout, cancel := context.WithTimeout(ctx, 4*time.Second)
			remote, err = dial(timeout)
			cancel()
			if err != nil {
				return
			}
			defer remote.Close()
			closeRemote := context.AfterFunc(ctx, func() { remote.Close() })
			defer closeRemote()
			go func() {
				defer socket.Close()
				data := make([]byte, maxDatagram+1)
				for {
					n, err := remote.Read(data)
					if err != nil {
						return
					}
					if n == 0 || n > maxDatagram {
						continue
					}
					if _, err = socket.WriteToUDP(data[:n], src); err != nil {
						return
					}
				}
			}()
		}
		if _, err = remote.Write(buf[:n]); err != nil {
			return
		}
	}
}
