package main

import (
	"context"
	"errors"
	"fmt"
	"net"
	"os"
	"slices"
	"strings"
	"time"

	"github.com/rodrigocfd/windigo/co"
	"github.com/terrytan95/fommi/windows/internal/session"
)

type outgoing struct {
	showingPins bool
	cancel      context.CancelFunc
	peer        *session.Controller
	control     bool
	address     string
	connected   bool
	retry       bool
}

type incoming struct {
	bridge   session.Comparison
	cancel   context.CancelFunc
	request  context.Context
	compare  session.Comparison
	decision chan session.Grant
	approved bool
}

func (a *application) refresh() {
	active := a.outgoing != nil
	a.code.Hwnd().EnableWindow(!active && a.inbound == nil && a.pairing == nil)
	a.directory.Hwnd().EnableWindow(!active && a.inbound == nil && a.pairing == nil)
	a.updates.Hwnd().EnableWindow(!active && a.inbound == nil && a.pairing == nil)
	a.pair.Hwnd().EnableWindow(!active && a.sessionWatch && a.inbound == nil)
	a.connect.Hwnd().EnableWindow(a.pairing == nil)
	a.share.Hwnd().EnableWindow(a.sessionWatch && a.pairing == nil)
	a.name.Hwnd().EnableWindow(!active)
	a.nickname.Hwnd().EnableWindow(!active)
	a.addresses.Hwnd().EnableWindow(!active)
	a.computers.Hwnd().EnableWindow(!active)
	a.save.Hwnd().EnableWindow(!active || a.outgoing.connected)
	a.forget.Hwnd().EnableWindow(!active && a.index >= 0 && a.db.Computers[a.index].Pin != nil)
	a.send.Hwnd().EnableWindow(active && a.outgoing.control)
	a.text.Hwnd().EnableWindow(active && a.outgoing.control)
	if active {
		a.connect.SetText(tr("Disconnect"))
	} else {
		a.connect.SetText(tr("Connect"))
	}
	if a.listener != nil {
		a.share.SetText(tr("No new requests"))
	} else {
		a.share.SetText(tr("Allow requests"))
	}
	a.review.Hwnd().EnableWindow(a.inbound != nil && a.inbound.decision != nil)
	a.stop.Hwnd().EnableWindow(a.inbound != nil)
	if a.inbound == nil {
		if !a.sessionWatch {
			a.hostStatus.Hwnd().SetWindowText(tr("Sharing disabled. Windows session notifications unavailable."))
		} else if a.listener != nil {
			a.hostStatus.Hwnd().SetWindowText(tr("Waiting for a request · TCP 49271"))
		} else {
			a.hostStatus.Hwnd().SetWindowText(tr("Sharing off · TCP 49271"))
		}
	}
}

func (a *application) toggleController() {
	if a.pairing != nil {
		return
	}
	if a.outgoing != nil {
		a.disconnect()
		return
	}
	edited := a.index < 0
	if !edited {
		pc := a.db.Computers[a.index]
		edited = pc.Name != a.name.Text() || pc.Nickname != a.nickname.Text() || strings.Join(pc.Addresses, ", ") != a.addresses.Text()
	}
	if edited && !a.saveComputer() {
		return
	}
	a.connectComputer(true)
}
func (a *application) connectComputer(retry bool) {
	a.connectRoute(retry, "", nil)
}

func (a *application) connectRoute(retry bool, address string, expected *session.Fingerprint) {
	record := a.db.Computers[a.index]
	if address != "" {
		record.Addresses = []string{address}
	}
	a.connectTarget(a.index, record, retry, address, expected, "", false)
}

func (a *application) connectTarget(idx int, record computer, retry bool, address string, expected *session.Fingerprint, code string, trust bool) {
	identity := a.db.Identity
	ctx, cancel := context.WithCancel(context.Background())
	controller := &session.Controller{Expected: expected, RequestTrust: trust}
	attempt := &outgoing{cancel: cancel, peer: controller, retry: retry, address: address}
	a.outgoing = attempt
	a.status.Hwnd().SetWindowText(tr("Connecting…"))
	a.refresh()
	if trust {
		controller.DeviceName, _ = os.Hostname()
		controller.WaitingForTrust = func(peer session.Comparison, name string) {
			a.onUI(ctx, func() {
				if a.outgoing != attempt {
					return
				}
				if name != "" {
					a.status.Hwnd().SetWindowText(tr("Waiting for the host…") + "  ·  " + name)
					return
				}
				// A 0.0.15 host still asks the owner to compare both fingerprints.
				a.status.Hwnd().SetWindowText(tr("Controller") + "  ·  " + peer.Controller.String())
				a.detail.Hwnd().SetWindowText(tr("Host") + "  ·  " + peer.Host.String())
				attempt.showingPins = true
			})
		}
	}
	if code != "" {
		controller.CheckCodePeer = func(pin session.Fingerprint) error {
			err := error(session.ErrIdentity)
			if !a.onUI(ctx, func() {
				if a.outgoing != attempt {
					return
				}
				idx, record, err = matchCodePeer(a.db.Computers, address, pin)
				if err == nil && !controller.SetPicture(record.Picture) {
					err = session.ErrPicture
				}
			}) {
				return context.Canceled
			}
			return err
		}
	} else {
		controller.SetPicture(a.current)
	}
	controller.Approve = func(prompt context.Context, c session.Comparison, addr string) bool {
		accepted := false
		ok := a.onUI(prompt, func() {
			if a.outgoing != attempt {
				return
			}
			attempt.address = addr
			accepted = a.ask(tr("Check both devices"), comparisonText(c))
			if accepted && a.outgoing == attempt {
				a.status.Hwnd().SetWindowText(tr("Waiting for the host…"))
			}
		})
		return ok && accepted
	}
	controller.Remember = func(pin session.Fingerprint) error {
		err := error(session.ErrIdentity)
		ok := a.onUI(ctx, func() {
			if a.outgoing != attempt {
				return
			}
			for i, other := range a.db.Computers {
				if i != idx && other.Pin != nil && *other.Pin == pin {
					return
				}
			}
			if idx < 0 {
				record.Pin = &pin
				next := len(a.db.Computers)
				a.db.Computers = append(a.db.Computers, record)
				if a.db.save() != nil {
					a.db.Computers = a.db.Computers[:next]
					a.storageError()
					return
				}
				a.reload(next)
				err = nil
				return
			}
			pc := &a.db.Computers[idx]
			if pc.Pin != nil && *pc.Pin != pin {
				return
			}
			before := *pc
			if code != "" {
				pc.Addresses = record.Addresses
			}
			pc.Pin = &pin
			if a.db.save() != nil {
				*pc = before
				a.storageError()
				return
			}
			err = nil
		})
		if !ok {
			return context.Canceled
		}
		return err
	}
	controller.Rollback = func(p session.Picture) {
		a.onUI(ctx, func() {
			if a.outgoing == attempt {
				a.selectPicture(p)
			}
		})
	}
	controller.Display = func(frame session.Frame) {
		converted := makeBitmap(frame.Image)
		a.onUI(ctx, func() {
			if a.outgoing != attempt {
				return
			}
			first := !attempt.connected
			attempt.connected = true
			attempt.control = frame.Control
			if first {
				if attempt.showingPins {
					a.detail.Hwnd().SetWindowText(tr("Unlock using Windows sign-in."))
					attempt.showingPins = false
				}
				if code != "" && idx >= 0 {
					a.reload(idx)
				}
				a.refresh()
			}
			a.image = converted
			a.received = time.Now()
			a.surface.Hwnd().InvalidateRect(nil, false)
			access := tr("View only")
			if frame.Control {
				access = tr("Control allowed")
			}
			measured := tr("Measuring…")
			if frame.FPS > 0 {
				measured = fmt.Sprintf(tr("%.1f fps"), frame.FPS)
			}
			message := fmt.Sprintf(tr("%s   ·   %s   ·   %d × %d   ·   Limit %d fps   ·   %s"),
				access, attempt.address, converted.w, converted.h, frame.Applied.Rate, measured)
			a.status.Hwnd().SetWindowText(message)
		})
	}
	a.workers.Add(1)
	go func() {
		defer a.workers.Done()
		var result error
		if code != "" {
			result = controller.ConnectWithCode(ctx, address, session.Port, identity, record.Pin, code)
		} else {
			result = controller.Connect(ctx, record.Addresses, session.Port, identity, record.Pin)
		}
		a.post(func() {
			if a.outgoing != attempt {
				return
			}
			a.disconnect()
			if attempt.retry && attempt.connected && errors.Is(result, session.ErrLost) {
				a.status.Hwnd().SetWindowText(tr("Reconnecting…"))
				a.connectRoute(false, address, expected)
				return
			}
			a.status.Hwnd().SetWindowText(problem(result))
		})
	}()
}

func (a *application) sendText() {
	if !a.canControl() {
		return
	}
	if a.outgoing.peer.Input(session.Input{Kind: "text", Text: a.text.Text()}) {
		a.text.SetText("")
	}
}
func (a *application) disconnect() {
	a.clearFrame()
	if a.outgoing != nil {
		if a.outgoing.showingPins {
			a.detail.Hwnd().SetWindowText(tr("Unlock using Windows sign-in."))
		}
		a.outgoing.cancel()
		a.outgoing = nil
	}
	a.text.SetText("")
	a.status.Hwnd().SetWindowText(tr("Disconnected"))
	a.refresh()
}

func (a *application) stopListening() {
	if a.listener != nil {
		a.listener.Close()
		a.listener = nil
	}
	if a.inbound != nil && !a.inbound.approved {
		a.stopGuest()
	}
	a.refresh()
}

func (a *application) toggleHost() {
	if !a.sessionWatch || a.pairing != nil {
		return
	}
	if a.listener != nil {
		a.stopListening()
		return
	}
	if !a.ask("Fommi", tr("Listen on TCP 49271? Trusted devices can reconnect without approval. Stopping new requests keeps the current guest connected.")) {
		return
	}
	listener, err := net.Listen("tcp", ":"+session.Port)
	if err != nil {
		a.hostStatus.Hwnd().SetWindowText(tr("Cannot listen on port 49271."))
		return
	}
	a.listener = listener
	a.refresh()
	a.workers.Add(1)
	go func() {
		defer a.workers.Done()
		for {
			socket, err := listener.Accept()
			if err != nil {
				a.post(func() {
					if a.listener == listener {
						a.listener = nil
						a.refresh()
					}
				})
				return
			}
			admitted := false
			if !a.onUI(context.Background(), func() {
				if a.listener == listener && a.inbound == nil && a.pairing == nil {
					a.handleGuest(socket)
					admitted = true
				}
			}) || !admitted {
				socket.Close()
			}
		}
	}()
}

func (a *application) handleGuest(socket net.Conn) {
	ctx, cancel := context.WithCancel(context.Background())
	guest := &incoming{cancel: cancel}
	a.inbound = guest
	access := a.codeAccess(guest)
	a.hostStatus.Hwnd().SetWindowText(tr("Checking device…"))
	a.refresh()
	identity := a.db.Identity
	a.workers.Add(1)
	go func() {
		defer a.workers.Done()
		defer cancel()
		result := session.ServeWithTrust(ctx, socket, identity, func(request context.Context, c session.Comparison) session.Grant {
			answer := make(chan session.Grant, 1)
			if !a.onUI(request, func() {
				if a.inbound != guest || a.codePanel != nil {
					answer <- session.Decline
					return
				}
				guest.request = request
				guest.compare = c
				guest.decision = answer
				a.hostStatus.Hwnd().SetWindowText(tr("Sharing request · Verify both devices to continue"))
				a.refresh()
			}) {
				return session.Decline
			}
			select {
			case <-request.Done():
				return session.Decline
			case out := <-answer:
				return out
			}
		}, access, func(request context.Context, peer session.Comparison, action session.TrustAction, deviceName string) bool {
			allowed := false
			return a.onUI(request, func() {
				valid := func() bool {
					return request.Err() == nil && a.inbound == guest && a.listener != nil && a.sessionWatch && interactive() && a.codePanel == nil
				}
				if !valid() {
					return
				}
				known := slices.Contains(a.db.Trusted, peer)
				switch action {
				case session.AllowRelay:
					if known && a.ask(tr("Allow this trusted bridge for one session?"), comparisonText(peer)) &&
						valid() && slices.Contains(a.db.Trusted, peer) {
						guest.bridge = peer
						allowed = true
					}
					return
				case session.AskTrust:
					details := deviceName
					if details == "" {
						details = comparisonText(peer)
					}
					if !a.ask(tr("Trust this device?"), details+"\n\n"+tr("This device can see and control the screen without asking again while sharing is on. Revoke access in Trusted devices.")) || !valid() {
						return
					}
					allowed = true
					return
				case session.SaveTrust:
					if guest.compare != peer {
						return
					}
					if !known && a.db.replaceTrust(append(slices.Clone(a.db.Trusted), peer)) != nil {
						a.hwnd.MessageBox(tr("Could not save trust settings."), "Fommi", co.MB_OK|co.MB_ICONERROR)
						return
					}
				case session.CheckTrust:
					if !known {
						return
					}
				default:
					return
				}
				guest.compare = peer
				guest.approved = true
				a.hostStatus.Hwnd().SetWindowText(tr("Control approved") + "   ·   " + peer.Controller.String()[:14])
				a.refresh()
				allowed = true
			}) && allowed
		}, &localDesktop{})
		a.post(func() {
			if a.inbound != guest {
				return
			}
			a.inbound = nil
			a.refresh()
			if errors.Is(result, session.ErrCapture) {
				a.hostStatus.Hwnd().SetWindowText(problem(result))
			}
		})
	}()
}

func (a *application) reviewIncoming() {
	guest := a.inbound
	if guest == nil || guest.decision == nil || guest.request.Err() != nil {
		return
	}
	grant := session.Decline
	if a.ask(tr("Check the controller"), comparisonText(guest.compare)) {
		response, err := a.hwnd.MessageBox(tr("The guest will see the entire primary display.\n\nYes: allow keyboard and pointer control\nNo: view only\nCancel: decline sharing"), "Fommi", co.MB_YESNOCANCEL|co.MB_DEFBUTTON3|co.MB_ICONQUESTION)
		if err == nil && response == co.ID_YES {
			grant = session.Control
		}
		if err == nil && response == co.ID_NO {
			grant = session.ViewOnly
		}
	}
	if a.inbound != guest || guest.request.Err() != nil {
		return
	}
	guest.approved = grant != session.Decline
	if guest.approved {
		state := tr("Viewing approved")
		if grant == session.Control {
			state = tr("Control approved")
		}
		a.hostStatus.Hwnd().SetWindowText(state + "   ·   " + guest.compare.Controller.String()[:14])
	}
	guest.decision <- grant
	guest.decision = nil
	a.refresh()
}

func (a *application) stopGuest() {
	if a.inbound != nil {
		a.review.Hwnd().EnableWindow(false)
		a.inbound.cancel()
		a.hostStatus.Hwnd().SetWindowText(tr("Ending session…"))
	}
}
func (a *application) stopAll() {
	if a.codePanel != nil {
		a.codePanel.close()
	}
	if a.closeDirectory != nil {
		a.closeDirectory()
	}
	a.stopPairing()
	if a.listener != nil {
		a.listener.Close()
		a.listener = nil
	}
	if a.inbound != nil {
		a.inbound.cancel()
	}
	if a.outgoing != nil {
		a.disconnect()
	}
}
