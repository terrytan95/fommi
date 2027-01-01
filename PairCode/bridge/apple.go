//go:build darwin

// Package bridge shares the iOS Go runtime with the embedded Tailscale client.
package bridge

/*
#include <stdint.h>
*/
import "C"

import (
	"runtime/cgo"
	"unsafe"

	"github.com/terrytan95/fommi/paircode"
)

const maxProof = 1024

//export FommiCodeBegin
func FommiCodeBegin(digits, host, controller, first unsafe.Pointer, length C.int, out unsafe.Pointer, size *C.int) C.uintptr_t {
	if digits == nil || host == nil || controller == nil || out == nil || size == nil ||
		length < 0 || length > maxProof || (first == nil) != (length == 0) {
		return 0
	}
	code := string(C.GoBytes(digits, 6))
	h, c := C.GoBytes(host, 32), C.GoBytes(controller, 32)
	var state *paircode.Exchange
	var packet []byte
	var err error
	if first == nil {
		state, packet, err = paircode.Start(code, h, c)
	} else {
		state, packet, err = paircode.Respond(code, h, c, C.GoBytes(first, length))
	}
	if err != nil {
		return 0
	}
	if len(packet) == 0 || len(packet) > maxProof {
		state.Close()
		return 0
	}
	*size = C.int(copy(unsafe.Slice((*byte)(out), maxProof), packet))
	return C.uintptr_t(cgo.NewHandle(state))
}

// Value panics for a stale handle. Limit recovery to the cgo lookup.
func exchange(h cgo.Handle) *paircode.Exchange {
	defer func() { _ = recover() }()
	state, _ := h.Value().(*paircode.Exchange)
	return state
}

//export FommiCodeFinish
func FommiCodeFinish(handle C.uintptr_t, packet unsafe.Pointer, length C.int, out unsafe.Pointer) C.int {
	if handle == 0 || packet == nil || out == nil || length <= 0 || length > maxProof {
		return -1
	}
	state := exchange(cgo.Handle(handle))
	if state == nil {
		return -1
	}
	response, err := state.Finish(C.GoBytes(packet, length))
	if err != nil || len(response) > maxProof {
		return -1
	}
	return C.int(copy(unsafe.Slice((*byte)(out), maxProof), response))
}

//export FommiCodeClose
func FommiCodeClose(handle C.uintptr_t) {
	h := cgo.Handle(handle)
	if state := exchange(h); state != nil {
		state.Close()
		h.Delete()
	}
}
