package main

import (
	"errors"
	"slices"

	"github.com/terrytan95/fommi/windows/internal/session"
)

var errAddressLimit = errors.New("computer already has eight addresses")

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

func matchCodePeer(records []computer, address string, peer session.Fingerprint) (int, computer, error) {
	idx := -1
	for i, pc := range records {
		if !slices.Contains(pc.Addresses, address) && (pc.Pin == nil || *pc.Pin != peer) {
			continue
		}
		if idx >= 0 || pc.Pin != nil && *pc.Pin != peer {
			return -1, computer{}, session.ErrChanged
		}
		idx = i
	}
	if idx < 0 {
		return -1, computer{Name: address[:min(128, len(address))], Addresses: []string{address}, Picture: session.Auto()}, nil
	}
	record := records[idx]
	if !slices.Contains(record.Addresses, address) {
		if len(record.Addresses) >= 8 {
			return -1, computer{}, errAddressLimit
		}
		record.Addresses = append([]string{address}, record.Addresses...)
	}
	return idx, record, nil
}
