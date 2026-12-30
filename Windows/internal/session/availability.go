package session

import (
	"context"
	"crypto/tls"
	"net"
	"net/netip"
	"time"
)

// Availability checks one selected endpoint using the Fommi protocol, without asking to share.
func Availability(ctx context.Context, addr netip.Addr, port string, expected *Fingerprint) (Fingerprint, bool, error) {
	var zero Fingerprint
	if !addr.IsValid() || addr.Zone() != "" {
		return zero, false, ErrNetwork
	}
	id, err := NewIdentity()
	if err != nil {
		return zero, false, err
	}
	cfg, err := id.config(false, expected)
	if err != nil {
		return zero, false, err
	}
	dial := tls.Dialer{NetDialer: &net.Dialer{Timeout: 6 * time.Second}, Config: cfg}
	raw, err := dial.DialContext(ctx, "tcp", net.JoinHostPort(addr.String(), port))
	if err != nil {
		return zero, false, err
	}
	conn := raw.(*tls.Conn)
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { conn.NetConn().Close() })
	defer stop()
	peer, err := comparison(conn, id, false)
	if err != nil {
		return zero, false, err
	}
	conn.SetDeadline(time.Now().Add(3 * time.Second))
	if err = send(conn, packet{Type: "availability"}, nil); err != nil {
		return zero, false, err
	}
	response, err := read(conn)
	if err != nil || response.Type != "availabilityReply" || response.Control == nil {
		return zero, false, ErrProtocol
	}
	return peer.Host, *response.Control, nil
}
