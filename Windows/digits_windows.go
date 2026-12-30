package main

import (
	"context"
	"fmt"
	"sort"
	"strings"
	"time"

	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/terrytan95/fommi/paircode"
	"github.com/terrytan95/fommi/windows/internal/session"
)

type codePanel struct {
	code    rotatingCode
	close   func()
	visible func() bool
}

func (a *application) codeAccess(guest *incoming) session.CodeAccess {
	panel := a.codePanel
	if panel == nil || panel.code.value == "" {
		return nil
	}
	valid := func() bool {
		return a.inbound == guest && a.codePanel == panel && panel.visible() &&
			a.sessionWatch && a.listener != nil && interactive() && a.outgoing == nil
	}
	return func(ctx context.Context, peers session.Comparison, enroll bool) (string, func() bool) {
		var code string
		var expiry time.Time
		ok := a.onUI(ctx, func() {
			if valid() {
				code, expiry = panel.code.reserve(time.Now())
			}
		})
		if !ok || code == "" {
			return "", nil
		}
		return code, func() bool {
			accepted := false
			return a.onUI(ctx, func() {
				if !valid() || !panel.code.consume(expiry, time.Now()) {
					return
				}
				panel.close()
				guest.compare = peers
				guest.approved = !enroll
				accepted = true
				if !enroll {
					a.hostStatus.Hwnd().SetWindowText(tr("Control approved") + "   ·   " + peers.Controller.String()[:14])
				}
				a.refresh()
			}) && accepted
		}
	}
}

func (a *application) showCodePanel() {
	if a.outgoing != nil || a.inbound != nil || a.pairing != nil || a.codePanel != nil || a.closeDirectory != nil {
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	w := ui.NewModal(a.window, ui.OptsModal().Title("Fommi · "+tr("Pairing code")).Size(ui.Dpi(566, 443)))
	label := func(text string, x, y, width, height int) *ui.Static {
		return ui.NewStatic(w, ui.OptsStatic().Text(tr(text)).Position(ui.Dpi(x, y)).Size(ui.Dpi(width, height)))
	}
	button := func(text string, x, y, width int) *ui.Button {
		return ui.NewButton(w, ui.OptsButton().Text(tr(text)).Position(ui.Dpi(x, y)).Width(ui.DpiX(width)))
	}

	label("Nearby computers", 20, 18, 172, 24)
	nearby := ui.NewComboBox(w, ui.OptsComboBox().Position(ui.Dpi(194, 15)).Width(ui.DpiX(343)))
	label("Host name or IP address", 20, 60, 170, 24)
	address := ui.NewEdit(w, ui.OptsEdit().Position(ui.Dpi(194, 57)).Width(ui.DpiX(343)))
	label("Six-digit code", 20, 101, 170, 24)
	entry := ui.NewEdit(w, ui.OptsEdit().Position(ui.Dpi(194, 98)).Width(ui.DpiX(158)))
	join := button("Pair and control", 365, 96, 172)
	mode := ui.NewComboBox(w, ui.OptsComboBox().Position(ui.Dpi(194, 140)).Width(ui.DpiX(343)))
	label("Connection type", 20, 143, 170, 24)
	status := label("Long-term trust requires approval on the computer. Later connections skip approval.", 20, 182, 522, 48)
	show := button("Show code and allow control", 20, 240, 256)
	display := label("Allow requests first.", 290, 245, 245, 48)
	label("Anyone with the code can control this PC once. It changes each minute and closes after five attempts or five minutes.", 20, 295, 518, 60)
	done := button("Done", 423, 375, 114)
	panel := &codePanel{visible: func() bool { return ctx.Err() == nil && w.Hwnd().IsWindowVisible() }}
	panel.close = func() {
		if ctx.Err() != nil {
			return
		}
		cancel()
		panel.code = rotatingCode{}
		entry.SetText("")
		if a.codePanel == panel {
			a.codePanel = nil
		}
		display.Hwnd().SetWindowText("")
		w.Hwnd().PostMessage(co.WM_CLOSE, 0, 0)
	}
	a.codePanel = panel
	defer func() { a.codePanel = nil }()
	var requested, digits string
	var trust bool
	rows := map[string]string{}
	var names []string
	var suggested string
	nearby.On().CbnSelChange(func() {
		i := nearby.SelectedIndex() - 1
		if i >= 0 && i < len(names) {
			suggested = ""
			entry.SetText("")
			address.SetText(rows[names[i]])
		}
	})
	join.On().BnClicked(func() {
		targets, err := endpoints(address.Text())
		if err != nil || len(targets) != 1 || !paircode.Valid(entry.Text()) {
			status.Hwnd().SetWindowText(tr("Choose one computer and enter six digits."))
			return
		}
		if a.unsavedComputer() {
			status.Hwnd().SetWindowText(tr("Save or discard your edits before connecting."))
			return
		}
		requested, digits = targets[0], entry.Text()
		trust = mode.SelectedIndex() == 1
		panel.close()
	})
	update := func() {
		if panel.code.value == "" {
			return
		}
		now := time.Now()
		if !interactive() || a.listener == nil || !panel.code.refresh(now) || (panel.code.attempts >= 5 && a.inbound == nil) {
			panel.close()
			return
		}
		display.Hwnd().SetWindowText(fmt.Sprintf(tr("%s  ·  %d s remaining"), panel.code.value, panel.code.remaining(now)))
	}
	show.On().BnClicked(func() {
		if a.listener == nil || a.inbound != nil || !interactive() || !a.sessionWatch || !panel.code.refresh(time.Now()) {
			return
		}
		entry.SetText("")
		for _, b := range []*ui.Button{join, show} {
			b.Hwnd().EnableWindow(false)
		}
		nearby.Hwnd().EnableWindow(false)
		mode.Hwnd().EnableWindow(false)
		entry.Hwnd().EnableWindow(false)
		address.Hwnd().EnableWindow(false)
		var addresses []string
		for _, ip := range localAddresses() {
			if ip.IsPrivate() || ip.Is4() && ip.As4()[0] == 100 && ip.As4()[1]&192 == 64 {
				addresses = append(addresses, ip.String())
			}
			if len(addresses) == 3 {
				break
			}
		}
		status.Hwnd().SetWindowText(strings.Join(addresses, "  ·  "))
		done.SetText(tr("Close code"))
		update()
		a.workers.Add(1)
		go func() { defer a.workers.Done(); announceCode(ctx) }()
	})
	done.On().BnClicked(panel.close)
	w.On().WmCreate(func(ui.WmCreate) int {
		mode.AddItem(tr("This session only"), tr("Long-term trust"))
		mode.SelectIndex(0)
		entry.LimitText(7)
		address.LimitText(254)
		nearby.AddItem(tr("Choose a computer"))
		nearby.SelectIndex(0)
		show.Hwnd().EnableWindow(a.listener != nil && a.sessionWatch)
		if a.listener != nil && a.sessionWatch {
			display.Hwnd().SetWindowText("")
		}
		w.Hwnd().SetTimer(1, 500)
		a.workers.Add(1)
		go func() {
			defer a.workers.Done()
			browseCodes(ctx, func(name, ip string) {
				a.onUI(ctx, func() {
					if panel.code.value != "" {
						return
					}
					if ip == "" {
						delete(rows, name)
					} else if len(rows) < 64 {
						rows[name] = ip
					}
					names = nil
					for n := range rows {
						names = append(names, n)
					}
					sort.Strings(names)
					nearby.DeleteAllItems()
					nearby.AddItem(tr("Choose a computer"))
					for _, n := range names {
						nearby.AddItem(n + "  ·  " + rows[n])
					}
					nearby.SelectIndex(0)
					if suggested != "" && address.Text() == suggested && (len(names) != 1 || rows[names[0]] != suggested) {
						address.SetText("")
						entry.SetText("")
						suggested = ""
					}
					if len(names) == 1 && address.Text() == "" && entry.Text() == "" {
						nearby.SelectIndex(1)
						suggested = rows[names[0]]
						address.SetText(suggested)
					}
				})
			})
		}()
		return 0
	})
	w.On().WmTimer(1, update)
	w.On().WmSize(func(p ui.WmSize) {
		if p.Request() == co.SIZE_REQ_MINIMIZED {
			panel.close()
		}
	})
	w.On().WmDestroy(func() { cancel(); panel.code = rotatingCode{}; w.Hwnd().KillTimer(1) })
	w.ShowModal()
	if requested == "" || a.outgoing != nil || a.inbound != nil || !interactive() {
		return
	}
	a.connectTarget(-1, computer{}, false, requested, nil, digits, trust)
}
