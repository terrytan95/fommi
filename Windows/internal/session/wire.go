package session

import (
	"bytes"
	"encoding/binary"
	"encoding/json"
	"image"
	"image/jpeg"
	"io"
	"math"
	"slices"
	"strings"
	"unicode"
	"unicode/utf8"
)

const (
	Port      = "49271"
	maxHeader = 8192
	MaxImage  = 4 << 20
)

type Picture struct {
	Resolution string `json:"resolution"`
	Rate       int    `json:"rate"`
}

func Auto() Picture { return Picture{"auto", 0} }

// Sizes are bounding boxes. Rates pace the sender and never assert delivered FPS.
var Sizes = []struct {
	ID            string
	Width, Height int
}{
	{"640x360", 640, 360},
	{"800x450", 800, 450},
	{"800x600", 800, 600},
	{"960x540", 960, 540},
	{"1024x576", 1024, 576},
	{"1024x768", 1024, 768},
	{"1152x648", 1152, 648},
	{"hd", 1280, 720},
	{"1280x800", 1280, 800},
	{"1280x960", 1280, 960},
	{"1280x1024", 1280, 1024},
	{"1366x768", 1366, 768},
	{"1440x900", 1440, 900},
	{"1536x864", 1536, 864},
	{"1600x900", 1600, 900},
	{"1600x1200", 1600, 1200},
	{"1680x1050", 1680, 1050},
	{"fullHD", 1920, 1080},
	{"1920x1200", 1920, 1200},
	{"2048x1152", 2048, 1152},
	{"2048x1536", 2048, 1536},
	{"2560x1080", 2560, 1080},
	{"qhd", 2560, 1440},
	{"2560x1600", 2560, 1600},
	{"2880x1800", 2880, 1800},
	{"3200x1800", 3200, 1800},
	{"3440x1440", 3440, 1440},
	{"3840x2160", 3840, 2160},
}

var Rates = []int{10, 15, 20, 24, 25, 30, 40, 45, 48, 50, 60, 75, 90, 100, 120, 144, 165}

func (p Picture) Box() (int, int) {
	for _, size := range Sizes {
		if p.Resolution == size.ID {
			return size.Width, size.Height
		}
	}
	return 0, 0
}

func (p Picture) Fit(w, h int) (int, int) {
	bw, bh := p.Box()
	if w <= 0 || h <= 0 || bw == 0 {
		return 0, 0
	}
	k := min(float64(bw)/float64(w), float64(bh)/float64(h), 1)
	return max(1, int(math.Floor(float64(w)*k))), max(1, int(math.Floor(float64(h)*k)))
}

var basicModes = []Picture{{"fullHD", 30}, {"fullHD", 15}, {"hd", 30}, {"hd", 15}, {"qhd", 15}}

var modes = func() []Picture {
	list := slices.Clone(basicModes)
	addSize := func(size string) {
		for _, rate := range append([]int{30}, Rates...) {
			choice := Picture{size, rate}
			if !slices.Contains(list, choice) {
				list = append(list, choice)
			}
		}
	}
	addSize("fullHD")
	for _, size := range Sizes {
		addSize(size.ID)
	}
	return list
}()

func (p Picture) choose(available []Picture) (Picture, bool) {
	if p.Resolution != "auto" && p.Rate != 0 {
		return p, slices.Contains(modes, p) && slices.Contains(available, p)
	}
	for _, choice := range modes {
		if (p.Resolution == "auto" || choice.Resolution == p.Resolution) &&
			(p.Rate == 0 || choice.Rate == p.Rate) && slices.Contains(available, choice) {
			return choice, true
		}
	}
	return Picture{}, false
}

func (p Picture) Supported() bool { _, ok := p.choose(modes); return ok }

type Input struct {
	Kind string  `json:"kind"`
	X    float64 `json:"x"`
	Y    float64 `json:"y"`
	Code int     `json:"code"`
	Text string  `json:"text,omitempty"`
}

func (i Input) Valid() bool {
	switch i.Kind {
	case "move", "up", "down":
		return i.X >= 0 && i.X <= 1 && i.Y >= 0 && i.Y <= 1 && (i.Kind == "move" || i.Code == 0 || i.Code == 1)
	case "keyDown", "keyUp":
		return (i.Code >= 4 && i.Code <= 82) || (i.Code >= 224 && i.Code <= 231)
	case "wheel":
		return i.Code >= -1200 && i.Code <= 1200 && i.Code != 0
	case "text":
		if len(i.Text) == 0 || len(i.Text) > 512 || !utf8.ValidString(i.Text) {
			return false
		}
		for _, r := range i.Text {
			if unicode.IsControl(r) {
				return false
			}
		}
		return true
	case "release":
		return true
	default:
		return false
	}
}

type packet struct {
	AcceptsDeviceName bool      `json:"acceptsDeviceName,omitempty"`
	DeviceName        string    `json:"deviceName,omitempty"`
	Trust             bool      `json:"trust,omitempty"`
	Ticket            []byte    `json:"ticket,omitempty"`
	Profile           string    `json:"profile,omitempty"`
	Type              string    `json:"type"`
	Choices           []Picture `json:"choices,omitempty"`
	Picture           *Picture  `json:"picture,omitempty"`
	Control           *bool     `json:"control,omitempty"`
	Input             *Input    `json:"input,omitempty"`
	Size              int       `json:"size,omitempty"`
}

func (h packet) pictureOffer() ([]Picture, error) {
	if h.Type != "offer" || len(h.Choices) == 0 {
		return nil, ErrProtocol
	}
	seen := make(map[Picture]bool, len(h.Choices))
	for _, choice := range h.Choices {
		if seen[choice] || !slices.Contains(modes, choice) {
			return nil, ErrProtocol
		}
		seen[choice] = true
	}
	if h.Profile == "jpeg-2" {
		if len(h.Choices) != len(basicModes) {
			return nil, ErrProtocol
		}
		for _, choice := range basicModes {
			if !seen[choice] {
				return nil, ErrProtocol
			}
		}
		return modes, nil
	}
	return h.Choices, nil
}

// The name is untrusted display text, never part of a saved identity.
func validDeviceName(name string) bool {
	if len(name) == 0 || len(name) > 96 || !utf8.ValidString(name) || strings.TrimSpace(name) != name {
		return false
	}
	for _, r := range name {
		if unicode.In(r, unicode.Cc, unicode.Cf, unicode.Zl, unicode.Zp) {
			return false
		}
	}
	return true
}

func (h packet) validSize() bool {
	if h.Type == "relayDeliver" || h.Type == "relayReady" {
		return ((h.Type == "relayDeliver" && len(h.Ticket) == 32) || (h.Type == "relayReady" && h.Ticket == nil)) &&
			h.Profile == "" && h.Size == 0 && h.Picture == nil && h.Choices == nil && h.Control == nil &&
			h.Input == nil && !h.Trust && !h.AcceptsDeviceName && h.DeviceName == ""
	}
	if h.AcceptsDeviceName && (h.Type != "codeReply" || !h.Trust) {
		return false
	}
	if h.DeviceName != "" && (h.Type != "codeProof" || !validDeviceName(h.DeviceName)) {
		return false
	}
	if h.Trust && h.Type != "hello" && h.Type != "offer" && h.Type != "codeStart" && h.Type != "codeReply" {
		return false
	}
	if h.Type == "codeStart" || h.Type == "codeReply" || h.Type == "codeProof" {
		return len(h.Ticket) > 0 && len(h.Ticket) <= 1024 && h.Size == 0 && h.Picture == nil &&
			h.Input == nil && h.Control == nil && h.Choices == nil && h.Profile == ""
	}
	if h.Type == "availability" || h.Type == "availabilityReply" {
		return (h.Type == "availabilityReply") == (h.Control != nil) && h.Size == 0 &&
			h.Picture == nil && h.Input == nil && h.Choices == nil && h.Ticket == nil && h.Profile == ""
	}
	if h.Type == "frame" {
		return h.Size > 0 && h.Size <= MaxImage
	}
	return h.Size == 0
}

func send(w io.Writer, p packet, body []byte) error {
	if !p.validSize() || p.Size != len(body) {
		return ErrProtocol
	}
	header, err := json.Marshal(p)
	if err != nil || len(header) > maxHeader {
		return ErrProtocol
	}
	buf := make([]byte, 4, len(header)+4+len(body))
	binary.BigEndian.PutUint32(buf, uint32(len(header)))
	buf = append(buf, header...)
	buf = append(buf, body...)
	n, err := w.Write(buf)
	if err == nil && n != len(buf) {
		return io.ErrShortWrite
	}
	return err
}

func read(r io.Reader) (packet, error) {
	var p packet
	var prefix [4]byte
	if _, err := io.ReadFull(r, prefix[:]); err != nil {
		return p, err
	}
	n := binary.BigEndian.Uint32(prefix[:])
	if n < 1 || n > maxHeader {
		return p, ErrProtocol
	}
	buf := make([]byte, n)
	if _, err := io.ReadFull(r, buf); err != nil {
		return p, err
	}
	if json.Unmarshal(buf, &p) != nil || !p.validSize() {
		return p, ErrProtocol
	}
	if p.Input != nil {
		var fields struct {
			Input struct {
				X, Y *float64
				Code *int
			}
		}
		if json.Unmarshal(buf, &fields) != nil || !p.Input.Valid() {
			return p, ErrProtocol
		}
		switch p.Input.Kind {
		case "down", "up", "move":
			if fields.Input.X == nil || fields.Input.Y == nil || (p.Input.Kind != "move" && fields.Input.Code == nil) {
				return p, ErrProtocol
			}
		}
	}
	return p, nil
}

func EncodeFrame(frame image.Image) ([]byte, error) {
	var out bytes.Buffer
	for _, quality := range []int{76, 46, 24} {
		out.Reset()
		if err := jpeg.Encode(&out, frame, &jpeg.Options{Quality: quality}); err != nil {
			return nil, err
		}
		if out.Len() > 0 && out.Len() <= MaxImage {
			return out.Bytes(), nil
		}
	}
	return nil, ErrCapture
}

func imageFrame(r io.Reader, p packet) (image.Image, error) {
	if p.Type != "frame" || p.Picture == nil || !p.validSize() {
		return nil, ErrProtocol
	}
	data := make([]byte, p.Size)
	if _, err := io.ReadFull(r, data); err != nil {
		return nil, ErrLost
	}
	w, h := p.Picture.Box()
	config, err := jpeg.DecodeConfig(bytes.NewReader(data))
	if err != nil || config.Width <= 0 || config.Width > w || config.Height <= 0 || config.Height > h {
		return nil, ErrProtocol
	}
	result, err := jpeg.Decode(bytes.NewReader(data))
	if err != nil {
		return nil, ErrProtocol
	}
	return result, nil
}
