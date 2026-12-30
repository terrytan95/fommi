package main

import (
	"context"
	"net"
	"net/netip"
	"os"

	"github.com/terrytan95/fommi/windows/internal/session"
)

type pairingView struct {
	qr     *bitmap
	cancel context.CancelFunc
}

func localAddresses() []netip.Addr {
	raw, _ := net.InterfaceAddrs()
	var v4, v6 []netip.Addr
	for _, addr := range raw {
		prefix, err := netip.ParsePrefix(addr.String())
		if err != nil {
			continue
		}
		ip := prefix.Addr().Unmap()
		if ip.Is4() {
			v4 = append(v4, ip)
		} else {
			v6 = append(v6, ip)
		}
	}
	return append(v4, v6...)
}

func (a *application) stopPairing() {
	if a.pairing == nil {
		return
	}
	a.pairing.cancel()
	a.pairing = nil
	a.surface.Hwnd().InvalidateRect(nil, true)
	a.pair.SetText(tr("Pair mobile", "配对移动设备"))
	a.detail.Hwnd().SetWindowText("")
	a.refresh()
}

func (a *application) togglePairing() {
	if a.pairing != nil {
		a.stopPairing()
		return
	}
	if !a.sessionWatch || !interactive() || a.inbound != nil || a.outgoing != nil {
		return
	}
	name, _ := os.Hostname()
	id := a.db.Identity
	invite, err := session.NewInvitation(id, name, localAddresses())
	if err != nil {
		a.detail.Hwnd().SetWindowText(tr("Join a local network or Tailscale and try again.", "请接入局域网或 Tailscale 后重试。"))
		return
	}
	listener, err := net.Listen("tcp", ":"+session.PairingPort)
	if err != nil {
		a.detail.Hwnd().SetWindowText(tr("Cannot start pairing on TCP 49272.", "无法在 TCP 49272 端口启动配对。"))
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	active := &pairingView{qr: makeBitmap(invite.Image), cancel: cancel}
	a.pairing = active
	a.pair.SetText(tr("Close code", "关闭配对码"))
	a.detail.Hwnd().SetWindowText(tr("Scan in Fommi within 2 minutes. Single use. No screen access.", "请在两分钟内用 Fommi 扫码。仅限一次，不授予屏幕访问权限。"))
	a.surface.Hwnd().InvalidateRect(nil, true)
	a.refresh()
	a.workers.Add(1)
	go func() {
		defer a.workers.Done()
		err := invite.Serve(ctx, listener, id)
		a.post(func() {
			if a.pairing != active {
				return
			}
			a.stopPairing()
			message := tr("Code used. Check the mobile device.", "配对码已使用，请在移动设备上查看结果。")
			if err != nil {
				message = tr("Pairing ended. Show a new code.", "配对已结束，请重新生成配对码。")
			}
			a.detail.Hwnd().SetWindowText(message)
		})
	}()
}
