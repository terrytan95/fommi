package session

import (
	"context"
	"net/netip"
	"time"
)

// Availability checks only the selected node, without asking to share.
func Availability(ctx context.Context, addresses []netip.Addr, port string, expected *Fingerprint) (Fingerprint, bool, string, error) {
	var zero Fingerprint
	if len(addresses) < 1 || len(addresses) > 8 {
		return zero, false, "", ErrNetwork
	}
	var candidates []string
	for _, addr := range addresses {
		if !addr.IsValid() || addr.Zone() != "" {
			return zero, false, "", ErrNetwork
		}
		candidates = append(candidates, addr.String())
	}
	id, err := NewIdentity()
	if err != nil {
		return zero, false, "", err
	}
	cfg, err := id.config(false, expected)
	if err != nil {
		return zero, false, "", err
	}
	conn, address, err := dialCandidates(ctx, candidates, port, cfg)
	if err != nil {
		return zero, false, "", err
	}
	defer conn.Close()
	stop := context.AfterFunc(ctx, func() { conn.NetConn().Close() })
	defer stop()
	peer, err := comparison(conn, id, false)
	if err != nil {
		return zero, false, "", err
	}
	conn.SetDeadline(time.Now().Add(3 * time.Second))
	if err = send(conn, packet{Type: "availability"}, nil); err != nil {
		return zero, false, "", err
	}
	response, err := read(conn)
	if err == nil && response.Type == "busy" {
		return zero, false, "", ErrBusy
	}
	if err != nil || response.Type != "availabilityReply" || response.Control == nil {
		return zero, false, "", ErrProtocol
	}
	return peer.Host, *response.Control, address, nil
}
