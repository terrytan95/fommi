package main

import (
	"image"
	"image/draw"
	"time"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/rodrigocfd/windigo/win"
	"github.com/terrytan95/fommi/windows/internal/session"
)

type bitmap struct {
	w, h int
	bgra []byte
}

func makeBitmap(source image.Image) *bitmap {
	bounds := source.Bounds()
	dest := image.NewRGBA(image.Rect(0, 0, bounds.Dx(), bounds.Dy()))
	draw.Draw(dest, dest.Bounds(), source, bounds.Min, draw.Src)
	pixels := dest.Pix
	for i := 0; i < len(pixels); i += 4 {
		pixels[i], pixels[i+2] = pixels[i+2], pixels[i]
	}
	return &bitmap{w: bounds.Dx(), h: bounds.Dy(), bgra: pixels}
}

func (a *application) displayed() *bitmap {
	if a.pairing != nil {
		return a.pairing.qr
	}
	return a.image
}

func (a *application) fitted() image.Rectangle {
	current := a.displayed()
	if current == nil {
		return image.Rectangle{}
	}
	rect, err := a.surface.Hwnd().GetClientRect()
	if err != nil || rect.Right < 1 || rect.Bottom < 1 {
		return image.Rectangle{}
	}
	width, height := int(rect.Right), int(rect.Bottom)
	scale := min(float64(width)/float64(current.w), float64(height)/float64(current.h))
	w, h := int(float64(current.w)*scale), int(float64(current.h)*scale)
	left, top := (width-w)/2, (height-h)/2
	return image.Rect(left, top, left+w, top+h)
}

func (a *application) paint() {
	hwnd := a.surface.Hwnd()
	var state win.PAINTSTRUCT
	dc, err := hwnd.BeginPaint(&state)
	if err != nil {
		return
	}
	defer hwnd.EndPaint(&state)
	view := a.fitted()
	rect, _ := hwnd.GetClientRect()
	black, _ := win.GetStockObject(co.STOCK_BLACK_BRUSH)
	dc.FillRect(&rect, win.HBRUSH(black))
	if view.Empty() {
		return
	}
	current := a.displayed()
	layout := info(current.w, current.h)
	dc.SetStretchBltMode(co.STRETCH_COLORONCOLOR)
	_, err = dc.StretchDIBits(win.POINT{X: int32(view.Min.X), Y: int32(view.Min.Y)},
		win.SIZE{Cx: int32(view.Dx()), Cy: int32(view.Dy())}, win.POINT{},
		win.SIZE{Cx: int32(current.w), Cy: int32(current.h)},
		&current.bgra[0], &layout, co.DIB_COLORS_RGB, co.ROP_SRCCOPY)
	if err != nil {
		if a.pairing != nil {
			a.stopPairing()
		} else {
			a.disconnect()
		}
	}
}

func (a *application) clearFrame() {
	a.blur()
	a.image = nil
	a.surface.Hwnd().InvalidateRect(nil, true)
}

func (a *application) blur() {
	if a.tracking && a.outgoing != nil {
		a.outgoing.peer.Input(session.Input{Kind: "release"})
	}
	a.tracking = false
	if a.buttons != 0 {
		a.buttons = 0
		win.ReleaseCapture()
	}
}

func (a *application) canControl() bool {
	return a.image != nil && time.Since(a.received) < 3*time.Second && a.outgoing != nil && a.outgoing.control
}

func (a *application) mouse(p ui.WmMouse, kind string, button int) {
	if !a.canControl() {
		a.blur()
		return
	}
	view := a.fitted()
	pt := image.Pt(int(p.Pos().X), int(p.Pos().Y))
	if !pt.In(view) {
		if a.buttons != 0 {
			a.blur()
		}
		return
	}
	if kind == "down" {
		a.surface.Hwnd().SetFocus()
		if win.GetFocus() != a.surface.Hwnd() {
			return
		}
		a.tracking = true
		a.surface.Hwnd().SetCapture()
		a.buttons |= 1 << button
	}
	if !a.tracking {
		return
	}
	if kind == "move" && time.Since(a.lastMove) < 8*time.Millisecond {
		return
	}
	a.lastMove = time.Now()
	a.outgoing.peer.Input(session.Input{Kind: kind, Code: button,
		X: float64(pt.X-view.Min.X) / float64(max(1, view.Dx()-1)),
		Y: float64(pt.Y-view.Min.Y) / float64(max(1, view.Dy()-1))})
	if kind == "up" {
		a.buttons &^= 1 << button
		if a.buttons == 0 {
			win.ReleaseCapture()
		}
	}
}

func (a *application) key(p ui.WmKey, down bool) {
	if !a.canControl() || !a.tracking {
		return
	}
	code := usage(p.VirtualKeyCode())
	if code == 41 {
		a.blur()
		return
	}
	if code == 0 {
		return
	}
	kind := "keyUp"
	if down {
		kind = "keyDown"
	}
	a.outgoing.peer.Input(session.Input{Kind: kind, Code: code})
}

func (a *application) canvasEvents() {
	on := a.surface.On()
	on.WmPaint(a.paint)
	on.WmGetDlgCode(func(p ui.WmGetDlgCode) co.DLGC {
		if a.tracking {
			return co.DLGC_WANTALLKEYS
		}
		return 0
	})
	on.WmKillFocus(func(p ui.WmKillFocus) { a.blur() })
	on.WmCaptureChanged(func(p ui.WmCaptureChanged) {
		if a.buttons != 0 {
			a.blur()
		}
	})
	on.WmLButtonDown(func(p ui.WmMouse) { a.mouse(p, "down", 0) })
	on.WmLButtonDblClk(func(p ui.WmMouse) { a.mouse(p, "down", 0) })
	on.WmLButtonUp(func(p ui.WmMouse) { a.mouse(p, "up", 0) })
	on.WmRButtonDown(func(p ui.WmMouse) { a.mouse(p, "down", 1) })
	on.WmRButtonDblClk(func(p ui.WmMouse) { a.mouse(p, "down", 1) })
	on.WmRButtonUp(func(p ui.WmMouse) { a.mouse(p, "up", 1) })
	on.WmMouseMove(func(p ui.WmMouse) { a.mouse(p, "move", 0) })
	const wmMouseWheel co.WM = 0x020a
	on.Wm(wmMouseWheel, func(p ui.Wm) uintptr {
		if a.tracking && a.canControl() {
			a.outgoing.peer.Input(session.Input{Kind: "wheel", Code: max(-1200, min(1200, int(int16(p.WParam.HiWord()))))})
		}
		return 0
	})
	on.WmKeyDown(func(p ui.WmKey) { a.key(p, true) })
	on.WmKeyUp(func(p ui.WmKey) { a.key(p, false) })
	on.WmSysKeyDown(func(p ui.WmKey) { a.key(p, true) })
	on.WmSysKeyUp(func(p ui.WmKey) { a.key(p, false) })
}
