package session

import (
	"context"
	"crypto/tls"
	"io"
	"net"
	"time"
)

// Grant is per connection and never stored. A remembered certificate never
// authorizes a display or input by itself.
type Grant int

const (
	Decline Grant = iota
	ViewOnly
	Control
)

type Desktop interface {
	Begin() error
	Capture(Picture) ([]byte, error)
	Input(Input) error
	Close()
}

func Serve(ctx context.Context, socket net.Conn, id Identity,
	approve func(context.Context, Comparison) Grant, desktop Desktop) error {
	return ServeWithCode(ctx, socket, id, approve, nil, desktop)
}

func ServeWithCode(ctx context.Context, socket net.Conn, id Identity,
	approve func(context.Context, Comparison) Grant, access CodeAccess, desktop Desktop) error {
	return ServeWithTrust(ctx, socket, id, approve, access, nil, desktop)
}

type TrustAction uint8

const (
	CheckTrust TrustAction = iota
	AskTrust
	SaveTrust
	AllowRelay
)

type TrustPolicy func(ctx context.Context, peer Comparison, action TrustAction, deviceName string) bool

func ServeWithTrust(ctx context.Context, socket net.Conn, id Identity,
	approve func(context.Context, Comparison) Grant, access CodeAccess, trust TrustPolicy, desktop Desktop) error {
	defer socket.Close()
	config, err := id.config(true, nil)
	if err != nil {
		return err
	}
	conn := tls.Server(socket, config)
	// A local stop is terminal, unlike a dropped connection. First unblock
	// I/O, release held input through desktop.Close, then signal the peer.
	interrupted := make(chan struct{})
	interrupt := context.AfterFunc(ctx, func() { socket.SetDeadline(time.Now()); close(interrupted) })
	granted := false
	defer func() {
		if !interrupt() {
			<-interrupted
		}
		if granted && ctx.Err() != nil {
			conn.SetDeadline(time.Now().Add(300 * time.Millisecond))
			if send(conn, packet{Type: "end"}, nil) == nil {
				conn.CloseWrite()
				// Drain an in-flight pull so TCP doesn't reset before the terminal packet arrives.
				io.CopyN(io.Discard, conn, 32<<10)
			}
		}
	}()
	conn.SetDeadline(time.Now().Add(7 * time.Second))
	if err = conn.HandshakeContext(ctx); err != nil {
		return err
	}
	comparison, err := comparison(conn, id, true)
	if err != nil {
		return err
	}
	h, err := read(conn)
	if err != nil {
		return ErrProtocol
	}
	if h.Type == "relayDeliver" {
		// The bridge may introduce one pinned controller, never approve it.
		if trust == nil || len(h.Ticket) != len(Fingerprint{}) {
			return ErrDenied
		}
		controller := Fingerprint(h.Ticket)
		if controller == comparison.Controller || controller == comparison.Host {
			return ErrDenied
		}
		request, cancel := context.WithTimeout(ctx, time.Minute)
		ok := trust(request, comparison, AllowRelay, "") && request.Err() == nil
		cancel()
		if !ok {
			return ErrDenied
		}
		conn.SetDeadline(time.Now().Add(10 * time.Second))
		if err = send(conn, packet{Type: "relayReady"}, nil); err != nil {
			return err
		}
		inner, err := id.config(true, &controller)
		if err != nil {
			return err
		}
		conn = tls.Server(conn, inner)
		if err = conn.HandshakeContext(ctx); err != nil {
			return err
		}
		comparison.Controller = controller
		if h, err = read(conn); err != nil || h.Type != "hello" {
			return ErrProtocol
		}
	}
	if h.Type == "availability" {
		// Only report that the host accepts requests. Nothing has been approved.
		canRequest := true
		if ctx.Err() != nil {
			return ctx.Err()
		}
		return send(conn, packet{Type: "availabilityReply", Control: &canRequest}, nil)
	}
	var deviceName string
	byCode := h.Type == "codeStart"
	if byCode {
		if h.Trust && trust == nil {
			return ErrDenied
		}
		if deviceName, err = verifyCode(ctx, conn, comparison, h, access); err != nil {
			send(conn, packet{Type: "denied"}, nil)
			return ErrDenied
		}
	} else if h.Type != "hello" {
		return ErrProtocol
	}
	until := time.Now().Add(time.Minute)
	if byCode && !h.Trust {
		until = time.Now().Add(5 * time.Second)
	}
	returning := !byCode && h.Trust && trust != nil && trust(ctx, comparison, CheckTrust, "")
	conn.SetDeadline(until)
	if err = send(conn, packet{Type: "offer", Choices: basicModes, Profile: "jpeg-2", Trust: returning}, nil); err != nil {
		return err
	}
	request, stop := context.WithDeadline(ctx, until)
	grant := Control
	if byCode && h.Trust {
		if !trust(request, comparison, AskTrust, deviceName) {
			grant = Decline
		}
	} else if !byCode && !returning {
		grant = approve(request, comparison)
	}
	approved := request.Err() == nil && (grant == ViewOnly || grant == Control)
	stop()
	if !approved {
		send(conn, packet{Type: "denied"}, nil)
		return ErrDenied
	}
	if ctx.Err() != nil {
		return ctx.Err()
	}
	if err = desktop.Begin(); err != nil {
		send(conn, packet{Type: "captureFailed"}, nil)
		return ErrCapture
	}
	defer desktop.Close()
	control := grant == Control
	// Keep both peers' approval time and bound the first pull to ten extra seconds.
	if err = conn.SetDeadline(until.Add(10 * time.Second)); err != nil {
		return err
	}
	if err = ctx.Err(); err != nil {
		return err
	}
	if err = send(conn, packet{Type: "grant", Control: &control}, nil); err != nil {
		return err
	}
	granted = true
	var last time.Time
	var count int
	started := time.Now()
	for {
		p, err := read(conn)
		if err != nil {
			return err
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		switch p.Type {
		case "end":
			return nil
		case "input":
			if time.Since(started) >= time.Second {
				count = 0
				started = time.Now()
			}
			count++
			if !control || last.IsZero() || p.Input == nil || count > 1000 {
				return ErrDenied
			}
			if err = desktop.Input(*p.Input); err != nil {
				send(conn, packet{Type: "denied"}, nil)
				return ErrDenied
			}
		case "pull":
			if p.Picture == nil {
				return ErrProtocol
			}
			setting, ok := p.Picture.choose(modes)
			if !ok {
				if err = send(conn, packet{Type: "unsupported"}, nil); err != nil {
					return err
				}
				continue
			}
			// A controller can leave while the owner is reading the prompt.
			// Require a live first request on the same stream before saving.
			if last.IsZero() && byCode && h.Trust && !trust(ctx, comparison, SaveTrust, "") {
				send(conn, packet{Type: "denied"}, nil)
				return ErrDenied
			}
			if pause := time.Until(last.Add(time.Second / time.Duration(setting.Rate))); pause > 0 {
				select {
				case <-ctx.Done():
					return ctx.Err()
				case <-time.After(pause):
				}
			}
			last = time.Now()
			conn.SetDeadline(last.Add(3 * time.Second))
			image, err := desktop.Capture(setting)
			if err != nil || len(image) < 1 || len(image) > MaxImage {
				send(conn, packet{Type: "captureFailed"}, nil)
				return ErrCapture
			}
			if ctx.Err() != nil {
				return ctx.Err()
			}
			if err = send(conn, packet{Type: "frame", Picture: &setting, Size: len(image)}, image); err != nil {
				return err
			}
		default:
			return ErrProtocol
		}
	}
}
