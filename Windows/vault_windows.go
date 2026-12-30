package main

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"unsafe"

	"github.com/terrytan95/fommi/windows/internal/session"
	"golang.org/x/sys/windows"
)

// DPAPI uses the current Windows user's profile. No machine-scope key,
// unencrypted secret file, elevated service or external password is needed.
type computer struct {
	Name      string
	Nickname  string `json:",omitempty"`
	Addresses []string
	Pin       *session.Fingerprint
	Picture   session.Picture
}

func (c computer) displayName() string {
	if c.Nickname != "" {
		return c.Nickname
	}
	return c.Name
}

type vault struct {
	Tailnet   *tailnetBinding `json:",omitempty"`
	Language  string          `json:",omitempty"`
	Identity  session.Identity
	Computers []computer
	path      string
	lock      windows.Handle
}

func protect(data []byte, decrypt bool) ([]byte, error) {
	if len(data) == 0 || len(data) > 4<<20 {
		return nil, errors.New("invalid pairing store")
	}
	src := windows.DataBlob{Size: uint32(len(data)), Data: &data[0]}
	var dest windows.DataBlob
	var err error
	if decrypt {
		err = windows.CryptUnprotectData(&src, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &dest)
	} else {
		err = windows.CryptProtectData(&src, nil, nil, 0, nil, windows.CRYPTPROTECT_UI_FORBIDDEN, &dest)
	}
	runtime.KeepAlive(data)
	if err != nil {
		return nil, err
	}
	defer windows.LocalFree(windows.Handle(unsafe.Pointer(dest.Data)))
	out := unsafe.Slice(dest.Data, int(dest.Size))
	defer clear(out)
	return append([]byte(nil), out...), nil
}

func openVault() (*vault, error) {
	base, err := os.UserCacheDir()
	if err != nil {
		return nil, err
	}
	dir := filepath.Join(base, "Fommi")
	if err = os.MkdirAll(dir, 0700); err != nil {
		return nil, err
	}
	name, err := windows.UTF16PtrFromString(filepath.Join(dir, "instance.lock"))
	if err != nil {
		return nil, err
	}
	lock, err := windows.CreateFile(name, windows.GENERIC_READ|windows.GENERIC_WRITE, 0, nil, windows.OPEN_ALWAYS, windows.FILE_ATTRIBUTE_NORMAL, 0)
	if err != nil {
		return nil, err
	}
	v := &vault{path: filepath.Join(dir, "devices.v1"), lock: lock}
	ok := false
	defer func() {
		if !ok {
			windows.CloseHandle(lock)
		}
	}()
	data, err := os.ReadFile(v.path)
	if errors.Is(err, os.ErrNotExist) {
		v.Identity, err = session.NewIdentity()
		if err == nil {
			err = v.save()
		}
	} else if err == nil {
		var plain []byte
		plain, err = protect(data, true)
		if err == nil {
			err = json.Unmarshal(plain, v)
			clear(plain)
			if err == nil && (len(v.Identity.Certificate) == 0 || len(v.Identity.PrivateKey) == 0) {
				err = session.ErrIdentity
			}
		}
	}
	if err != nil {
		return nil, err
	}
	ok = true
	return v, nil
}

func (v *vault) save() error {
	plain, err := json.Marshal(v)
	if err != nil {
		return err
	}
	defer clear(plain)
	encrypted, err := protect(plain, false)
	if err != nil {
		return err
	}
	temp, err := os.CreateTemp(filepath.Dir(v.path), "fommi-*.new")
	if err != nil {
		return err
	}
	defer os.Remove(temp.Name())
	if _, err = temp.Write(encrypted); err == nil {
		err = temp.Sync()
	}
	closeErr := temp.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	old, err := windows.UTF16PtrFromString(temp.Name())
	if err != nil {
		return err
	}
	dest, err := windows.UTF16PtrFromString(v.path)
	if err != nil {
		return err
	}
	return windows.MoveFileEx(old, dest, windows.MOVEFILE_REPLACE_EXISTING|windows.MOVEFILE_WRITE_THROUGH)
}
