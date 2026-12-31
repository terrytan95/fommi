package main

import (
	"bytes"
	"context"
	"errors"
	"io"
	"os/exec"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"time"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/rodrigocfd/windigo/win"
	"github.com/terrytan95/fommi/windows/internal/session"
	"github.com/terrytan95/fommi/windows/internal/tailnet"
	"golang.org/x/sys/windows"
)

// The binding is inside the existing per-user DPAPI vault. Directory contents are temporary.
type tailnetBinding struct {
	Account string
	OAuth   *tailnet.Credential
}

type tailnetCheck struct {
	node    tailnet.Node
	address string
	peer    session.Fingerprint
	control bool
	expiry  time.Time
}

func tailscaleProgram(name string) (string, error) {
	root, err := windows.KnownFolderPath(windows.FOLDERID_ProgramFiles, 0)
	if err != nil {
		return "", err
	}
	return filepath.Join(root, "Tailscale", name), nil
}

func readTailnet(ctx context.Context, b tailnetBinding) (tailnet.Directory, error) {
	if b.OAuth != nil {
		return tailnet.All(ctx, *b.OAuth, nil)
	}
	exe, err := tailscaleProgram("tailscale.exe")
	if err != nil {
		return tailnet.Directory{}, err
	}
	child, stop := context.WithTimeout(ctx, 8*time.Second)
	defer stop()
	cmd := exec.CommandContext(child, exe, "status", "--json")
	cmd.SysProcAttr = &syscall.SysProcAttr{HideWindow: true}
	pipe, err := cmd.StdoutPipe()
	if err != nil {
		return tailnet.Directory{}, err
	}
	if err = cmd.Start(); err != nil {
		return tailnet.Directory{}, err
	}
	var buffer bytes.Buffer
	_, err = io.Copy(&buffer, io.LimitReader(pipe, tailnet.Limit+1))
	if err != nil || buffer.Len() > tailnet.Limit {
		stop()
	}
	if cmd.Wait() != nil || err != nil {
		return tailnet.Directory{}, tailnet.ErrUnavailable
	}
	return tailnet.Local(buffer.Bytes())
}

func (a *application) saveBinding(b *tailnetBinding) bool {
	old := a.db.Tailnet
	a.db.Tailnet = b
	if a.db.save() != nil {
		a.db.Tailnet = old
		return false
	}
	return true
}

func (a *application) tailnetRecord(node tailnet.Node, peer *session.Fingerprint) (int, error) {
	match := -1
	for i, c := range a.db.Computers {
		found := c.Pin != nil && peer != nil && *c.Pin == *peer
		for _, endpoint := range c.Addresses {
			if node.HasAddress(endpoint) {
				found = true
			}
		}
		if !found {
			continue
		}
		if match >= 0 || peer != nil && c.Pin != nil && *peer != *c.Pin {
			return -1, session.ErrChanged
		}
		match = i
	}
	return match, nil
}

func (a *application) requestFromTailnet(check tailnetCheck) {
	if a.outgoing != nil || a.inbound != nil || a.pairing != nil ||
		!time.Now().Before(check.expiry) || !check.node.HasAddress(check.address) {
		return
	}
	idx, err := a.tailnetRecord(check.node, &check.peer)
	if err != nil {
		a.status.Hwnd().SetWindowText(problem(err))
		return
	}
	if idx < 0 {
		idx = len(a.db.Computers)
		a.db.Computers = append(a.db.Computers, computer{Name: check.node.Name, Addresses: []string{check.address}, Picture: session.Auto()})
		if a.db.save() != nil {
			a.db.Computers = a.db.Computers[:idx]
			a.storageError()
			return
		}
	}
	a.reload(idx)
	record := a.db.Computers[idx]
	record.Addresses = []string{check.address}
	for _, ip := range check.node.Addresses {
		if ip.String() != check.address {
			record.Addresses = append(record.Addresses, ip.String())
		}
	}
	a.connectTarget(idx, record, true, check.address, &check.peer, "", false)
}

func (a *application) showTailnet() {
	if a.outgoing != nil || a.inbound != nil || a.pairing != nil || a.closeDirectory != nil {
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	w := ui.NewModal(a.window, ui.OptsModal().Title("Fommi · Tailscale").Size(ui.Dpi(870, 553)))
	closeWindow := func() { cancel(); w.Hwnd().PostMessage(co.WM_CLOSE, 0, 0) }
	a.closeDirectory = closeWindow
	defer func() { a.closeDirectory = nil }()
	label := func(text string, x, y, width int) *ui.Static {
		return ui.NewStatic(w, ui.OptsStatic().Text(tr(text)).Position(ui.Dpi(x, y)).Size(ui.Dpi(width, 25)))
	}
	button := func(text string, x, y, width int) *ui.Button {
		return ui.NewButton(w, ui.OptsButton().Text(tr(text)).Position(ui.Dpi(x, y)).Width(ui.DpiX(width)))
	}
	open := button("Open Tailscale", 16, 15, 161)
	local := button("Link current account", 188, 15, 196)
	login := button("Sign in to Tailscale", 397, 15, 191)
	unlink := button("Unlink Tailscale", 683, 15, 169)
	label("Full directory requires an OAuth client with only devices:core:read. Fommi saves it with Windows data protection.", 16, 54, 838)
	label("Client ID", 16, 89, 77)
	id := ui.NewEdit(w, ui.OptsEdit().Position(ui.Dpi(94, 85)).Width(ui.DpiX(164)))
	label("Client secret", 272, 89, 107)
	secret := ui.NewEdit(w, ui.OptsEdit().CtrlStyle(co.ES_PASSWORD|co.ES_AUTOHSCROLL).Position(ui.Dpi(384, 85)).Width(ui.DpiX(261)))
	link := button("Link device directory", 658, 84, 194)
	status := label("Select a device to check Fommi. Trusted devices can reconnect without approval.", 16, 122, 838)
	table := ui.NewListView(w, ui.OptsListView().Position(ui.Dpi(16, 151)).Size(ui.Dpi(836, 256)).
		CtrlStyle(co.LVS_REPORT|co.LVS_SINGLESEL|co.LVS_NOSORTHEADER|co.LVS_SHOWSELALWAYS).
		CtrlExStyle(co.LVS_EX_FULLROWSELECT|co.LVS_EX_DOUBLEBUFFER).
		Column(tr("Name"), ui.DpiX(158)).Column("OS", ui.DpiX(95)).Column("Tailscale", ui.DpiX(149)).
		Column(tr("Network"), ui.DpiX(101)).Column("Fommi", ui.DpiX(299)))
	label("A non-response does not prove that Fommi is missing. Requesting a session adds new computers to your list.", 16, 418, 838)
	refresh := button("Refresh devices", 16, 456, 158)
	check := button("Check Fommi", 186, 456, 155)
	connect := button("Request control", 354, 456, 180)
	done := button("Done", 730, 456, 122)
	info := label("Only the selected device will be contacted.", 16, 506, 838)

	var rows []tailnet.Node
	var ready *tailnetCheck
	var requested *tailnetCheck
	busy := false
	selected := func() int {
		sel := table.SelectedItems()
		if len(sel) != 1 || sel[0].Index() < 0 || sel[0].Index() >= len(rows) {
			return -1
		}
		return sel[0].Index()
	}
	update := func() {
		linked := a.db.Tailnet != nil
		for _, h := range []win.HWND{local.Hwnd(), id.Hwnd(), secret.Hwnd(), link.Hwnd()} {
			h.EnableWindow(!linked && !busy)
		}
		refresh.Hwnd().EnableWindow(linked && !busy)
		unlink.Hwnd().EnableWindow(linked && !busy)
		table.Hwnd().EnableWindow(!busy)
		i := selected()
		check.Hwnd().EnableWindow(!busy && i >= 0 && rows[i].CanCheck())
		connect.Hwnd().EnableWindow(!busy && i >= 0 && ready != nil && ready.node.ID == rows[i].ID && time.Now().Before(ready.expiry))
	}
	reset := func() {
		rows = nil
		ready = nil
		table.DeleteAllItems()
		connect.SetText(tr("Request control"))
	}
	show := func(d tailnet.Directory) {
		reset()
		rows = d.Nodes
		name := tr("Visible on this PC")
		if strings.HasPrefix(d.Binding, "oauth:") {
			name = tr("All devices in a tailnet")
		}
		status.Hwnd().SetWindowText(name + " · " + d.Account)
		for _, n := range rows {
			online := tr("Status unknown")
			if n.Online != nil {
				if *n.Online {
					online = tr("Online")
				} else {
					online = tr("Offline")
				}
			}
			state := tr("Fommi and remote control not checked")
			switch {
			case n.Self:
				state = tr("This device · Fommi installed")
			case !n.Desktop():
				state = tr("Fommi unknown · Hosting unsupported")
			case !n.CanCheck():
				state = tr("Fommi unconfirmed · Cannot request a session")
			}
			table.AddItem(n.Name, n.OS, n.Address(), online, state)
		}
	}
	load := func(b tailnetBinding, action string) {
		if busy || ctx.Err() != nil {
			return
		}
		var chosen tailnet.Node
		var pin *session.Fingerprint
		if action != "load" {
			i := selected()
			if i < 0 || !rows[i].CanCheck() {
				return
			}
			chosen = rows[i]
			if action == "request" && (ready == nil || chosen.ID != ready.node.ID || !time.Now().Before(ready.expiry)) {
				return
			}
			idx, err := a.tailnetRecord(chosen, nil)
			if err != nil {
				info.Hwnd().SetWindowText(problem(err))
				return
			}
			if idx >= 0 {
				pin = a.db.Computers[idx].Pin
			}
		}
		busy = true
		update()
		info.Hwnd().SetWindowText(tr("Checking device…"))
		a.workers.Add(1)
		go func() {
			defer a.workers.Done()
			d, err := readTailnet(ctx, b)
			if err == nil && b.Account != "" && b.Account != d.Binding {
				err = tailnet.ErrUnavailable
			}
			index := -1
			var answer tailnetCheck
			var probeErr error
			if err == nil && action != "load" {
				for i, n := range d.Nodes {
					if n.ID == chosen.ID && n.Name == chosen.Name && n.OS == chosen.OS && slices.Equal(n.Addresses, chosen.Addresses) && n.CanCheck() {
						index = i
					}
				}
				if index < 0 {
					err = tailnet.ErrUnavailable
				} else if action == "check" {
					answer.node = chosen
					answer.peer, answer.control, answer.address, probeErr = session.Availability(ctx, chosen.Addresses, session.Port, pin)
					answer.expiry = time.Now().Add(30 * time.Second)
				}
			}
			a.onUI(ctx, func() {
				busy = false
				defer update()
				if err != nil {
					reset()
					status.Hwnd().SetWindowText(tr("Could not load this directory. Check Tailscale, the account and the read-only credential."))
					info.Hwnd().SetWindowText(tr("Only the selected device will be contacted."))
					return
				}
				if b.Account == "" {
					b.Account = d.Binding
					if !a.saveBinding(&b) {
						info.Hwnd().SetWindowText(tr("Cannot update protected data. Existing records were kept."))
						return
					}
					id.SetText("")
				}
				if action == "request" {
					if ready == nil || !time.Now().Before(ready.expiry) {
						info.Hwnd().SetWindowText(tr("Status expired · Check again"))
						return
					}
					if a.unsavedComputer() {
						info.Hwnd().SetWindowText(tr("Save or discard your edits before connecting."))
						return
					}
					requested = ready
					closeWindow()
					return
				}
				show(d)
				info.Hwnd().SetWindowText(tr("Only the selected device will be contacted."))
				if index < 0 {
					return
				}
				table.Item(index).Select(true).EnsureVisible()
				state := tr("Fommi unconfirmed · Cannot request a session")
				if probeErr == nil {
					_, probeErr = a.tailnetRecord(chosen, &answer.peer)
				}
				if probeErr == nil {
					ready = &answer
					state = tr("Fommi responded · Verify identity")
					if answer.control {
						state += " · " + tr("Request control")
					} else {
						state += " · " + tr("View only")
						connect.SetText(tr("Request view"))
					}
				} else if errors.Is(probeErr, session.ErrBusy) {
					state = tr("Computer busy · Try again later")
				} else if errors.Is(probeErr, session.ErrChanged) {
					state = problem(session.ErrChanged)
				}
				table.Item(index).SetText(4, state)
				info.Hwnd().SetWindowText(state)
			})
		}()
	}
	local.On().BnClicked(func() { load(tailnetBinding{}, "load") })
	link.On().BnClicked(func() {
		b := tailnetBinding{OAuth: &tailnet.Credential{ID: strings.TrimSpace(id.Text()), Secret: strings.TrimSpace(secret.Text())}}
		secret.SetText("")
		load(b, "load")
	})
	open.On().BnClicked(func() {
		exe, err := tailscaleProgram("tailscale-ipn.exe")
		if err == nil {
			cmd := exec.Command(exe)
			if cmd.Start() == nil {
				_ = cmd.Process.Release()
				return
			}
		}
		info.Hwnd().SetWindowText(tr("Open the official Tailscale client and sign in."))
	})
	login.On().BnClicked(func() {
		url, _ := windows.UTF16PtrFromString("https://console.tailscale.com/admin/settings/trust-credentials")
		if windows.ShellExecute(windows.Handle(w.Hwnd()), nil, url, nil, nil, 1) != nil {
			info.Hwnd().SetWindowText(tr("Open the official Tailscale client and sign in."))
		}
	})
	unlink.On().BnClicked(func() {
		if busy || !a.ask("Tailscale", tr("Unlink Tailscale?")) {
			return
		}
		if !a.saveBinding(nil) {
			info.Hwnd().SetWindowText(tr("Cannot update protected data. Existing records were kept."))
			return
		}
		reset()
		status.Hwnd().SetWindowText(tr("Select a device to check Fommi. Trusted devices can reconnect without approval."))
		info.Hwnd().SetWindowText("")
		update()
	})
	refresh.On().BnClicked(func() {
		if a.db.Tailnet != nil {
			load(*a.db.Tailnet, "load")
		}
	})
	check.On().BnClicked(func() {
		if a.db.Tailnet != nil {
			load(*a.db.Tailnet, "check")
		}
	})
	connect.On().BnClicked(func() {
		if a.db.Tailnet != nil {
			load(*a.db.Tailnet, "request")
		}
	})
	done.On().BnClicked(closeWindow)
	table.On().LvnItemChanged(func(*win.NMLISTVIEW) { update() })
	w.On().WmCreate(func(ui.WmCreate) int {
		id.LimitText(128)
		secret.LimitText(1024)
		w.Hwnd().SetTimer(1, 1000)
		update()
		if a.db.Tailnet != nil {
			load(*a.db.Tailnet, "load")
		}
		return 0
	})
	w.On().WmTimer(1, func() {
		if ready != nil && !time.Now().Before(ready.expiry) {
			for i, row := range rows {
				if row.ID == ready.node.ID {
					table.Item(i).SetText(4, tr("Status expired · Check again"))
				}
			}
			info.Hwnd().SetWindowText(tr("Status expired · Check again"))
			ready = nil
			update()
		}
	})
	w.On().WmDestroy(func() { cancel(); w.Hwnd().KillTimer(1) })
	w.ShowModal()
	if requested != nil {
		a.requestFromTailnet(*requested)
	}
}

func (a *application) unsavedComputer() bool {
	c := computer{}
	if a.index >= 0 {
		c = a.db.Computers[a.index]
	}
	return c.Name != a.name.Text() || c.Nickname != a.nickname.Text() || strings.Join(c.Addresses, ", ") != a.addresses.Text()
}
