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
	frame, err := d.copyPixels(w, h)
	if err != nil || !d.valid() {
		return nil, session.ErrCapture
	}
	encoded, err := session.EncodeFrame(frame)
	if err != nil || !d.valid() {
		return nil, session.ErrCapture
	}
	return encoded, nil
}

func (d *localDesktop) copyPixels(w, h int) (*image.RGBA, error) {
	// GetDC and ReleaseDC must run on the same thread.
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	src, err := win.HWND(0).GetDC()
	if err != nil {
		return nil, err
	}
	defer win.HWND(0).ReleaseDC(src)
	dest, err := src.CreateCompatibleDC()
	if err != nil {
		return nil, err
	}
	defer dest.DeleteDC()
	description := info(w, h)
	bitmap, data, err := src.CreateDIBSection(&description, co.DIB_COLORS_RGB, 0, 0)
	if err != nil {
		return nil, err
	}
	defer bitmap.DeleteObject()
	old, err := dest.SelectObjectBmp(bitmap)
	if err != nil {
		return nil, err
	}
	defer dest.SelectObjectBmp(old)
	dest.SetStretchBltMode(co.STRETCH_COLORONCOLOR)
	destSize := win.SIZE{Cx: int32(w), Cy: int32(h)}
	sourceSize := win.SIZE{Cx: int32(d.width), Cy: int32(d.height)}
	err = dest.StretchBlt(win.POINT{}, destSize, src, win.POINT{}, sourceSize, co.ROP_SRCCOPY)
	if err != nil {
		return nil, err
	}
	if cursor, err := win.GetCursorInfo(); err == nil && cursor.Flags == co.CURSOR_SHOWING {
		icon := win.HICON(cursor.HCursor)
		location := cursor.PtScreenPos
		if details, err := icon.GetIconInfo(); err == nil {
			location.X -= int32(details.XHotspot)
			location.Y -= int32(details.YHotspot)
			if details.HbmMask != 0 {
				details.HbmMask.DeleteObject()
			}
			if details.HbmColor != 0 {
				details.HbmColor.DeleteObject()
			}
		}
		location.X = location.X * int32(w) / int32(d.width)
		location.Y = location.Y * int32(h) / int32(d.height)
		cursorSize := win.SIZE{Cx: win.GetSystemMetrics(co.SM_CXCURSOR) * int32(w) / int32(d.width),
			Cy: win.GetSystemMetrics(co.SM_CYCURSOR) * int32(h) / int32(d.height)}
		dest.DrawIconEx(location, icon, cursorSize, 0, 0, co.DI_NORMAL)
	}
	if data == nil || !win.GdiFlush() {
		return nil, session.ErrCapture
	}
	pixels := unsafe.Slice(data, w*h*4)
	rgba := image.NewRGBA(image.Rect(0, 0, w, h))
	for i := 0; i < len(pixels); i += 4 {
		rgba.Pix[i], rgba.Pix[i+1], rgba.Pix[i+2], rgba.Pix[i+3] = pixels[i+2], pixels[i+1], pixels[i], 255
	}
	return rgba, nil
}

func (d *localDesktop) Input(e session.Input) error {
	if !d.valid() {
		return session.ErrCapture
	}
	return d.held.send(e)
}
func (d *localDesktop) Close() {
	d.held.release()
	d.width, d.height = 0, 0
}
