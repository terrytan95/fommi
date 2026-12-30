package main

import (
	"errors"
	"os"
	"strings"

	"golang.org/x/sys/windows"
	"golang.org/x/sys/windows/registry"
)

const loginKey = `Software\Microsoft\Windows\CurrentVersion\Run`

// Only this user's exact executable can be registered or removed. Windows
// Startup Apps can still disable a registered entry.
func loginEntry(change *bool) (bool, error) {
	path, err := os.Executable()
	if err != nil {
		return false, err
	}
	command := `"` + path + `"`
	wide, err := windows.UTF16FromString(command)
	if err != nil || len(wide) > 260 {
		return false, errors.New("invalid login path")
	}
	var key registry.Key
	if change != nil && *change {
		key, _, err = registry.CreateKey(registry.CURRENT_USER, loginKey, registry.SET_VALUE|registry.QUERY_VALUE)
	} else {
		access := uint32(registry.QUERY_VALUE)
		if change != nil {
			access |= registry.SET_VALUE
		}
		key, err = registry.OpenKey(registry.CURRENT_USER, loginKey, access)
		if errors.Is(err, registry.ErrNotExist) {
			return false, nil
		}
	}
	if err != nil {
		return false, err
	}
	defer key.Close()
	value, kind, err := key.GetStringValue("Fommi")
	present := err == nil
	if err != nil && !errors.Is(err, registry.ErrNotExist) {
		return false, err
	}
	if present && (kind != registry.SZ || !strings.EqualFold(value, command)) {
		return false, errors.New("another login item uses this name")
	}
	if change == nil || present == *change {
		return present, nil
	}
	if *change {
		err = key.SetStringValue("Fommi", command)
	} else {
		err = key.DeleteValue("Fommi")
	}
	if err != nil {
		return present, err
	}
	return loginEntry(nil)
}

func (a *application) loginPreference(change *bool) {
	enabled, err := loginEntry(change)
	a.login.SetCheck(enabled)
	if err != nil {
		a.detail.Hwnd().SetWindowText(tr("Cannot change this login item. Check Startup Apps.", "无法管理此登录项，请检查系统启动应用。"))
	} else if change != nil {
		a.detail.Hwnd().SetWindowText(tr("Windows manages startup at sign-in. Sharing stays off.", "Windows 管理登录时启动。共享仍默认关闭。"))
	}
}
