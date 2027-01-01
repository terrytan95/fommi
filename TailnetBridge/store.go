//go:build darwin && cgo

package main

/*
#cgo LDFLAGS: -framework Security -framework Foundation -framework CoreFoundation
#include "state.h"
*/
import "C"

import (
	"errors"
	"strings"
	"sync"
	"unsafe"

	"tailscale.com/ipn"
)

var errKeychain = errors.New("node state unavailable")

// Keep the embedded node separate from all pairing and OAuth items. If a read
// fails, the engine must not replace an inaccessible identity with a new one.
type keychain struct {
	sync.Mutex
	failed bool
}

func (k *keychain) healthy() bool {
	k.Lock()
	defer k.Unlock()
	return !k.failed
}

func (k *keychain) ReadState(id ipn.StateKey) ([]byte, error) {
	k.Lock()
	defer k.Unlock()
	if k.failed || strings.IndexByte(string(id), 0) >= 0 {
		return nil, errKeychain
	}
	key := C.CString(string(id))
	defer C.free(unsafe.Pointer(key))
	var data unsafe.Pointer
	n := C.fommiReadState(key, &data)
	if n == -1 {
		return nil, ipn.ErrStateNotExist
	}
	if n < 0 {
		k.failed = true
		return nil, errKeychain
	}
	defer C.free(data)
	return C.GoBytes(data, n), nil
}

func (k *keychain) WriteState(id ipn.StateKey, value []byte) error {
	k.Lock()
	defer k.Unlock()
	if k.failed || strings.IndexByte(string(id), 0) >= 0 || len(value) > 16<<20 {
		return errKeychain
	}
	key := C.CString(string(id))
	defer C.free(unsafe.Pointer(key))
	if value == nil {
		k.failed = C.fommiDeleteState(key) == 0
	} else {
		k.failed = C.fommiWriteState(key, unsafe.Pointer(unsafe.SliceData(value)), C.size_t(len(value))) == 0
	}
	if k.failed {
		return errKeychain
	}
	return nil
}
