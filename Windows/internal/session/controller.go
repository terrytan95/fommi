package session

import (
	"context"
	"crypto/tls"
	"errors"
	"image"
	"io"
	"net"
	"os"
	"slices"
	"sync"
	"syscall"
	"time"

	"github.com/terrytan95/fommi/paircode"
)

var ErrTrustUnsupported = errors.New("host does not support long-term trust")
var ErrLost = errors.New("session interrupted")

type Frame struct {
	Image   image.Image
	Applied Picture
	Control bool
	FPS     float64
}

// Each attempt gets a fresh controller. Its callbacks must not render or store
// results after the surrounding attempt is cancelled.
type Controller struct {
	RequestTrust    bool
	DeviceName      string
	WaitingForTrust func(Comparison, string)
	// A short-lived status result constrains this attempt but never replaces a saved pin.
	Expected      *Fingerprint
	CheckCodePeer func(Fingerprint) error
	Approve       func(context.Context, Comparison, string) bool
	Remember      func(Fingerprint) error
	Display       func(Frame)
	Rollback      func(Picture)
	mu            sync.Mutex
	requested     Picture
	sendInput     chan Input
	cancel        context.CancelFunc
}

func (c *Controller) SetPicture(p Picture) bool {
	if !p.Supported() {
		return false
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	c.requested = p
	return true
}

func (c *Controller) Input(event Input) bool {
	if !event.Valid() {
		return false
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.sendInput == nil {
		return false
	}
	select {
	case c.sendInput <- event:
		return true
	default:
		// Never silently drop a release or replay events on a new connection.
		c.cancel()
		return false
	}
}

func (c *Controller) picture() Picture {
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.requested.Resolution == "" {
		return Auto()
	}
	return c.requested
}

// Request 60 explicitly only when the peer advertises it. Keep the saved Auto value.
func (p Picture) controllerRequest(choices []Picture) Picture {
	if p.Rate == 0 {
		sixty := Picture{p.Resolution, 60}
		if _, ok := sixty.choose(choices); ok {
			return sixty
		}
	}
	return p
}

func (c *Controller) Connect(ctx context.Context, addresses []string, port string, id Identity, pin *Fingerprint) error {
	return c.connect(ctx, addresses, port, id, pin, "")
}

func (c *Controller) ConnectWithCode(ctx context.Context, address, port string, id Identity, pin *Fingerprint, code string) error {
	if !paircode.Valid(code) {
		return paircode.ErrCode
	}
	return c.connect(ctx, []string{address}, port, id, pin, code)
}

func (c *Controller) connect(ctx context.Context, addresses []string, port string, id Identity, pin *Fingerprint, code string) error {
	if len(addresses) < 1 || len(addresses) > 8 {
		return ErrNetwork
	}
	expected := pin
	if c.Expected != nil {
		if pin != nil && *pin != *c.Expected {
			return ErrChanged
		}
		expected = c.Expected
	}
	cfg, err := id.config(false, expected)
	if err != nil {
		return err
	}
	conn, address, err := dialCandidates(ctx, addresses, port, cfg)
	if err != nil {
		return err
	}
	defer conn.Close()
	return c.exchange(ctx, conn, address, id, pin, code)
}

// Share the dial budget across stale addresses. The final route keeps the normal TLS timeout.
func dialCandidates(ctx context.Context, addresses []string, port string, cfg *tls.Config) (*tls.Conn, string, error) {
	deadline := time.Now().Add(12 * time.Second)
	for i, address := range addresses {
		if ctx.Err() != nil {
			return nil, "", ctx.Err()
		}
		left := len(addresses) - i
		timeout := min(6*time.Second, time.Until(deadline)/time.Duration(left))
		if left > 1 {
			timeout = min(timeout, 3*time.Second)
		}
		if timeout <= 0 {
			break
		}
		dial := tls.Dialer{NetDialer: &net.Dialer{Timeout: timeout}, Config: cfg}
		raw, err := dial.DialContext(ctx, "tcp", net.JoinHostPort(address, port))
		if err == nil {
			return raw.(*tls.Conn), address, nil
		}
		if ctx.Err() != nil {
			return nil, "", ctx.Err()
		}
		// TLS alerts, verification failures and local policy denials are terminal.
		var op *net.OpError
		transport := errors.As(err, &op) && op.Net == "tcp" ||
			errors.Is(err, context.DeadlineExceeded) || errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF)
		// Winsock WSAEACCES is not covered by os.ErrPermission.
		if !transport || errors.Is(err, os.ErrPermission) || errors.Is(err, syscall.Errno(10013)) {
			return nil, "", err
		}
	}
	return nil, "", ErrNetwork
}

func (c *Controller) exchange(parent context.Context, conn *tls.Conn, address string, id Identity, pin *Fingerprint, code string) error {
	ctx, cancel := context.WithCancel(parent)
	defer cancel()
	stop := context.AfterFunc(ctx, func() { conn.NetConn().Close() })
	defer stop()
	defer func() { c.mu.Lock(); c.sendInput = nil; c.cancel = nil; c.mu.Unlock() }()
	compare, err := comparison(conn, id, false)
	if err != nil {
		return err
	}
	conn.SetDeadline(time.Now().Add(7 * time.Second))
	byCode := code != ""
	if byCode {
		// Reconcile the live certificate with every known address before spending an attempt.
		if c.CheckCodePeer != nil {
			if err = c.CheckCodePeer(compare.Host); err != nil {
				return err
			}
		} else if pin == nil {
			return ErrIdentity
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if err = c.authenticateHost(conn, compare, code); err != nil {
			return err
		}
	} else if err = send(conn, packet{Type: "hello", Trust: pin != nil}, nil); err != nil {
		return err
	}
	offer, err := read(conn)
	if err != nil {
		return err
	}
	if byCode && offer.Type == "denied" {
		return paircode.ErrCode
	}
	if offer.Type == "busy" {
		return ErrDenied
	}
	choices, err := offer.pictureOffer()
	if err != nil {
		return err
	}
	if _, ok := c.picture().choose(choices); !ok {
		return ErrPicture
	}
	until := time.Now().Add(60 * time.Second)
	conn.SetDeadline(until)
	prompt, stopPrompt := context.WithDeadline(ctx, until)
	if endpoint, ok := conn.RemoteAddr().(*net.TCPAddr); ok {
		address = endpoint.IP.String()
	}
	if offer.Trust && (byCode || pin == nil || *pin != compare.Host) {
		stopPrompt()
		return ErrProtocol
	}
	approved := (byCode || offer.Trust || c.Approve(prompt, compare, address)) && prompt.Err() == nil
	stopPrompt()
	if !approved {
		send(conn, packet{Type: "end"}, nil)
		return ErrDenied
	}
	grant, err := read(conn)
	if err != nil {
		return err
	}
	if grant.Type == "denied" || grant.Type == "end" {
		return ErrDenied
	}
	if grant.Type != "grant" || grant.Control == nil {
		return ErrProtocol
	}
	control := *grant.Control
	if byCode && !control {
		return ErrDenied
	}
	first := true
	var previous, applied Picture
	var start time.Time
	var fps float64
	count := 0
	for {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		conn.SetDeadline(time.Now().Add(3 * time.Second))
		requested := c.picture()
		if _, ok := requested.choose(choices); !ok {
			if first {
				return ErrPicture
			}
			c.SetPicture(previous)
			c.Rollback(previous)
			continue
		}
		target := requested.controllerRequest(choices)
		if err = send(conn, packet{Type: "pull", Picture: &target}, nil); err != nil {
			return ErrLost
		}
		header, err := read(conn)
		if err != nil {
			return ErrLost
		}
		switch header.Type {
		case "end":
			return nil
		case "denied":
			return ErrDenied
		case "captureFailed":
			return ErrCapture
		case "unsupported":
			if first || requested == previous {
				return ErrPicture
			}
			c.SetPicture(previous)
			c.Rollback(previous)
			continue
		}
		if header.Type != "frame" || header.Picture == nil {
			return ErrProtocol
		}
		choice, ok := target.choose([]Picture{*header.Picture})
		if !ok || !slices.Contains(choices, choice) {
			return ErrProtocol
		}
		img, err := imageFrame(conn, header)
		if err != nil {
			return err
		}
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if first {
			if pin == nil {
				if err = c.Remember(compare.Host); err != nil {
					return err
				}
			}
			if control {
				outgoing := make(chan Input, 64)
				c.mu.Lock()
				c.sendInput = outgoing
				c.cancel = cancel
				c.mu.Unlock()
				go func() {
					for {
						select {
						case <-ctx.Done():
							return
						case event := <-outgoing:
							if ctx.Err() != nil {
								return
							}
							if send(conn, packet{Type: "input", Input: &event}, nil) != nil {
								cancel()
								return
							}
						}
					}
				}()
			}
		}
		now := time.Now()
		if first || applied != choice {
			start = now
			count = 0
			fps = 0
		} else {
			count++
			if elapsed := now.Sub(start); elapsed >= time.Second {
				fps = float64(count) / elapsed.Seconds()
				count = 0
				start = now
			}
		}
		previous = requested
		applied = choice
		first = false
		c.Display(Frame{Image: img, Applied: choice, FPS: fps, Control: control})
	}
}
