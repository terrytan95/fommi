package session

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"image"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"
	"unicode"

	qrcode "github.com/skip2/go-qrcode"
)

const PairingPort = "49272"

type Invitation struct {
	Image    image.Image
	deadline time.Time
	ticket   [32]byte
	used     atomic.Bool
}

func NewInvitation(id Identity, name string, addresses []netip.Addr) (*Invitation, error) {
	if name == "" || len(name) > 96 || strings.IndexFunc(name, unicode.IsControl) >= 0 {
		name = "Windows PC"
	}
	var hosts []string
	for _, ip := range addresses {
		ip = ip.Unmap()
		if ip.Zone() != "" || (!ip.IsPrivate() && !netip.MustParsePrefix("100.64.0.0/10").Contains(ip)) {
			continue
		}
		if !slices.Contains(hosts, ip.String()) {
			hosts = append(hosts, ip.String())
		}
		if len(hosts) == 4 {
			break
		}
	}
	if len(hosts) == 0 {
		return nil, ErrNetwork
	}
	invite := &Invitation{deadline: time.Now().Add(2 * time.Minute)}
	if _, err := rand.Read(invite.ticket[:]); err != nil {
		return nil, err
	}
	fingerprint := id.Fingerprint()
	data, err := json.Marshal(map[string]any{
		"name": name, "kind": "pc", "addresses": hosts, "fingerprint": fingerprint[:],
		"ticket": invite.ticket[:], "expires": invite.deadline.Unix(),
	})
	if err != nil {
		return nil, err
	}
	qr, err := qrcode.New("FOMMI1:"+base64.StdEncoding.EncodeToString(data), qrcode.Medium)
	if err != nil {
		return nil, err
	}
	invite.Image = qr.Image(-6)
	return invite, nil
}

// This short-lived listener has no Desktop, capture or input callback.
func (i *Invitation) Serve(ctx context.Context, l net.Listener, id Identity) error {
	defer l.Close()
	config, err := id.config(true, nil)
	if err != nil {
		return err
	}
	var candidates sync.WaitGroup
	defer candidates.Wait()
	slots := make(chan struct{}, 3)
	completed := make(chan error, 1)
	ctx, cancel := context.WithDeadline(ctx, i.deadline)
	defer cancel()
	defer context.AfterFunc(ctx, func() { l.Close() })()
	for {
		raw, err := l.Accept()
		if err != nil {
			select {
			case result := <-completed:
				return result
			case <-ctx.Done():
				return ctx.Err()
			default:
				return err
			}
		}
		select {
		case slots <- struct{}{}:
			candidates.Go(func() {
				defer func() { <-slots }()
				if consumed, result := i.redeem(ctx, tls.Server(raw, config)); consumed {
					completed <- result
					l.Close()
				}
			})
		default:
			raw.Close()
		}
	}
}

func (i *Invitation) redeem(ctx context.Context, conn *tls.Conn) (bool, error) {
	defer conn.Close()
	defer context.AfterFunc(ctx, func() { conn.NetConn().Close() })()
	if err := conn.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		return false, err
	}
	if err := conn.HandshakeContext(ctx); err != nil {
		return false, err
	}
	p, err := read(conn)
	if err != nil || p.Type != "pair" || subtle.ConstantTimeCompare(p.Ticket, i.ticket[:]) != 1 ||
		ctx.Err() != nil || !time.Now().Before(i.deadline) || !i.used.CompareAndSwap(false, true) {
		return false, ErrDenied
	}
	return true, send(conn, packet{Type: "paired"}, nil)
}
