package session

import (
	"bytes"
	"context"
	"encoding/base64"
	"encoding/hex"
	"fmt"
	"image/png"
	"net"
	"net/netip"
	"os"
	"testing"
	"time"
)

// Only compiled into the test binary. The parent supplies its ephemeral public pin.
// The helper can exchange synthetic pictures and test input only on loopback.
func TestApplePeer(t *testing.T) {
	role := os.Getenv("FOMMI_TEST_ROLE")
	if role == "" {
		t.Skip("run scripts/interop.sh with a Swift peer")
	}
	pin, err := hex.DecodeString(os.Getenv("FOMMI_TEST_PIN"))
	if err != nil || len(pin) != 32 {
		t.Fatal("expected transient Swift fingerprint")
	}
	expected := Fingerprint(pin)
	id, err := NewIdentity()
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 10*time.Second)
	defer cancel()
	trust := os.Getenv("FOMMI_TEST_TRUST") == "1"
	bridge := os.Getenv("FOMMI_TEST_BRIDGE")
	switch role {
	case "invite":
		listener, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		inv, err := NewInvitation(id, "Windows 测试", []netip.Addr{netip.MustParseAddr("192.168.0.25")})
		if err != nil {
			t.Fatal(err)
		}
		var encoded bytes.Buffer
		if err = png.Encode(&encoded, inv.Image); err != nil {
			t.Fatal(err)
		}
		fmt.Println(listener.Addr().(*net.TCPAddr).Port, base64.StdEncoding.EncodeToString(encoded.Bytes()))
		if err = inv.Serve(ctx, listener, id); err != nil {
			t.Fatal(err)
		}
	case "server", "codeHost":
		l, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
		if err != nil {
			t.Fatal(err)
		}
		defer l.Close()
		l.SetDeadline(time.Now().Add(6 * time.Second))
		fmt.Println(l.Addr().(*net.TCPAddr).Port)
		raw, err := l.Accept()
		if err != nil {
			t.Fatal(err)
		}
		screen := &fixture{}
		if err = Serve(ctx, raw, id, func(context.Context, Comparison) Grant {
			t.Error("availability requested approval")
			return Decline
		}, screen); err != nil || screen.begin || screen.captured || screen.closed {
			t.Fatal("availability touched desktop", err)
		}
		raw, err = l.Accept()
		if err != nil {
			t.Fatal(err)
		}
		var access CodeAccess
		if role == "codeHost" {
			access = func(_ context.Context, c Comparison, _ bool) (string, func() bool) {
				return "001204", func() bool { return c.Controller == expected }
			}
		}
		err = ServeWithTrust(ctx, raw, id, func(_ context.Context, c Comparison) Grant {
			if role == "codeHost" {
				t.Error("code triggered a manual prompt")
			}
			if c.Controller != expected {
				return Decline
			}
			return Control
		}, access, func(_ context.Context, peer Comparison, action TrustAction, name string) bool {
			if action == AllowRelay {
				return bridge != "" && bridge == hex.EncodeToString(peer.Controller[:])
			}
			if action == AskTrust && !validDeviceName(name) {
				t.Error("missing Apple device name")
			}
			return trust && action != CheckTrust && peer.Controller == expected
		}, screen)
		if !screen.closed || !screen.captured {
			t.Fatalf("server %v", err)
		}
		for _, event := range screen.inputs {
			if event.Kind == "text" && event.Text == "你好" {
				return
			}
		}
		t.Fatal("missing Unicode text")
	case "client", "codeClient":
		addresses := []netip.Addr{netip.IPv6Loopback(), netip.MustParseAddr("127.0.0.1")}
		got, control, address, err := Availability(ctx, addresses, os.Getenv("FOMMI_TEST_PORT"), &expected)
		if err != nil || !control || got != expected || address != "127.0.0.1" {
			t.Fatal("availability from Swift host", err)
		}
		frames := 0
		c := &Controller{RequestTrust: trust, DeviceName: "Studio PC", Approve: func(_ context.Context, c Comparison, _ string) bool { return c.Host == expected }}
		c.SetPicture(Picture{"hd", 15})
		c.Display = func(f Frame) {
			frames++
			target := Picture{"hd", 15}
			if frames > 1 {
				target = Picture{"960x540", 144}
			}
			width, height := target.Box()
			if f.Image.Bounds().Dx() != width || f.Image.Bounds().Dy() != height || !f.Control || f.Applied != target {
				t.Error("invalid negotiated picture")
			}
			if frames == 1 {
				c.Input(Input{Kind: "text", Text: "你好"})
				c.SetPicture(Picture{"960x540", 144})
			}
			if frames >= 4 {
				cancel()
			}
		}
		if role == "codeClient" {
			var digits string
			if _, err = fmt.Scanln(&digits); err != nil {
				t.Fatal(err)
			}
			c.Approve = func(context.Context, Comparison, string) bool { t.Error("unexpected approval"); return false }
			checked, saved := false, false
			c.CheckCodePeer = func(peer Fingerprint) error {
				if peer != expected {
					return ErrChanged
				}
				checked = true
				return nil
			}
			c.Remember = func(peer Fingerprint) error {
				if !checked || peer != expected {
					return ErrIdentity
				}
				saved = true
				return nil
			}
			err = c.ConnectWithCode(ctx, "127.0.0.1", os.Getenv("FOMMI_TEST_PORT"), id, nil, digits)
			if !checked || !saved {
				t.Error("missing code peer verification or first-frame save")
			}
		} else {
			err = c.Connect(ctx, []string{"127.0.0.1"}, os.Getenv("FOMMI_TEST_PORT"), id, &expected)
		}
		if frames < 4 {
			t.Fatal("client", frames, err)
		}
	default:
		t.Fatal("unexpected test role")
	}
}
