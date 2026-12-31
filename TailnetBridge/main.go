// Fommi uses an application-local controller. It never creates an OS tunnel.
package main

/*
#include "state.h"
*/
import "C"

import (
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/netip"
	"os"
	"sync"
	"time"
	"unsafe"

	_ "github.com/terrytan95/fommi/paircode/bridge"
	"tailscale.com/ipn/ipnstate"
	"tailscale.com/tsnet"
	"tailscale.com/types/logger"
)

func main() {}

var node struct {
	sync.Mutex
	server *tsnet.Server
	vault  *keychain
}

func scope(s *ipnstate.Status) string {
	if s == nil || s.BackendState != "Running" || s.CurrentTailnet == nil || s.CurrentTailnet.StableID == "" ||
		s.Self == nil || s.Self.UserID <= 0 || s.Self.ID == "" {
		return ""
	}
	return fmt.Sprintf("embedded:%s:%d:%s", s.CurrentTailnet.StableID, s.Self.UserID, s.Self.ID)
}

func status(ctx context.Context) (*ipnstate.Status, error) {
	client, err := node.server.LocalClient()
	if err != nil {
		return nil, err
	}
	return client.Status(ctx)
}

func stop() {
	if node.server != nil {
		node.server.Close()
		node.server = nil
		node.vault = nil
	}
}

func start(dir, host string) error {
	// Never consume an ambient provisioning credential, even under Xcode.
	for _, key := range []string{"TS_AUTHKEY", "TS_AUTH_KEY", "TS_CLIENT_SECRET", "TS_CLIENT_ID", "TS_ID_TOKEN", "TS_AUDIENCE", "TSNET_FORCE_LOGIN"} {
		if os.Getenv(key) != "" {
			return fmt.Errorf("provisioning environment not permitted")
		}
	}
	vault := new(keychain)
	s := &tsnet.Server{Dir: dir, Hostname: host, Store: vault,
		ControlURL: "https://controlplane.tailscale.com", UserLogf: logger.Discard, Logf: logger.Discard}
	if err := s.Start(); err != nil {
		if !vault.healthy() {
			return errKeychain
		}
		return err
	}
	node.server, node.vault = s, vault
	return nil
}

//export FommiNodeStatus
func FommiNodeStatus(dir, host *C.char) *C.char {
	node.Lock()
	defer node.Unlock()
	if node.server == nil {
		if err := start(C.GoString(dir), C.GoString(host)); err != nil {
			if err == errKeychain {
				return C.CString("keychain")
			}
			return nil
		}
	}
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	s, err := status(ctx)
	if !node.vault.healthy() {
		stop()
		return C.CString("keychain")
	}
	if err != nil {
		return nil
	}
	// Only a pending sign-in needs the one-time authorization URL.
	if s.BackendState != "NeedsLogin" {
		s.AuthURL = ""
	}
	data, err := json.Marshal(s)
	if err != nil || len(data) > 16<<20 {
		return nil
	}
	return C.CString(string(data))
}

//export FommiNodeRelay
func FommiNodeRelay(account, peer, address *C.char, secret unsafe.Pointer) C.int {
	ip, err := netip.ParseAddr(C.GoString(address))
	if err != nil || secret == nil {
		return 0
	}
	binding, id := C.GoString(account), C.GoString(peer)
	ticket := *(*[32]byte)(secret)
	node.Lock()
	current := node.server
	node.Unlock()
	if current == nil {
		return 0
	}
	var control net.Addr
	dial := func(ctx context.Context, network string) (net.Conn, error) {
		node.Lock()
		defer node.Unlock()
		if node.server != current || !node.vault.healthy() {
			return nil, net.ErrClosed
		}
		s, err := status(ctx)
		if err != nil || !visiblePeer(s, binding, id, ip) {
			return nil, net.ErrClosed
		}
		target := netip.AddrPortFrom(ip, sessionPort)
		if network == "udp" && control != nil {
			// A bridge accepts UDP only from the exact tailnet TCP source.
			if media, err := pairedMedia(current.ListenPacket, control, target); err == nil {
				return media, nil
			}
		}
		conn, err := current.Dial(ctx, network, target.String())
		if network == "tcp" && err == nil {
			control = conn.LocalAddr()
		}
		return conn, err
	}
	port, err := relay(ticket, func(ctx context.Context) (net.Conn, error) { return dial(ctx, "tcp") },
		func(ctx context.Context) (net.Conn, error) { return dial(ctx, "udp") })
	if err != nil {
		return 0
	}
	return C.int(port)
}

//export FommiNodeStop
func FommiNodeStop(forget C.int) C.int {
	node.Lock()
	defer node.Unlock()
	stop()
	if forget != 0 {
		return C.fommiDeleteState(nil)
	}
	return 1
}
