package main

import (
	"image"
	"runtime"
	"unsafe"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/win"
	"github.com/terrytan95/fommi/windows/internal/session"
	"golang.org/x/sys/windows"
)

var user32 = windows.NewLazySystemDLL("user32.dll")
var openInputDesktop = user32.NewProc("OpenInputDesktop")
var closeDesktop = user32.NewProc("CloseDesktop")
var userObjectInfo = user32.NewProc("GetUserObjectInformationW")

// Refuse a secure desktop, locked session or any desktop we cannot identify.
// Never switch desktops, request elevation or install a background service.
func interactive() bool {
	const desktopReadObjects = 1
	const uoiName = 2
	handle, _, _ := openInputDesktop.Call(0, 0, desktopReadObjects)
	if handle == 0 {
		return false
	}
	defer closeDesktop.Call(handle)
	var name [64]uint16
	var size uint32
	ok, _, _ := userObjectInfo.Call(handle, uoiName, uintptr(unsafe.Pointer(&name[0])),
		unsafe.Sizeof(name), uintptr(unsafe.Pointer(&size)))
	return ok != 0 && windows.UTF16ToString(name[:]) == "Default"
}

type localDesktop struct {
	width, height int
	held          heldInput
	dib           captureBitmap
}

func (d *localDesktop) Begin() error {
	d.width = int(win.GetSystemMetrics(co.SM_CXSCREEN))
	d.height = int(win.GetSystemMetrics(co.SM_CYSCREEN))
	if !d.valid() {
		return session.ErrCapture
	}
	return nil
}

func (d *localDesktop) valid() bool {
	return d.width > 0 && d.height > 0 && d.width == int(win.GetSystemMetrics(co.SM_CXSCREEN)) &&
		d.height == int(win.GetSystemMetrics(co.SM_CYSCREEN)) && interactive()
}

func info(w, h int) win.BITMAPINFO {
	var b win.BITMAPINFO
	b.BmiHeader.SetBiSize()
	b.BmiHeader.Width = int32(w)
	b.BmiHeader.Height = -int32(h)
	b.BmiHeader.Planes = 1
	b.BmiHeader.BitCount = co.BITCOUNT_32
	b.BmiHeader.Compression = co.BI_RGB
	return b
}

func (d *localDesktop) Capture(p session.Picture) ([]byte, error) {
	if !d.valid() {
		return nil, session.ErrCapture
	}
	w, h := p.Fit(d.width, d.height)
	if w <= 0 || h <= 0 {
		return nil, session.ErrCapture
	}
	err := d.copyPixels(w, h)
	defer clear(d.dib.pixels)
	if err != nil || !d.valid() {
		return nil, session.ErrCapture
	}
	frame := captureRGBA(d.dib.pixels, w, h)
	encoded, err := session.EncodeFrame(&frame)
	if err != nil || !d.valid() {
		return nil, session.ErrCapture
	}
	return encoded, nil
}

// ServeWithTrust serializes captures and Close. Never retain a screen DC.
type captureBitmap struct {
	handle win.HBITMAP
	size   image.Point
	pixels []byte
}

func (b *captureBitmap) close() error {
	if b.handle != 0 {
		if err := b.handle.DeleteObject(); err != nil {
			return err
		}
		*b = captureBitmap{}
	}
	return nil
}

func (b *captureBitmap) prepare(src win.HDC, w, h int) error {
	if b.handle != 0 && b.size == image.Pt(w, h) {
		return nil
	}
	if err := b.close(); err != nil {
		return err
	}
	description := info(w, h)
	bitmap, data, err := src.CreateDIBSection(&description, co.DIB_COLORS_RGB, 0, 0)
	if err != nil {
		return err
	}
	if data == nil {
		bitmap.DeleteObject()
		return session.ErrCapture
	}
	*b = captureBitmap{handle: bitmap, size: image.Pt(w, h), pixels: unsafe.Slice(data, w*h*4)}
	return nil
}

func (d *localDesktop) copyPixels(w, h int) error {
	// GetDC and ReleaseDC must run on the same thread.
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	src, err := win.HWND(0).GetDC()
	if err != nil {
		return err
	}
	defer win.HWND(0).ReleaseDC(src)
	dest, err := src.CreateCompatibleDC()
	if err != nil {
		return err
	}
	defer dest.DeleteDC()
	if err := d.dib.prepare(src, w, h); err != nil {
		return err
	}
	old, err := dest.SelectObjectBmp(d.dib.handle)
	if err != nil {
		return err
	}
	defer dest.SelectObjectBmp(old)
	destSize := win.SIZE{Cx: int32(w), Cy: int32(h)}
	sourceSize := win.SIZE{Cx: int32(d.width), Cy: int32(d.height)}
	if destSize == sourceSize {
		err = dest.BitBlt(win.POINT{}, destSize, src, win.POINT{}, co.ROP_SRCCOPY)
	} else {
		if _, err := dest.SetStretchBltMode(co.STRETCH_COLORONCOLOR); err != nil {
			return err
		}
		err = dest.StretchBlt(win.POINT{}, destSize, src, win.POINT{}, sourceSize, co.ROP_SRCCOPY)
	}
	if err != nil {
		return err
	}
	if cursor, err := win.GetCursorInfo(); err == nil && cursor.Flags == co.CURSOR_SHOWING {
		icon := win.HICON(cursor.HCursor)
		hotspot, size := cursorMetrics(icon)
		x, cx := cursorAxis(int(cursor.PtScreenPos.X), hotspot.X, size.X, d.width, w)
		y, cy := cursorAxis(int(cursor.PtScreenPos.Y), hotspot.Y, size.Y, d.height, h)
		dest.DrawIconEx(win.POINT{X: int32(x), Y: int32(y)}, icon,
			win.SIZE{Cx: int32(cx), Cy: int32(cy)}, 0, 0, co.DI_NORMAL)
	}
	if !win.GdiFlush() {
		return session.ErrCapture
	}
	return nil
}

func cursorMetrics(icon win.HICON) (hotspot, size image.Point) {
	if details, err := icon.GetIconInfo(); err == nil {
		hotspot = image.Pt(int(details.XHotspot), int(details.YHotspot))
		bitmap := details.HbmColor
		if details.HbmMask != 0 {
			defer details.HbmMask.DeleteObject()
		}
		if bitmap != 0 {
			defer bitmap.DeleteObject()
		} else {
			bitmap = details.HbmMask
		}
		if bmp, err := bitmap.GetObject(); err == nil {
			size = image.Pt(int(bmp.Width), int(bmp.Height))
			if details.HbmColor == 0 {
				size.Y /= 2 // Monochrome cursors stack the AND and XOR masks.
			}
		}
	}
	if size.X <= 0 || size.Y <= 0 {
		size = image.Pt(max(1, int(win.GetSystemMetrics(co.SM_CXCURSOR))),
			max(1, int(win.GetSystemMetrics(co.SM_CYCURSOR))))
	}
	return hotspot, size
}

func (d *localDesktop) Input(e session.Input) error {
	if !d.valid() {
		return session.ErrCapture
	}
	return d.held.send(e)
}

func (d *localDesktop) Close() {
	d.held.release()
	d.dib.close()
	d.width, d.height = 0, 0
}
