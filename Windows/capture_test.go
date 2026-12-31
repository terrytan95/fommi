package main

import (
	"bytes"
	"image"
	"testing"

	"github.com/terrytan95/fommi/windows/internal/session"
)

func TestCaptureRGBA(t *testing.T) {
	pixels := []byte{
		3, 2, 1, 0, 6, 5, 4, 127, 9, 8, 7, 255,
		12, 11, 10, 1, 15, 14, 13, 0, 18, 17, 16, 42,
	}
	want := image.NewRGBA(image.Rect(0, 0, 3, 2))
	want.Pix = []byte{
		1, 2, 3, 255, 4, 5, 6, 255, 7, 8, 9, 255,
		10, 11, 12, 255, 13, 14, 15, 255, 16, 17, 18, 255,
	}
	frame := captureRGBA(pixels, 3, 2)
	if frame.Rect != want.Rect || frame.Stride != want.Stride || !bytes.Equal(frame.Pix, want.Pix) {
		t.Fatalf("wrong top-down RGBA frame: %+v", frame)
	}
	if &frame.Pix[0] != &pixels[0] {
		t.Error("allocated a second frame")
	}
	got, err := session.EncodeFrame(&frame)
	if err != nil {
		t.Fatal(err)
	}
	clear(pixels)
	expected, err := session.EncodeFrame(want)
	if err != nil || !bytes.Equal(got, expected) {
		t.Fatal("encoded frame changed after DIB reuse", err)
	}
}

func TestCursorAxis(t *testing.T) {
	for _, tc := range []struct {
		position, hotspot, size, source, target int
		origin, drawn                           int
	}{
		{71, 7, 32, 1920, 1920, 64, 32},
		{0, 3, 48, 3840, 1920, -1, 24},
		{100, 5, 48, 3840, 1280, 32, 16},
		{2159, 31, 63, 2160, 720, 709, 21},
		{0, 0, 16, 16384, 640, 0, 1},
	} {
		origin, drawn := cursorAxis(tc.position, tc.hotspot, tc.size, tc.source, tc.target)
		if origin != tc.origin || drawn != tc.drawn {
			t.Errorf("%+v: got origin %d size %d", tc, origin, drawn)
		}
	}
}

func BenchmarkCaptureRGBA(b *testing.B) {
	for _, resolution := range []string{"fullHD", "3840x2160"} {
		b.Run(resolution, func(b *testing.B) {
			w, h := (session.Picture{Resolution: resolution}).Box()
			pixels := make([]byte, w*h*4)
			for i := range pixels {
				pixels[i] = byte(i)
			}
			b.ReportAllocs()
			for b.Loop() {
				captureRGBA(pixels, w, h)
			}
		})
	}
}
