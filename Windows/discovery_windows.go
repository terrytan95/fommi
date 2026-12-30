package main

import (
	"context"
	"os"
	"strconv"
	"strings"
	"unicode"

	"github.com/brutella/dnssd"
	"github.com/terrytan95/fommi/windows/internal/session"
)

const codeService = "_fommi-code._tcp"

func announceCode(ctx context.Context) {
	name, _ := os.Hostname()
	if len(name) == 0 || len(name) > 63 {
		name = "Fommi PC"
	}
	port, _ := strconv.Atoi(session.Port)
	service, err := dnssd.NewService(dnssd.Config{Name: name, Type: codeService, Port: port})
	if err != nil {
		return
	}
	responder, err := dnssd.NewResponder()
	if err != nil {
		return
	}
	if _, err = responder.Add(service); err == nil {
		_ = responder.Respond(ctx)
	}
}

func browseCodes(ctx context.Context, update func(string, string)) {
	// Service discovery supplies only a candidate address, never authorization.
	_ = dnssd.LookupType(ctx, codeService+".local.", func(e dnssd.BrowseEntry) {
		if strconv.Itoa(e.Port) != session.Port || strings.TrimSpace(e.Name) == "" || len(e.Name) > 63 ||
			strings.IndexFunc(e.Name, unicode.IsControl) >= 0 {
			return
		}
		if ip := nearbyAddress(e.IPs); ip != "" {
			update(e.Name, ip)
		}
	}, func(e dnssd.BrowseEntry) { update(e.Name, "") })
}
