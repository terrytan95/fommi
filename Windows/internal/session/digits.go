package session

import (
	"context"
	"crypto/tls"

	"github.com/terrytan95/fommi/paircode"
)

// CodeAccess reserves one attempt on the window thread. The callback consumes
// that exact invitation after the controller authenticates, or refuses it.
type CodeAccess func(context.Context, Comparison, bool) (string, func() bool)

func verifyCode(ctx context.Context, conn *tls.Conn, peers Comparison, initial packet, access CodeAccess) (string, error) {
	if access == nil || initial.Type != "codeStart" {
		return "", paircode.ErrCode
	}
	code, consume := access(ctx, peers, initial.Trust)
	if consume == nil || ctx.Err() != nil {
		return "", paircode.ErrCode
	}
	exchange, reply, err := paircode.Respond(code, peers.Host[:], peers.Controller[:], initial.Ticket)
	if err != nil {
		return "", paircode.ErrCode
	}
	defer exchange.Close()
	if err = send(conn, packet{Type: "codeReply", Ticket: reply, Trust: initial.Trust, AcceptsDeviceName: initial.Trust}, nil); err != nil {
		return "", err
	}
	proof, err := read(conn)
	if err != nil || proof.Type != "codeProof" || (!initial.Trust && proof.DeviceName != "") {
		return "", paircode.ErrCode
	}
	if _, err = exchange.Finish(proof.Ticket); err != nil || ctx.Err() != nil || !consume() {
		return "", paircode.ErrCode
	}
	return proof.DeviceName, nil
}

func (c *Controller) authenticateHost(conn *tls.Conn, peers Comparison, code string) error {
	trust := c.RequestTrust
	attempt, first, err := paircode.Start(code, peers.Host[:], peers.Controller[:])
	if err != nil {
		return paircode.ErrCode
	}
	defer attempt.Close()
	if err = send(conn, packet{Type: "codeStart", Ticket: first, Trust: trust}, nil); err != nil {
		return err
	}
	reply, err := read(conn)
	if err != nil || reply.Type != "codeReply" {
		return paircode.ErrCode
	}
	if reply.Trust != trust {
		return ErrTrustUnsupported
	}
	proof, err := attempt.Finish(reply.Ticket)
	if err != nil {
		return paircode.ErrCode
	}
	name := ""
	if trust && reply.AcceptsDeviceName {
		name = c.DeviceName
		if !validDeviceName(name) {
			name = "Windows PC"
		}
	}
	if err = send(conn, packet{Type: "codeProof", Ticket: proof, DeviceName: name}, nil); err != nil {
		return err
	}
	if trust && c.WaitingForTrust != nil {
		c.WaitingForTrust(peers, name)
	}
	return nil
}
