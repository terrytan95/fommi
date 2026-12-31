package session

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/jpeg"
	"net"
	"sync"
	"testing"
	"time"
)

type fixture struct {
	begin, captured, closed bool
	inputs                  []Input
}

func (f *fixture) Begin() error { f.begin = true; return nil }
func (f *fixture) Capture(p Picture) ([]byte, error) {
	if !f.begin || f.closed {
		return nil, ErrCapture
	}
	f.captured = true
	pic := image.NewRGBA(image.Rect(0, 0, 96, 54))
	pic.Set(0, 0, color.RGBA{0, 220, 180, 255})
	var buf bytes.Buffer
	err := jpeg.Encode(&buf, pic, nil)
	return buf.Bytes(), err
}
func (f *fixture) Input(i Input) error { f.inputs = append(f.inputs, i); return nil }
func (f *fixture) Close()              { f.closed = true }

func TestWireLimits(t *testing.T) {
	if valid := Auto().Supported(); !valid {
		t.Fatal("no automatic selection")
	}
	if (Picture{"qhd", 167}).Supported() {
		t.Fatal("unsupported pair")
	}
	if w, h := (Picture{"hd", 30}).Fit(1600, 1200); w != 960 || h != 720 {
		t.Fatal("stretched image", w, h)
	}
	for _, input := range []Input{{Kind: "down", X: -1}, {Kind: "keyDown", Code: 300}, {Kind: "text", Text: "\n"}, {Kind: "wheel", Code: 0}} {
		if input.Valid() {
			t.Fatal("accepted invalid input", input.Kind)
		}
	}
	if _, err := read(bytes.NewReader([]byte{0x7f, 255, 255, 255})); !errors.Is(err, ErrProtocol) {
		t.Fatal("unbounded header")
	}
	for _, raw := range []string{`{"type":"frame","size":4194305}`, `{"type":"input","input":{"kind":"down","code":0}}`} {
		if _, err := read(bytes.NewReader(append([]byte{0, 0, 0, byte(len(raw))}, raw...))); !errors.Is(err, ErrProtocol) {
			t.Fatal("malformed packet")
		}
	}
}

func TestCodePeerConflictSpendsNoAttempt(t *testing.T) {
	host, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	viewer, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	listener, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer listener.Close()
	done := make(chan error, 1)
	attempted := false
	screen := &fixture{}
	go func() {
		raw, err := listener.Accept()
		if err != nil {
			done <- err
			return
		}
		done <- ServeWithCode(ctx, raw, host, func(context.Context, Comparison) Grant {
			t.Error("unexpected manual fallback")
			return Decline
		}, func(context.Context, Comparison, bool) (string, func() bool) {
			attempted = true
			return "", nil
		}, screen)
	}()
	client := Controller{CheckCodePeer: func(peer Fingerprint) error {
		if peer != host.Fingerprint() {
			t.Error("unexpected TLS identity")
		}
		return ErrChanged
	}}
	err = client.ConnectWithCode(ctx, "127.0.0.1", fmt.Sprint(listener.Addr().(*net.TCPAddr).Port), viewer, nil, "000001")
	if !errors.Is(err, ErrChanged) {
		t.Fatal("candidate not rejected before pairing", err)
	}
	select {
	case <-ctx.Done():
		t.Fatal(ctx.Err())
	case <-done:
		if attempted || screen.begin || screen.captured {
			t.Fatal("consumed an attempt or opened the desktop")
		}
	}
}

func TestAttended(t *testing.T) {
	for _, mode := range []string{"deny", "view", "control", "mismatch"} {
		t.Run(mode, func(t *testing.T) {
			host, err := NewIdentity()
			if err != nil {
				t.Fatal(err)
			}
			client, err := NewIdentity()
			if err != nil {
				t.Fatal(err)
			}
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			ln, err := net.Listen("tcp4", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			defer ln.Close()
			screen := &fixture{}
			done := make(chan error, 1)
			go func() {
				raw, err := ln.Accept()
				if err != nil {
					done <- err
					return
				}
				done <- Serve(ctx, raw, host, func(_ context.Context, compare Comparison) Grant {
					if compare.Controller != client.Fingerprint() || compare.Host != host.Fingerprint() {
						return Decline
					}
					switch mode {
					case "control":
						return Control
					case "view":
						return ViewOnly
					}
					return Decline
				}, screen)
			}()
			pin := host.Fingerprint()
			if mode == "mismatch" {
				pin[0] ^= 1
			}
			frames := 0
			c := &Controller{Approve: func(_ context.Context, compare Comparison, _ string) bool { return compare.Host == host.Fingerprint() }}
			c.Display = func(frame Frame) {
				frames++
				if frame.Image.Bounds().Dx() != 96 {
					t.Error("wrong dimensions")
				}
				if frames == 1 {
					if frame.Applied != (Picture{"fullHD", 60}) || c.picture() != Auto() {
						t.Error("controller did not preserve Auto while requesting 60 fps")
					}
					if c.Input(Input{Kind: "text", Text: "你好"}) != (mode == "control") {
						t.Error("wrong input policy")
					}
					c.SetPicture(Picture{"hd", 15})
				} else if frames >= 3 {
					if frame.Applied != (Picture{"hd", 15}) {
						t.Error("wrong picture")
					}
					cancel()
				}
			}
			port := fmt.Sprint(ln.Addr().(*net.TCPAddr).Port)
			// TCP connects, but this candidate never completes TLS.
			silent, err := net.Listen("tcp6", "[::1]:"+port)
			if err != nil {
				t.Fatal(err)
			}
			defer silent.Close()
			addresses := []string{"::1", "127.0.0.1"}
			if mode == "deny" || mode == "mismatch" {
				addresses = []string{"127.0.0.1", "::1"}
			} else if mode == "control" {
				addresses = addresses[1:]
			}
			err = c.Connect(ctx, addresses, port, client, &pin)
			select {
			case <-done:
			case <-time.After(time.Second):
				t.Fatal("server did not stop")
			}
			if mode == "mismatch" && !errors.Is(err, ErrChanged) {
				t.Fatal("expected pin refusal", err)
			}
			if mode == "deny" || mode == "mismatch" {
				if ctx.Err() != nil || mode == "deny" && !errors.Is(err, ErrDenied) {
					t.Fatal("continued after refusal or identity mismatch", err, ctx.Err())
				}
				if screen.begin || screen.captured || frames > 0 || len(screen.inputs) > 0 {
					t.Fatal("unauthorized capture")
				}
			} else {
				if frames < 3 || !screen.closed {
					t.Fatalf("incomplete session %d %v", frames, err)
				}
				if (len(screen.inputs) > 0) != (mode == "control") {
					t.Fatal("input leaked or missing")
				}
			}
		})
	}
}

func TestHostStopEndsSessionWithoutReconnect(t *testing.T) {
	host, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	client, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	sharing, stop := context.WithCancel(ctx)
	defer stop()
	l, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer l.Close()
	started := make(chan struct{})
	stopped := make(chan struct{})
	screen := &fixture{}
	go func() {
		defer close(stopped)
		raw, err := l.Accept()
		if err != nil {
			return
		}
		Serve(sharing, raw, host, func(context.Context, Comparison) Grant { return ViewOnly }, screen)
	}()
	var once sync.Once
	c := Controller{
		Approve: func(context.Context, Comparison, string) bool { return true },
		Display: func(f Frame) { once.Do(func() { close(started) }) },
	}
	go func() {
		select {
		case <-ctx.Done():
		case <-started:
			stop()
		}
	}()
	pin := host.Fingerprint()
	result := c.Connect(ctx, []string{"127.0.0.1"}, fmt.Sprint(l.Addr().(*net.TCPAddr).Port), client, &pin)
	<-stopped
	if result != nil || !screen.captured || !screen.closed {
		t.Fatalf("explicit stop must not trigger reconnection: %v", result)
	}
}

func TestInterruptedFrameKeepsNetworkError(t *testing.T) {
	picture := Picture{"hd", 30}
	_, err := imageFrame(bytes.NewReader([]byte{1}), packet{Type: "frame", Size: 2, Picture: &picture})
	if !errors.Is(err, ErrLost) {
		t.Fatal("lost frame classified as", err)
	}
	_, err = imageFrame(bytes.NewReader([]byte{1}), packet{Type: "frame", Size: 1, Picture: &picture})
	if !errors.Is(err, ErrProtocol) {
		t.Fatal("malformed JPEG must not reconnect", err)
	}
}

func TestLegacyAutoRequestUsesOriginalOffer(t *testing.T) {
	for _, size := range []string{"auto", "hd", "fullHD", "qhd"} {
		request := Picture{size, 0}
		got, ok := request.choose(modes)
		want, offered := request.choose(basicModes)
		if !ok || !offered || got != want {
			t.Fatalf("legacy request %v received %v, want %v", request, got, want)
		}
	}
}

func TestExtendedPictures(t *testing.T) {
	if len(Sizes) < 20 || len(modes) != len(Sizes)*len(Rates) {
		t.Fatal("picture catalog is incomplete")
	}
	for _, size := range Sizes {
		for _, hz := range []int{120, 144, 165} {
			req := Picture{size.ID, hz}
			if got, ok := req.choose(modes); !ok || got != req || size.Width > 3840 || size.Height > 2160 {
				t.Fatal("unsupported size or rate", req)
			}
			if _, ok := req.choose(basicModes); ok {
				t.Fatal("ignoring remote capabilities")
			}
		}
	}
	if _, err := (packet{Type: "offer", Profile: "jpeg-2", Choices: []Picture{Auto()}}).pictureOffer(); err == nil {
		t.Fatal("expanded malformed capability offer")
	}
	for _, c := range []struct {
		target    Picture
		available []Picture
		want      Picture
	}{
		{Auto(), modes, Picture{"fullHD", 60}},
		{Auto(), basicModes, Picture{"fullHD", 30}},
		{Picture{"hd", 0}, modes, Picture{"hd", 60}},
		{Picture{"auto", 15}, modes, Picture{"fullHD", 15}},
	} {
		if got, ok := c.target.controllerRequest(c.available).choose(c.available); !ok || got != c.want {
			t.Fatalf("selected %v instead of %v", got, c.want)
		}
	}
}

func TestLargeFrameBudget(t *testing.T) {
	gray := image.NewGray(image.Rect(0, 0, 3840, 2160))
	state := uint32(7)
	for i := range gray.Pix {
		state ^= state << 13
		state ^= state >> 17
		state ^= state << 5
		gray.Pix[i] = byte(state)
	}
	encoded, err := EncodeFrame(gray)
	if err != nil || len(encoded) > MaxImage {
		t.Fatal("failed to fit 4K frame", err)
	}
	config, err := jpeg.DecodeConfig(bytes.NewReader(encoded))
	if err != nil || config.Width != 3840 || config.Height != 2160 {
		t.Fatal("dimensions changed")
	}
}

func TestTrustRequiresCodeApprovalAndExactIdentities(t *testing.T) {
	host, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	owner, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	stranger, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	pin := host.Fingerprint()
	var saved Comparison
	for _, step := range []string{"deny", "cancel", "approve", "stranger", "return", "revoke"} {
		t.Run(step, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			listener, err := net.Listen("tcp4", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			defer listener.Close()
			if step == "revoke" {
				saved = Comparison{}
			}
			client := owner
			if step == "stranger" {
				client = stranger
			}
			viewer, leave := context.WithCancel(ctx)
			defer leave()
			left := make(chan struct{})
			byCode := step == "deny" || step == "approve" || step == "cancel"
			pass := step == "approve" || step == "return"
			screen := &fixture{}
			done := make(chan error, 1)
			go func() {
				raw, err := listener.Accept()
				if err != nil {
					done <- err
					return
				}
				done <- ServeWithTrust(ctx, raw, host, func(context.Context, Comparison) Grant {
					if byCode || pass {
						t.Error("unexpected manual fallback")
					}
					return Decline
				}, func(_ context.Context, _ Comparison, enroll bool) (string, func() bool) {
					return "003456", func() bool { return byCode && enroll }
				}, func(_ context.Context, peer Comparison, action TrustAction, name string) bool {
					if (action == AskTrust && name != "Studio 电脑") || (action != AskTrust && name != "") {
						t.Error("unexpected device label")
					}
					switch action {
					case CheckTrust:
						if byCode || screen.begin {
							t.Error("unexpected lookup")
						}
						return saved == peer
					case AskTrust:
						if !byCode || screen.begin {
							t.Error("unexpected prompt")
						}
						if step == "cancel" {
							leave()
							select {
							case <-left:
							case <-ctx.Done():
								t.Error("controller did not close")
							}
						}
						return step != "deny"
					case SaveTrust:
						if step != "approve" || screen.captured {
							t.Error("unexpected write")
						}
						saved = peer
						return true
					}
					return false
				}, screen)
			}()
			frames := 0
			c := Controller{RequestTrust: byCode, DeviceName: "Studio 电脑", Approve: func(context.Context, Comparison, string) bool {
				if pass || byCode {
					t.Error("unexpected local comparison")
				}
				return false
			}, Display: func(f Frame) {
				frames++
				if !f.Control {
					t.Error("no control")
				}
				cancel()
			}}
			port := fmt.Sprint(listener.Addr().(*net.TCPAddr).Port)
			if byCode {
				err = c.ConnectWithCode(viewer, "127.0.0.1", port, client, &pin, "003456")
			} else {
				err = c.Connect(ctx, []string{"127.0.0.1"}, port, client, &pin)
			}
			close(left)
			result := <-done
			if (frames > 0) != pass || (step != "cancel" && screen.begin != pass) || screen.captured != pass {
				t.Fatalf("wrong access: %v / %v", err, result)
			}
			if (step == "deny" || step == "cancel") && saved != (Comparison{}) {
				t.Fatal("saved after refusal")
			}
		})
	}
}

func TestTrustDeviceNameScope(t *testing.T) {
	for _, name := range []string{"", " ", "a\nb", "a\u202eb", "a\u2028b", "a\x00b", string(bytes.Repeat([]byte("家"), 33))} {
		if validDeviceName(name) {
			t.Error("accepted unsafe device label")
		}
	}
	if !(packet{Type: "codeProof", Ticket: []byte{1}, DeviceName: "Studio PC"}).validSize() {
		t.Error("rejected valid label")
	}
	for _, p := range []packet{{Type: "codeReply", Ticket: []byte{1}, AcceptsDeviceName: true}, {Type: "hello", DeviceName: "PC"}, {Type: "grant", DeviceName: "PC"}} {
		if p.validSize() {
			t.Error("accepted name outside trust negotiation")
		}
	}
}
