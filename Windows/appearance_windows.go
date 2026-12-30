package main

import (
	"unsafe"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/rodrigocfd/windigo/win"
	"golang.org/x/sys/windows/registry"
)

var background = win.RGB(18, 27, 28)

func darkAppearance() bool {
	// HIGHCONTRASTW. Yield to the user's system palette if it is active or unknown.
	var hc struct {
		size, flags uint32
		scheme      *uint16
	}
	hc.size = uint32(unsafe.Sizeof(hc))
	if win.SystemParametersInfo(co.SPI_GETHIGHCONTRAST, hc.size, unsafe.Pointer(&hc), 0) != nil || hc.flags&1 != 0 {
		return false
	}
	k, err := registry.OpenKey(registry.CURRENT_USER,
		`Software\Microsoft\Windows\CurrentVersion\Themes\Personalize`, registry.QUERY_VALUE)
	if err != nil {
		return false
	}
	defer k.Close()
	value, kind, err := k.GetIntegerValue("AppsUseLightTheme")
	return err == nil && kind == registry.DWORD && value == 0
}

func (a *application) applyAppearance() {
	a.dark = darkAppearance() && a.darkBrush != 0
	// Windows 10 may not support the title bar attribute.
	_ = a.hwnd.DwmSetWindowAttribute(win.DwmAttrUseImmersiveDarkMode(a.dark))
	id := uint16(101)
	if a.dark {
		id = 102
	}
	if module, err := win.GetModuleHandle(""); err == nil {
		if icon, err := module.LoadIcon(win.IconResId(id)); err == nil {
			for _, size := range []co.ICON_SZ{co.ICON_SZ_SMALL, co.ICON_SZ_BIG} {
				a.hwnd.SendMessage(co.WM_SETICON, win.WPARAM(size), win.LPARAM(icon))
			}
		}
	}
	a.hwnd.RedrawWindow(nil, 0, co.RDW_INVALIDATE|co.RDW_ERASE|co.RDW_FRAME|co.RDW_ALLCHILDREN)
}

func (a *application) appearanceEvents() {
	on := a.window.On()
	for _, msg := range []co.WM{co.WM_WININICHANGE, co.WM_THEMECHANGED} {
		on.Wm(msg, func(p ui.Wm) uintptr {
			a.applyAppearance()
			return a.hwnd.DefWindowProc(p.Msg, p.WParam, p.LParam)
		})
	}
	on.Wm(co.WM_ERASEBKGND, func(p ui.Wm) uintptr {
		hwnd := a.window.Hwnd()
		if a.dark {
			rect, err := hwnd.GetClientRect()
			if err == nil && win.HDC(p.WParam).FillRect(&rect, a.darkBrush) == nil {
				return 1
			}
		}
		return hwnd.DefWindowProc(p.Msg, p.WParam, p.LParam)
	})
	for _, msg := range []co.WM{co.WM_CTLCOLORSTATIC, co.WM_CTLCOLOREDIT, co.WM_CTLCOLORLISTBOX, co.WM_CTLCOLORBTN} {
		on.Wm(msg, func(p ui.Wm) uintptr {
			if !a.dark {
				return a.window.Hwnd().DefWindowProc(p.Msg, p.WParam, p.LParam)
			}
			dc := win.HDC(p.WParam)
			dc.SetTextColor(win.RGB(233, 245, 241))
			dc.SetBkColor(background)
			return uintptr(a.darkBrush)
		})
	}
}
