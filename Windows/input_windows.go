package main

import (
	"math"
	"unicode/utf16"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/win"
	"github.com/terrytan95/fommi/windows/internal/session"
)

// USB HID keyboard usage to Win32 virtual key. Text uses UTF-16 separately.
var virtualKeys = [232]co.VK{
	4: 'A', 'B', 'C', 'D', 'E', 'F', 'G', 'H', 'I', 'J', 'K', 'L', 'M', 'N', 'O', 'P', 'Q', 'R', 'S', 'T', 'U', 'V', 'W', 'X', 'Y', 'Z',
	30: '1', '2', '3', '4', '5', '6', '7', '8', '9', '0',
	40: 0x0D, 0x1B, 0x08, 0x09, 0x20, 0xBD, 0xBB, 0xDB, 0xDD, 0xDC, 0xE2, 0xBA, 0xDE, 0xC0, 0xBC, 0xBE, 0xBF, 0x14,
	58: 0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x7B,
	70: 0x2C, 0x91, 0x13, 0x2D, 0x24, 0x21, 0x2E, 0x23, 0x22, 0x27, 0x25, 0x28, 0x26,
	224: 0xA2, 0xA0, 0xA4, 0x5B, 0xA3, 0xA1, 0xA5, 0x5C,
}

func usage(key co.VK) int {
	switch key {
	case 0x10:
		return 225
	case 0x11:
		return 224
	case 0x12:
		return 226
	}
	for i, value := range virtualKeys {
		if key != 0 && key == value {
			return i
		}
	}
	return 0
}

type heldInput struct {
	keys    [232]bool
	buttons [2]bool
}

func keyEvent(code int, down bool) win.INPUT {
	event := win.INPUT{Type: co.INPUT_KEYBOARD}
	key := event.KeybdInput()
	key.WVk = virtualKeys[code]
	if !down {
		key.DwFlags |= co.KEYEVENTF_KEYUP
	}
	if code >= 73 && code <= 82 || code == 228 || code == 230 || code == 227 || code == 231 {
		key.DwFlags |= co.KEYEVENTF_EXTENDEDKEY
	}
	return event
}

func emit(input []win.INPUT) error {
	if len(input) == 0 {
		return nil
	}
	n, err := win.SendInput(input)
	if err != nil || n != len(input) {
		return session.ErrDenied
	}
	return nil
}

func (h *heldInput) release() error {
	var releases []win.INPUT
	for button, held := range h.buttons {
		if held {
			mouse := win.INPUT{Type: co.INPUT_MOUSE}
			mouse.MouseInput().DwFlags = []co.MOUSEEVENTF{co.MOUSEEVENTF_LEFTUP, co.MOUSEEVENTF_RIGHTUP}[button]
			releases = append(releases, mouse)
		}
	}
	for code, held := range h.keys {
		if held {
			releases = append(releases, keyEvent(code, false))
		}
	}
	if err := emit(releases); err != nil {
		return err
	}
	*h = heldInput{}
	return nil
}

func (h *heldInput) send(e session.Input) error {
	if !e.Valid() {
		return session.ErrDenied
	}
	switch e.Kind {
	case "release":
		return h.release()
	case "keyDown", "keyUp":
		down := e.Kind == "keyDown"
		if !down && !h.keys[e.Code] {
			return nil
		}
		if err := emit([]win.INPUT{keyEvent(e.Code, down)}); err != nil {
			return err
		}
		h.keys[e.Code] = down
	case "text":
		var input []win.INPUT
		for _, unit := range utf16.Encode([]rune(e.Text)) {
			k := win.INPUT{Type: co.INPUT_KEYBOARD}
			k.KeybdInput().WScan = unit
			k.KeybdInput().DwFlags = co.KEYEVENTF_UNICODE
			input = append(input, k)
			k.KeybdInput().DwFlags |= co.KEYEVENTF_KEYUP
			input = append(input, k)
		}
		return emit(input)
	default:
		event := win.INPUT{Type: co.INPUT_MOUSE}
		mouse := event.MouseInput()
		if e.Kind == "wheel" {
			mouse.DwFlags = co.MOUSEEVENTF_WHEEL
			mouse.MouseData = uint32(int32(e.Code))
		} else {
			mouse.DwFlags = co.MOUSEEVENTF_ABSOLUTE | co.MOUSEEVENTF_MOVE
			mouse.Dx = int32(math.Round(e.X * 65535))
			mouse.Dy = int32(math.Round(e.Y * 65535))
			if e.Kind == "down" || e.Kind == "up" {
				down := e.Kind == "down"
				if h.buttons[e.Code] == down {
					return nil
				}
				if down {
					mouse.DwFlags |= []co.MOUSEEVENTF{co.MOUSEEVENTF_LEFTDOWN, co.MOUSEEVENTF_RIGHTDOWN}[e.Code]
				} else {
					mouse.DwFlags |= []co.MOUSEEVENTF{co.MOUSEEVENTF_LEFTUP, co.MOUSEEVENTF_RIGHTUP}[e.Code]
				}
			}
		}
		if err := emit([]win.INPUT{event}); err != nil {
			return err
		}
		if e.Kind == "up" || e.Kind == "down" {
			h.buttons[e.Code] = e.Kind == "down"
		}
	}
	return nil
}
