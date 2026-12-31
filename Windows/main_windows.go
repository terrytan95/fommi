package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"runtime"
	"slices"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/rodrigocfd/windigo/win"
	"github.com/terrytan95/fommi/paircode"
	"github.com/terrytan95/fommi/windows/internal/session"
	"golang.org/x/sys/windows"
)

var wtsapi = windows.NewLazySystemDLL("wtsapi32.dll")
var registerSession = wtsapi.NewProc("WTSRegisterSessionNotification")
var unregisterSession = wtsapi.NewProc("WTSUnRegisterSessionNotification")

type application struct {
	codePanel                                        *codePanel
	code                                             *ui.Button
	directory                                        *ui.Button
	updates                                          *ui.Button
	closeDirectory                                   func()
	languages                                        *ui.ComboBox
	translations                                     []func()
	db                                               *vault
	login                                            *ui.CheckBox
	pair                                             *ui.Button
	detail                                           *ui.Static
	pairing                                          *pairingView
	window                                           *ui.Main
	hwnd                                             win.HWND
	tasks                                            chan func()
	done                                             chan struct{}
	workers                                          sync.WaitGroup
	computers, resolution, rate                      *ui.ComboBox
	name, nickname, addresses, text                  *ui.Edit
	connect, save, forget, share, stop, review, send *ui.Button
	status, hostStatus                               *ui.Static
	surface                                          *ui.Control
	image                                            *bitmap
	received                                         time.Time
	index                                            int
	current                                          session.Picture
	sessionWatch                                     bool
	dark                                             bool
	darkBrush                                        win.HBRUSH
	listener                                         net.Listener
	inbound                                          *incoming
	outgoing                                         *outgoing
	tracking                                         bool
	buttons                                          int
	lastMove                                         time.Time
}

const dispatch = co.WM_APP + 77

func main() {
	runtime.LockOSThread()
	win.SetProcessDpiAwarenessContext(co.DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2)
	locale, _, _ := windows.NewLazySystemDLL("kernel32.dll").NewProc("GetUserDefaultUILanguage").Call()
	systemLanguage = uint16(locale)
	language = preferredLanguage("", systemLanguage)
	store, err := openVault()
	if err != nil {
		win.HWND(0).MessageBox(tr("Cannot open protected local data. Check for another running copy. No data was replaced."), "Fommi", co.MB_ICONERROR)
		return
	}
	defer windows.CloseHandle(store.lock)
	language = preferredLanguage(store.Language, systemLanguage)
	a := &application{db: store, tasks: make(chan func(), 32), done: make(chan struct{}), index: -1, current: session.Auto()}
	a.build()
	a.window.RunAsMain()
	a.workers.Wait()
}

func (a *application) post(f func()) bool {
	select {
	case <-a.done:
		return false
	case a.tasks <- f:
		return a.hwnd.PostMessage(dispatch, 0, 0) == nil
	}
}

func (a *application) onUI(ctx context.Context, work func()) bool {
	completed := make(chan struct{})
	if !a.post(func() {
		defer close(completed)
		if ctx.Err() == nil {
			work()
		}
	}) {
		return false
	}
	select {
	case <-ctx.Done():
		return false
	case <-a.done:
		return false
	case <-completed:
		return ctx.Err() == nil
	}
}

func (a *application) ask(title, text string) bool {
	response, err := a.hwnd.MessageBox(text, title, co.MB_YESNO|co.MB_DEFBUTTON2|co.MB_ICONQUESTION)
	return err == nil && response == co.ID_YES
}

func (a *application) build() {
	opts := ui.OptsMain().Title("Fommi").Center(true).Size(ui.Dpi(1060, 751)).
		Style(co.WS_OVERLAPPEDWINDOW | co.WS_VISIBLE | co.WS_CLIPCHILDREN)
	if module, err := win.GetModuleHandle(""); err == nil {
		if _, err = module.LoadIcon(win.IconResId(101)); err == nil {
			opts.ClassIconId(101)
		}
	}
	w := ui.NewMain(opts)
	a.window = w
	label := func(text string, x, y, width int) *ui.Static {
		options := ui.OptsStatic().Text(tr(text)).Position(ui.Dpi(x, y)).Size(ui.Dpi(width, 25))
		if y > 600 {
			options.Layout(ui.LAY_HOLD_MOVE)
		}
		control := ui.NewStatic(w, options)
		a.translations = append(a.translations, func() {
			if control == a.status && a.outgoing != nil || control == a.hostStatus && a.inbound != nil || control == a.detail && (a.pairing != nil || a.outgoing != nil && a.outgoing.showingPins) {
				return
			}
			control.Hwnd().SetWindowText(tr(text))
		})
		return control
	}
	combo := func(x, y, width int) *ui.ComboBox {
		return ui.NewComboBox(w, ui.OptsComboBox().Position(ui.Dpi(x, y)).Width(ui.DpiX(width)))
	}
	edit := func(x, y, width int) *ui.Edit {
		return ui.NewEdit(w, ui.OptsEdit().Position(ui.Dpi(x, y)).Width(ui.DpiX(width)))
	}
	button := func(text string, x, y, width int, callback func()) *ui.Button {
		options := ui.OptsButton().Text(tr(text)).Position(ui.Dpi(x, y)).Width(ui.DpiX(width))
		if y > 600 {
			options.Layout(ui.LAY_HOLD_MOVE)
		}
		b := ui.NewButton(w, options)
		b.On().BnClicked(callback)
		a.translations = append(a.translations, func() { b.SetText(tr(text)) })
		return b
	}
	label("Computers", 18, 12, 152)
	a.computers = combo(18, 35, 152)
	label("Name", 182, 12, 110)
	a.name = edit(182, 35, 109)
	label("Nickname", 303, 12, 115)
	a.nickname = edit(303, 35, 115)
	label("LAN or Tailscale addresses", 430, 12, 259)
	a.addresses = edit(430, 35, 259)
	a.save = button("Save", 701, 34, 68, func() { a.saveComputer() })
	a.forget = button("Unpair", 779, 34, 78, a.unpair)
	a.connect = button("Connect", 867, 34, 135, a.toggleController)

	label("Resolution", 18, 78, 80)
	a.resolution = combo(101, 74, 142)
	label("Rate", 254, 78, 45)
	a.rate = combo(299, 74, 104)
	a.text = edit(420, 74, 226)
	a.send = button("Send text", 657, 73, 98, a.sendText)
	label("Click to focus · Esc releases", 766, 78, 260)
	a.status = label("Choose a computer or enter a pairing code.", 18, 112, 679)
	a.code = button("Pairing code", 711, 105, 114, a.showCodePanel)
	a.directory = button("Tailscale", 835, 105, 88, a.showTailnet)
	a.updates = button("Updates", 933, 105, 83, a.showUpdates)
	black, _ := win.GetStockObject(co.STOCK_BLACK_BRUSH)
	a.surface = ui.NewControl(w, ui.OptsControl().Position(ui.Dpi(18, 139)).Size(ui.Dpi(1024, 494)).
		Layout(ui.LAY_RESIZE_RESIZE).ClassBrush(win.HBRUSH(black)))
	a.canvasEvents()
	a.share = button("Allow requests", 18, 653, 151, a.toggleHost)
	a.review = button("Review request", 180, 653, 146, a.reviewIncoming)
	a.stop = button("End session", 337, 653, 120, a.stopGuest)
	a.hostStatus = label("Sharing off · TCP 49271", 475, 657, 380)
	button("Trusted devices", 865, 653, 162, a.manageTrust)
	a.login = ui.NewCheckBox(w, ui.OptsCheckBox().Text(tr("Open at sign-in")).Position(ui.Dpi(18, 698)).Size(ui.Dpi(175, 26)).Layout(ui.LAY_HOLD_MOVE))
	a.login.On().BnClicked(func() { enabled := a.login.IsChecked(); a.loginPreference(&enabled) })
	a.pair = button("Pair mobile", 205, 694, 155, a.togglePairing)
	a.detail = label("Unlock using Windows sign-in.", 376, 698, 401)
	label("Language", 789, 698, 79)
	a.languages = ui.NewComboBox(w, ui.OptsComboBox().Position(ui.Dpi(870, 694)).Width(ui.DpiX(159)).Layout(ui.LAY_HOLD_MOVE))
	a.languages.On().CbnSelChange(a.changeLanguage)
	a.computers.On().CbnSelChange(func() { a.load(a.computers.SelectedIndex() - 1) })
	a.resolution.On().CbnSelChange(a.changePicture)
	a.rate.On().CbnSelChange(a.changePicture)
	a.appearanceEvents()
	a.events()
}

func (a *application) events() {
	on := a.window.On()
	on.Wm(dispatch, func(p ui.Wm) uintptr {
		select {
		case f := <-a.tasks:
			f()
		default:
		}
		return 0
	})
	on.WmGetMinMaxInfo(func(p ui.WmGetMinMaxInfo) {
		p.Info().PtMinTrackSize = win.POINT{X: int32(ui.DpiX(1040)), Y: int32(ui.DpiY(593))}
	})
	on.WmCreate(func(p ui.WmCreate) int {
		a.hwnd = a.window.Hwnd()
		a.darkBrush, _ = win.CreateBrushIndirect(&win.LOGBRUSH{Style: co.BRS_SOLID, Color: background})
		a.applyAppearance()
		a.name.LimitText(128)
		a.nickname.LimitText(64)
		a.addresses.LimitText(2048)
		a.text.LimitText(512)
		a.fillOptions()
		a.reload(-1)
		a.loginPreference(nil)
		a.hwnd.SetTimer(1, 300)
		// Watch only this logon session. Stop sharing if notifications are unavailable.
		registered, _, _ := registerSession.Call(uintptr(a.hwnd), 0)
		a.sessionWatch = registered != 0
		a.refresh()
		if !a.sessionWatch {
			a.share.Hwnd().EnableWindow(false)
			a.hostStatus.Hwnd().SetWindowText(tr("Sharing disabled. Windows session notifications unavailable."))
		}
		return 0
	})
	on.WmTimer(1, func() {
		if a.image != nil && time.Since(a.received) >= 3*time.Second {
			a.clearFrame()
			a.status.Hwnd().SetWindowText(tr("Media expired. Waiting for a new approval."))
		}
	})
	on.WmSize(func(p ui.WmSize) {
		if p.Request() == co.SIZE_REQ_MINIMIZED {
			a.stopPairing()
			if a.codePanel != nil {
				a.codePanel.close()
			}
		}
	})
	on.WmActivateApp(func(p ui.WmActivateApp) {
		if !p.IsBeingActivated() {
			a.blur()
		}
	})
	on.Wm(co.WM_WTSSESSION_CHANGE, func(p ui.Wm) uintptr {
		switch co.WTS(p.WParam) {
		case co.WTS_SESSION_LOCK, co.WTS_SESSION_LOGOFF, co.WTS_REMOTE_DISCONNECT, co.WTS_CONSOLE_DISCONNECT:
			a.stopAll()
		}
		return 0
	})
	on.Wm(co.WM_POWERBROADCAST, func(p ui.Wm) uintptr {
		if co.PBT(p.WParam) == co.PBT_APMSUSPEND {
			a.stopAll()
		}
		return 1
	})
	on.WmClose(func() {
		if (a.inbound != nil || a.outgoing != nil) && !a.ask("Fommi", tr("End all sessions and quit?")) {
			return
		}
		a.stopAll()
		a.hwnd.DestroyWindow()
	})
	on.WmDestroy(func() {
		unregisterSession.Call(uintptr(a.hwnd))
		a.hwnd.KillTimer(1)
		a.stopAll()
		if a.darkBrush != 0 {
			a.darkBrush.DeleteObject()
		}
		close(a.done)
	})
}

func (a *application) selectPicture(p session.Picture) {
	a.current = p
	a.resolution.SelectIndex(0)
	for i, size := range session.Sizes {
		if size.ID == p.Resolution {
			a.resolution.SelectIndex(i + 1)
			break
		}
	}
	a.rate.SelectIndex(0)
	for i, rate := range session.Rates {
		if rate == p.Rate {
			a.rate.SelectIndex(i + 1)
			break
		}
	}
}

func (a *application) changePicture() {
	r, f := a.resolution.SelectedIndex(), a.rate.SelectedIndex()
	if r < 0 || f < 0 || r > len(session.Sizes) || f > len(session.Rates) {
		return
	}
	next := session.Auto()
	if r != 0 {
		next.Resolution = session.Sizes[r-1].ID
	}
	if f != 0 {
		next.Rate = session.Rates[f-1]
	}
	if a.outgoing != nil && !a.outgoing.peer.SetPicture(next) {
		a.selectPicture(a.current)
		return
	}
	a.current = next
}

func (a *application) fillComputers(index int) {
	a.computers.DeleteAllItems()
	a.computers.AddItem(tr("+ New computer"))
	for _, pc := range a.db.Computers {
		a.computers.AddItem(pc.displayName())
	}
	a.computers.SelectIndex(index + 1)
}
func (a *application) reload(index int) {
	a.fillComputers(index)
	a.load(index)
}
func (a *application) load(i int) {
	a.index = i
	pc := computer{Picture: session.Auto()}
	if i >= 0 {
		pc = a.db.Computers[i]
	}
	a.name.SetText(pc.Name)
	a.nickname.SetText(pc.Nickname)
	a.addresses.SetText(strings.Join(pc.Addresses, ", "))
	a.selectPicture(pc.Picture)
	a.refresh()
}

func endpoints(addresses string) ([]string, error) {
	var result []string
	for _, raw := range strings.Split(addresses, ",") {
		addr := strings.ToLower(strings.TrimSpace(raw))
		if len(result) >= 8 || len(addr) == 0 || len(addr) > 253 {
			return nil, session.ErrNetwork
		}
		if _, err := netip.ParseAddr(addr); err != nil {
			if !strings.ContainsAny(addr, "abcdefghijklmnopqrstuvwxyz") {
				return nil, session.ErrNetwork
			}
			for _, label := range strings.Split(strings.TrimSuffix(addr, "."), ".") {
				if len(label) == 0 || len(label) > 63 || strings.HasPrefix(label, "-") || strings.HasSuffix(label, "-") {
					return nil, session.ErrNetwork
				}
				for _, c := range label {
					if !(c >= 'a' && c <= 'z' || c >= '0' && c <= '9' || c == '-') {
						return nil, session.ErrNetwork
					}
				}
			}
		}
		result = append(result, addr)
	}
	return result, nil
}

func (a *application) saveComputer() bool {
	name := strings.TrimSpace(a.name.Text())
	nickname := strings.TrimSpace(a.nickname.Text())
	addresses, err := endpoints(a.addresses.Text())
	if err != nil || name == "" || strings.IndexFunc(name, unicode.IsControl) >= 0 || len([]rune(nickname)) > 64 || strings.IndexFunc(nickname, unicode.IsControl) >= 0 {
		a.status.Hwnd().SetWindowText(tr("Enter a name and one to eight host names or IP addresses without ports."))
		return false
	}
	before := append([]computer(nil), a.db.Computers...)
	index := a.index
	if index < 0 {
		index = len(a.db.Computers)
		a.db.Computers = append(a.db.Computers, computer{})
	}
	pc := &a.db.Computers[index]
	pc.Name, pc.Nickname, pc.Addresses, pc.Picture = name, nickname, addresses, a.current
	if err = a.db.save(); err != nil {
		a.db.Computers = before
		a.storageError()
		return false
	}
	a.reload(index)
	a.status.Hwnd().SetWindowText(tr("Saved locally. Verify both fingerprints on connection."))
	return true
}
func (a *application) unpair() {
	if a.index < 0 || a.outgoing != nil || !a.ask("Fommi", tr("Remove this host's saved fingerprint? Check both devices again before connecting.")) {
		return
	}
	pc := &a.db.Computers[a.index]
	old := pc.Pin
	pc.Pin = nil
	if a.db.save() != nil {
		pc.Pin = old
		a.storageError()
	}
	a.refresh()
}
func (a *application) storageError() {
	a.status.Hwnd().SetWindowText(tr("Cannot update protected data. Existing records were kept."))
}
func problem(err error) string {
	switch {
	case err == nil || errors.Is(err, context.Canceled):
		return tr("Session ended.")
	case errors.Is(err, errAddressLimit):
		return tr("This computer already has eight addresses. Remove one before pairing.")
	case errors.Is(err, session.ErrTrustUnsupported):
		return tr("Update Fommi on the computer or choose This session only.")
	case errors.Is(err, paircode.ErrCode):
		return tr("Invalid or expired pairing code.")
	case errors.Is(err, session.ErrChanged):
		return tr("Certificate changed. Verify the host before unpairing.")
	case errors.Is(err, session.ErrIdentity):
		return tr("Could not verify the device certificate.")
	case errors.Is(err, session.ErrDenied):
		return tr("The request was declined or the host stopped sharing.")
	case errors.Is(err, session.ErrCapture):
		return tr("The main display is unavailable.")
	case errors.Is(err, session.ErrPicture):
		return tr("Unsupported picture settings. Try Auto.")
	case errors.Is(err, session.ErrProtocol):
		return tr("Check the Fommi version on both devices.")
	default:
		return tr("Connection failed. Check the address, route, access policy and host approval.")
	}
}
func comparisonText(c session.Comparison) string {
	return fmt.Sprintf(tr("Host\n%s\n\nController\n%s\n\nDoes every group match on both devices?"), c.Host, c.Controller)
}

func (a *application) fillOptions() {
	a.languages.DeleteAllItems()
	a.languages.AddItem(tr("Follow system"), "简体中文", "繁體中文", "English")
	a.languages.SelectIndex(0)
	for i, id := range languageIDs {
		if id == a.db.Language {
			a.languages.SelectIndex(i)
			break
		}
	}
	a.resolution.DeleteAllItems()
	a.resolution.AddItem(tr("Auto"))
	for _, size := range session.Sizes {
		a.resolution.AddItem(fmt.Sprintf("%d × %d", size.Width, size.Height))
	}
	a.rate.DeleteAllItems()
	a.rate.AddItem(tr("Auto"))
	for _, rate := range session.Rates {
		a.rate.AddItem(fmt.Sprintf(tr("%d fps"), rate))
	}
	a.selectPicture(a.current)
}

func (a *application) changeLanguage() {
	i := a.languages.SelectedIndex()
	if i < 0 || i >= len(languageIDs) || languageIDs[i] == a.db.Language {
		return
	}
	previous := a.db.Language
	a.db.Language = languageIDs[i]
	if a.db.save() != nil {
		a.db.Language = previous
		a.fillOptions()
		a.storageError()
		return
	}
	language = preferredLanguage(a.db.Language, systemLanguage)
	for _, update := range a.translations {
		update()
	}
	a.login.Hwnd().SetWindowText(tr("Open at sign-in"))
	a.fillOptions()
	// Keep unsaved text, the current connection and input state intact.
	a.fillComputers(a.index)
	if a.pairing != nil {
		a.pair.SetText(tr("Close code"))
		a.detail.Hwnd().SetWindowText(tr("Scan in Fommi within 2 min. No screen access."))
	}
	a.refresh()
}

func (a *application) manageTrust() {
	w := ui.NewModal(a.window, ui.OptsModal().Title(tr("Trusted devices")).Size(ui.Dpi(520, 220)))
	ui.NewStatic(w, ui.OptsStatic().Text(tr("While sharing is on, trusted devices can view the main display and use the keyboard and pointer without asking. End session keeps trust.")).Position(ui.Dpi(20, 18)).Size(ui.Dpi(475, 72)))
	list := ui.NewComboBox(w, ui.OptsComboBox().Position(ui.Dpi(20, 96)).Width(ui.DpiX(475)))
	remove := ui.NewButton(w, ui.OptsButton().Text(tr("Revoke")).Position(ui.Dpi(20, 143)).Width(ui.DpiX(140)))
	all := ui.NewButton(w, ui.OptsButton().Text(tr("Revoke all")).Position(ui.Dpi(170, 143)).Width(ui.DpiX(145)))
	done := ui.NewButton(w, ui.OptsButton().Text(tr("Done")).Position(ui.Dpi(360, 143)).Width(ui.DpiX(135)))
	var shown []session.Comparison
	refresh := func() {
		shown = slices.Clone(a.db.Trusted)
		list.DeleteAllItems()
		for _, peer := range shown {
			list.AddItem(peer.Controller.String())
		}
		if len(shown) == 0 {
			list.AddItem(tr("No trusted devices"))
		}
		list.SelectIndex(0)
		remove.Hwnd().EnableWindow(len(shown) > 0)
		all.Hwnd().EnableWindow(len(shown) > 0)
	}
	revoke := func(every bool) {
		i := list.SelectedIndex()
		if i < 0 || i >= len(shown) {
			return
		}
		prompt := tr("Revoke trust for all devices and end their current sessions?")
		if !every {
			prompt = tr("Revoke trust for this device and end its current session?") + "\n\n" + tr("Controller") + "\n" + shown[i].Controller.String()
		}
		answer, err := w.Hwnd().MessageBox(prompt, tr("Trusted devices"), co.MB_YESNO|co.MB_DEFBUTTON2|co.MB_ICONQUESTION)
		if err != nil || answer != co.ID_YES {
			return
		}
		next := slices.DeleteFunc(slices.Clone(a.db.Trusted), func(peer session.Comparison) bool {
			if !every && peer != shown[i] {
				return false
			}
			if a.inbound != nil && (a.inbound.compare == peer || a.inbound.bridge == peer) {
				a.stopGuest()
			}
			return true
		})
		if a.db.replaceTrust(next) != nil {
			a.stopListening()
			w.Hwnd().MessageBox(tr("Trust may still be saved. Keep sharing off and try revoking again."), "Fommi", co.MB_OK|co.MB_ICONERROR)
		}
		refresh()
	}
	remove.On().BnClicked(func() { revoke(false) })
	all.On().BnClicked(func() { revoke(true) })
	done.On().BnClicked(func() { w.Hwnd().PostMessage(co.WM_CLOSE, 0, 0) })
	w.On().WmCreate(func(ui.WmCreate) int { refresh(); return 0 })
	w.ShowModal()
}
