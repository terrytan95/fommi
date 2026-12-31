package main

import (
	"bytes"
	"image"
	"net/netip"
	"os"
	"path/filepath"
	"runtime"
	"testing"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/rodrigocfd/windigo/win"
	"github.com/terrytan95/fommi/windows/internal/session"
	"github.com/terrytan95/fommi/windows/internal/tailnet"
	"golang.org/x/sys/windows"
)

func TestWindowsVault(t *testing.T) {
	root := t.TempDir()
	t.Setenv("LOCALAPPDATA", root)
	if dir, err := os.UserCacheDir(); err != nil || !os.SameFile(mustStat(t, root), mustStat(t, dir)) {
		t.Fatal("not using isolated data")
	}
	first, err := openVault()
	if err != nil {
		t.Fatal(err)
	}
	id := first.Identity.Fingerprint()
	first.Tailnet = &tailnetBinding{Account: "oauth:fixture", OAuth: &tailnet.Credential{ID: "fixture", Secret: "synthetic-test-value"}}
	first.Computers = []computer{{Name: "sample-test-name", Nickname: "Studio", Addresses: []string{"test.invalid"}, Picture: session.Auto()}}
	if err = first.save(); err != nil {
		t.Fatal(err)
	}
	if _, err = openVault(); err == nil {
		t.Fatal("second writer should not acquire lock")
	}
	windows.CloseHandle(first.lock)
	saved, err := os.ReadFile(first.path)
	if err != nil || bytes.Contains(saved, []byte("sample-test-name")) || bytes.Contains(saved, first.Identity.PrivateKey) || bytes.Contains(saved, []byte("synthetic-test-value")) {
		t.Fatal("unprotected or missing record")
	}
	restored, err := openVault()
	if err != nil {
		t.Fatal(err)
	}
	if restored.Identity.Fingerprint() != id || len(restored.Computers) != 1 || restored.Computers[0].displayName() != "Studio" {
		t.Fatal("did not restore pairing data")
	}
	if restored.Tailnet == nil || restored.Tailnet.OAuth == nil || restored.Tailnet.OAuth.Secret != "synthetic-test-value" {
		t.Fatal("binding was not restored")
	}
	a := application{db: restored}
	if !a.saveBinding(nil) || restored.Tailnet != nil || len(restored.Computers) != 1 {
		t.Fatal("unlink must keep paired computers")
	}
	windows.CloseHandle(restored.lock)
	if err = os.WriteFile(filepath.Clean(first.path), []byte{1, 2, 3}, 0600); err != nil {
		t.Fatal(err)
	}
	if _, err = openVault(); err == nil {
		t.Fatal("opened damaged record")
	}
	b, err := os.ReadFile(first.path)
	if err != nil || !bytes.Equal(b, []byte{1, 2, 3}) {
		t.Fatal("overwrote damaged record")
	}
}

func mustStat(t *testing.T, name string) os.FileInfo {
	t.Helper()
	info, err := os.Stat(name)
	if err != nil {
		t.Fatal(err)
	}
	return info
}

func TestTailnetMatchesAllPinnedAddresses(t *testing.T) {
	pin, other := session.Fingerprint{1}, session.Fingerprint{2}
	node := tailnet.Node{Addresses: []netip.Addr{netip.MustParseAddr("100.64.0.2"), netip.MustParseAddr("fd7a:115c:a1e0::2")}}
	a := &application{db: &vault{Computers: []computer{{Addresses: []string{"fd7a:115c:a1e0:0:0:0:0:2"}, Pin: &pin}}}}
	if i, err := a.tailnetRecord(node, nil); i != 0 || err != nil {
		t.Fatal("missed the saved IPv6 pin")
	}
	if _, err := a.tailnetRecord(node, &other); err != session.ErrChanged {
		t.Fatal("accepted changed identity on preferred IPv4 address")
	}
	a.db.Computers = append(a.db.Computers, computer{Addresses: []string{node.Address()}})
	if _, err := a.tailnetRecord(node, &pin); err != session.ErrChanged {
		t.Fatal("ambiguous addresses")
	}
}

func TestWindowsKeyboardAndCandidates(t *testing.T) {
	for _, code := range []int{4, 16, 29, 31, 40, 42, 79, 82, 224, 227, 231} {
		if usage(virtualKeys[code]) != code {
			t.Fatal("bad HID mapping", code)
		}
	}
	if points, err := endpoints("device.local, 100.90.1.2, ::1"); err != nil || len(points) != 3 {
		t.Fatal("bad candidates")
	}
	for _, raw := range []string{"", "a,,b", "https://invalid", "user@host", "a:123", "x.y/z", "127.0.0.999"} {
		if _, err := endpoints(raw); err == nil {
			t.Fatal("invalid endpoint", raw)
		}
	}
}

// Use a memory DC only, without opening the screen or injecting input.
func TestCaptureBitmap(t *testing.T) {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	dc, err := win.HDC(0).CreateCompatibleDC()
	if err != nil {
		t.Fatal(err)
	}
	defer dc.DeleteDC()
	var d localDesktop
	defer d.Close()
	prepare := func(w, h int) win.HBITMAP {
		t.Helper()
		if err := d.dib.prepare(dc, w, h); err != nil {
			t.Fatal(err)
		}
		bmp, err := d.dib.handle.GetObject()
		if err != nil || int(bmp.Width) != w || int(bmp.Height) != h ||
			bmp.Bits != &d.dib.pixels[0] || len(d.dib.pixels) != w*h*4 {
			t.Fatalf("invalid %dx%d bitmap: %v", w, h, err)
		}
		return d.dib.handle
	}
	first := prepare(32, 16)
	if prepare(32, 16) != first {
		t.Fatal("recreated a matching DIB")
	}
	last := prepare(16, 32)
	if _, err := first.GetObject(); err == nil {
		t.Fatal("kept the old DIB on resize")
	}
	d.Close()
	if _, err := last.GetObject(); err == nil || d.dib.handle != 0 || d.dib.pixels != nil {
		t.Fatal("kept the DIB after close")
	}
}

func TestMonochromeCursorMetrics(t *testing.T) {
	mask, err := win.CreateBitmap(win.SIZE{Cx: 48, Cy: 96}, 1, 1, make([]byte, 96*6))
	if err != nil {
		t.Fatal(err)
	}
	defer mask.DeleteObject()
	icon, err := win.CreateIconIndirect(&win.ICONINFO{HbmMask: mask, XHotspot: 7, YHotspot: 12})
	if err != nil {
		t.Fatal(err)
	}
	defer icon.DestroyIcon()
	hotspot, size := cursorMetrics(icon)
	if hotspot != image.Pt(7, 12) || size != image.Pt(48, 48) {
		t.Fatalf("unexpected hotspot %v or cursor size %v", hotspot, size)
	}
}

// Run on an isolated Windows desktop. No OS input events or screen capture.
func TestNativeWindow(t *testing.T) {
	if os.Getenv("FOMMI_TEST_WINDOW") != "1" {
		t.Skip("set FOMMI_TEST_WINDOW=1 on a dedicated desktop")
	}
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	a := &application{db: &vault{path: filepath.Join(t.TempDir(), "test.bin")}, tasks: make(chan func(), 8), done: make(chan struct{}), index: -1, current: session.Auto()}
	savedLanguage := language
	defer func() { language = savedLanguage }()
	a.build()
	ran := false
	a.window.On().WmShowWindow(func(p ui.WmShowWindow) {
		if !p.IsBeingShown() || ran {
			return
		}
		ran = true
		a.post(func() {
			defer a.hwnd.DestroyWindow()
			if a.inbound != nil || a.outgoing != nil || a.listener != nil || a.index != -1 || a.canControl() {
				t.Error("normal startup is not isolated")
			}
			if !a.post(func() {
				if a.closeDirectory == nil {
					t.Error("directory failed to open")
					return
				}
				a.closeDirectory()
			}) {
				t.Error("directory dispatch failed")
				return
			}
			a.showTailnet()
			if a.closeDirectory != nil || a.db.Tailnet != nil || a.outgoing != nil {
				t.Error("opening Tailscale should not bind or connect")
			}
			a.resolution.SelectIndex(1)
			a.rate.SelectIndex(len(session.Rates))
			a.changePicture()
			a.resolution.SelectIndex(len(session.Sizes))
			a.changePicture()
			if a.current != (session.Picture{Resolution: "3840x2160", Rate: 165}) {
				t.Error("changing resolution lost the frame rate", a.current)
			}
			a.name.SetText("USB Mac")
			a.nickname.SetText("Studio")
			a.languages.SelectIndex(2)
			a.changeLanguage()
			if a.db.Language != "zh-Hant" || a.name.Text() != "USB Mac" || a.nickname.Text() != "Studio" ||
				a.rate.CurrentText() != "165 影格/秒" || a.current.Resolution != "3840x2160" {
				t.Error("language change lost the open form, settings or selection")
			}
			a.image = &bitmap{w: 192, h: 108, bgra: make([]byte, 192*108*4)}
			rect := a.fitted()
			if rect.Empty() || rect.Min.X <= 0 || rect.Min.Y > 1 {
				t.Error("unexpected fitted canvas", rect)
			}
			a.image = nil
			cancelled := false
			a.pairing = &pairingView{
				qr:     &bitmap{w: 64, h: 64, bgra: make([]byte, 64*64*4)},
				cancel: func() { cancelled = true },
			}
			if a.fitted().Dx() != a.fitted().Dy() || a.canControl() {
				t.Error("QR view must be square and cannot capture input")
			}
			a.hwnd.ShowWindow(co.SW_MINIMIZE)
			if !a.hwnd.IsIconic() || !cancelled || a.pairing != nil {
				t.Error("minimizing must cancel the invitation and remove its image")
			}
		})
	})
	a.window.RunAsMain()
	if !ran {
		t.Fatal("window was not shown")
	}
}
