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
	a.pair.SetText(tr("Pair mobile"))
	a.detail.Hwnd().SetWindowText(tr("Unlock using Windows sign-in."))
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
		a.detail.Hwnd().SetWindowText(tr("Join a local network or Tailscale and try again."))
		return
	}
	listener, err := net.Listen("tcp", ":"+session.PairingPort)
	if err != nil {
		a.detail.Hwnd().SetWindowText(tr("Cannot start pairing on TCP 49272."))
		return
	}
	ctx, cancel := context.WithCancel(context.Background())
	active := &pairingView{qr: makeBitmap(invite.Image), cancel: cancel}
	a.pairing = active
	a.pair.SetText(tr("Close code"))
	a.detail.Hwnd().SetWindowText(tr("Scan in Fommi within 2 min. No screen access."))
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
			message := tr("Code used. Check the mobile device.")
			if err != nil {
				message = tr("Pairing ended. Show a new code.")
			}
			a.detail.Hwnd().SetWindowText(message)
		})
	}()
}
