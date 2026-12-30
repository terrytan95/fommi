package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"runtime"
	"strings"
	"sync"
	"time"
	"unicode"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/rodrigocfd/windigo/win"
	"github.com/terrytan95/fommi/windows/internal/session"
	"golang.org/x/sys/windows"
)

var chinese bool
var wtsapi = windows.NewLazySystemDLL("wtsapi32.dll")
var registerSession = wtsapi.NewProc("WTSRegisterSessionNotification")
var unregisterSession = wtsapi.NewProc("WTSUnRegisterSessionNotification")

func tr(en, zh string) string {
	if chinese {
		return zh
	}
	return en
}

type application struct {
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
	chinese = locale&0x3ff == 4
	store, err := openVault()
	if err != nil {
		win.HWND(0).MessageBox(tr("Cannot open protected local data. Check for another running copy. No data was replaced.",
			"无法打开受保护的本地数据，请检查应用是否已运行。已保留原数据。"), "Fommi", co.MB_ICONERROR)
		return
	}
	defer windows.CloseHandle(store.lock)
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
		options := ui.OptsStatic().Text(text).Position(ui.Dpi(x, y)).Size(ui.Dpi(width, 25))
		if y > 600 {
			options.Layout(ui.LAY_HOLD_MOVE)
		}
		return ui.NewStatic(w, options)
	}
	combo := func(x, y, width int) *ui.ComboBox {
		return ui.NewComboBox(w, ui.OptsComboBox().Position(ui.Dpi(x, y)).Width(ui.DpiX(width)))
	}
	edit := func(x, y, width int) *ui.Edit {
		return ui.NewEdit(w, ui.OptsEdit().Position(ui.Dpi(x, y)).Width(ui.DpiX(width)))
	}
	button := func(text string, x, y, width int, callback func()) *ui.Button {
		options := ui.OptsButton().Text(text).Position(ui.Dpi(x, y)).Width(ui.DpiX(width))
		if y > 600 {
			options.Layout(ui.LAY_HOLD_MOVE)
		}
		b := ui.NewButton(w, options)
		b.On().BnClicked(callback)
		return b
	}
	label(tr("Computers", "电脑"), 18, 12, 152)
	a.computers = combo(18, 35, 152)
	label(tr("Name", "名称"), 182, 12, 110)
	a.name = edit(182, 35, 109)
	label(tr("Nickname", "昵称"), 303, 12, 115)
	a.nickname = edit(303, 35, 115)
	label(tr("LAN or Tailscale addresses", "局域网或 Tailscale 地址"), 430, 12, 259)
	a.addresses = edit(430, 35, 259)
	a.save = button(tr("Save", "保存"), 701, 34, 68, func() { a.saveComputer() })
	a.forget = button(tr("Unpair", "取消配对"), 779, 34, 78, a.unpair)
	a.connect = button(tr("Connect", "连接"), 867, 34, 135, a.toggleController)

	label(tr("Resolution", "分辨率"), 18, 78, 80)
	a.resolution = combo(101, 74, 142)
	label(tr("Rate", "帧率"), 254, 78, 45)
	a.rate = combo(299, 74, 104)
	a.text = edit(420, 74, 226)
	a.send = button(tr("Send text", "发送文本"), 657, 73, 98, a.sendText)
	label(tr("Click to focus · Esc releases", "点击画面聚焦，按 Esc 释放"), 766, 78, 260)
	a.status = label(tr("Choose a computer or save an address. A connection always requires approval.", "选择电脑或保存地址。每次连接都需双方确认。"), 18, 112, 965)
	black, _ := win.GetStockObject(co.STOCK_BLACK_BRUSH)
	a.surface = ui.NewControl(w, ui.OptsControl().Position(ui.Dpi(18, 139)).Size(ui.Dpi(1024, 494)).
		Layout(ui.LAY_RESIZE_RESIZE).ClassBrush(win.HBRUSH(black)))
	a.canvasEvents()
	a.share = button(tr("Allow requests", "允许新连接"), 18, 653, 151, a.toggleHost)
	a.review = button(tr("Review request", "核对请求"), 180, 653, 146, a.reviewIncoming)
	a.stop = button(tr("Stop guest", "停止共享"), 337, 653, 120, a.stopGuest)
	a.hostStatus = label(tr("Sharing off · TCP 49271", "未开启共享 · TCP 49271"), 475, 657, 555)
	a.login = ui.NewCheckBox(w, ui.OptsCheckBox().Text(tr("Open at sign-in", "登录时启动")).Position(ui.Dpi(18, 698)).Size(ui.Dpi(175, 26)).Layout(ui.LAY_HOLD_MOVE))
	a.login.On().BnClicked(func() { enabled := a.login.IsChecked(); a.loginPreference(&enabled) })
	a.pair = button(tr("Pair mobile", "配对移动设备"), 205, 694, 155, a.togglePairing)
	a.detail = label(tr("Unlock using Windows sign-in.", "请通过 Windows 登录解锁。"), 376, 698, 650)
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
		a.resolution.AddItem(tr("Auto", "自动"))
		for _, size := range session.Sizes {
			a.resolution.AddItem(fmt.Sprintf("%d × %d", size.Width, size.Height))
		}
		a.rate.AddItem(tr("Auto", "自动"))
		for _, rate := range session.Rates {
			a.rate.AddItem(fmt.Sprintf("%d fps", rate))
		}
		a.reload(-1)
		a.loginPreference(nil)
		a.hwnd.SetTimer(1, 300)
		// Watch only this logon session. Stop sharing if notifications are unavailable.
		registered, _, _ := registerSession.Call(uintptr(a.hwnd), 0)
		a.sessionWatch = registered != 0
		a.refresh()
		if !a.sessionWatch {
			a.share.Hwnd().EnableWindow(false)
			a.hostStatus.Hwnd().SetWindowText(tr("Sharing disabled. Windows session notifications unavailable.",
				"无法接收 Windows 会话通知，已禁用本机共享。"))
		}
		return 0
	})
	on.WmTimer(1, func() {
		if a.image != nil && time.Since(a.received) >= 3*time.Second {
			a.clearFrame()
			a.status.Hwnd().SetWindowText(tr("Media expired. Waiting for a new approval.", "画面已失效，等待重新确认。"))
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
		if (a.inbound != nil || a.outgoing != nil) && !a.ask("Fommi", tr("End all sessions and quit?", "结束全部会话并退出？")) {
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

func (a *application) reload(index int) {
	a.computers.DeleteAllItems()
	a.computers.AddItem(tr("+ New computer", "＋ 添加电脑"))
	for _, pc := range a.db.Computers {
		a.computers.AddItem(pc.displayName())
	}
	a.computers.SelectIndex(index + 1)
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
		a.status.Hwnd().SetWindowText(tr("Enter a name and one to eight host names or IP addresses without ports.", "输入名称和 1 至 8 个主机名或 IP 地址，无需端口。"))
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
	a.status.Hwnd().SetWindowText(tr("Saved locally. Verify both fingerprints on connection.", "已保存在本机。连接时请核对两行设备指纹。"))
	return true
}
func (a *application) unpair() {
	if a.index < 0 || a.outgoing != nil || !a.ask("Fommi", tr("Remove this host's saved fingerprint? Check both devices again before connecting.", "移除此被控端的指纹？下次连接前请重新核实身份。")) {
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
	a.status.Hwnd().SetWindowText(tr("Cannot update protected data. Existing records were kept.", "无法保存受保护数据，已保留原记录。"))
}
func problem(err error) string {
	switch {
	case err == nil || errors.Is(err, context.Canceled):
		return tr("Session ended.", "会话已结束。")
	case errors.Is(err, session.ErrChanged):
		return tr("Certificate changed. Verify the host before unpairing.", "证书已变化。请核实被控端身份后再取消配对。")
	case errors.Is(err, session.ErrIdentity):
		return tr("Could not verify the device certificate.", "无法验证设备证书。")
	case errors.Is(err, session.ErrDenied):
		return tr("The request was declined or the host stopped sharing.", "请求被拒绝或被控端已停止共享。")
	case errors.Is(err, session.ErrCapture):
		return tr("The main display is unavailable.", "主显示器不可用。")
	case errors.Is(err, session.ErrPicture):
		return tr("Unsupported picture settings. Try Auto.", "画质不受支持，请尝试自动。")
	case errors.Is(err, session.ErrProtocol):
		return tr("Check the Fommi version on both devices.", "请检查两台设备的 Fommi 版本。")
	default:
		return tr("Connection failed. Check the address, route, access policy and host approval.", "连接失败。请检查地址、路由、网络策略和被控端授权。")
	}
}
func comparisonText(c session.Comparison) string {
	return fmt.Sprintf(tr("Host\n%s\n\nController\n%s\n\nDoes every group match on both devices?", "被控端\n%s\n\n控制端\n%s\n\n两台设备上的每一组指纹都一致吗？"), c.Host, c.Controller)
}
