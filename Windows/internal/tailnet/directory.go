// Package tailnet decodes the signed-in client or read-only Tailscale directory.
// Nothing in this package opens a connection to a peer.
package tailnet

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/netip"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"
	"unicode"
)

const Limit = 16 << 20
const Scope = "devices:core:read"

var ErrUnavailable = errors.New("tailscale directory unavailable")
var ErrCredentials = errors.New("invalid read-only client")

type Credential struct{ ID, Secret string }
type Directory struct {
	Binding, Account string
	Nodes            []Node
}
type Node struct {
	ID, Name, OS       string
	Addresses          []netip.Addr
	Online, Authorized *bool
	Self               bool
}

func (n Node) Address() string {
	if len(n.Addresses) == 0 {
		return ""
	}
	return n.Addresses[0].String()
}

func (n Node) HasAddress(address string) bool {
	ip, err := netip.ParseAddr(address)
	return err == nil && slices.Contains(n.Addresses, ip)
}

func (n Node) CanCheck() bool {
	return !n.Self && len(n.Addresses) != 0 && (n.Online == nil || *n.Online) &&
		(n.Authorized == nil || *n.Authorized) && n.Desktop()
}

func (n Node) Desktop() bool {
	switch strings.ToLower(n.OS) {
	case "windows", "macos", "mac os x", "darwin":
		return true
	}
	return false
}

var v4 = netip.MustParsePrefix("100.64.0.0/10")
var v6 = netip.MustParsePrefix("fd7a:115c:a1e0::/48")

func endpoints(addresses []string) []netip.Addr {
	var result []netip.Addr
	for _, address := range addresses {
		ip, err := netip.ParseAddr(address)
		if err != nil || ip.Zone() != "" {
			continue
		}
		if v4.Contains(ip) && ip.String() != "100.100.100.100" || v6.Contains(ip) && ip.String() != "fd7a:115c:a1e0::53" {
			result = append(result, ip)
		}
	}
	// IPv4 sorts first. Retain IPv6 for matching existing pins, not a second connection.
	slices.SortFunc(result, netip.Addr.Compare)
	return slices.Compact(result)
}

func label(s string) string {
	value := strings.Map(func(c rune) rune {
		if unicode.IsControl(c) || unicode.Is(unicode.Bidi_Control, c) {
			return -1
		}
		return c
	}, strings.TrimSpace(s))
	if len(value) > 128 {
		r := []rune(value)
		return string(r[:min(len(r), 128)])
	}
	return value
}

func (d *Directory) finish() error {
	seen := map[string]bool{}
	for i := range d.Nodes {
		n := &d.Nodes[i]
		if n.ID == "" || n.ID != label(n.ID) || seen[n.ID] {
			return ErrUnavailable
		}
		seen[n.ID] = true
		n.Name, n.OS = label(n.Name), label(n.OS)
		if n.Name == "" {
			n.Name = n.ID
		}
	}
	slices.SortFunc(d.Nodes, func(a, b Node) int {
		if a.Self != b.Self {
			if a.Self {
				return -1
			}
			return 1
		}
		if a.Name == b.Name {
			return strings.Compare(a.ID, b.ID)
		}
		return strings.Compare(a.Name, b.Name)
	})
	return nil
}

func Local(data []byte) (Directory, error) {
	type peer struct {
		ID, HostName, DNSName, OS string
		UserID                    uint64
		TailscaleIPs              []string
		Online                    *bool
	}
	var status struct {
		BackendState   string
		CurrentTailnet struct{ StableID, Name string }
		Self           peer
		Peer           map[string]peer
		User           map[string]struct{ LoginName string }
	}
	if len(data) > Limit || json.Unmarshal(data, &status) != nil || status.BackendState != "Running" ||
		status.CurrentTailnet.StableID == "" || status.Self.UserID == 0 {
		return Directory{}, ErrUnavailable
	}
	user := strconv.FormatUint(status.Self.UserID, 10)
	d := Directory{Binding: "local:" + status.CurrentTailnet.StableID + ":" + user, Account: label(status.User[user].LoginName) + " · " + label(status.CurrentTailnet.Name)}
	add := func(p peer, self bool) {
		name := p.HostName
		if name == "" {
			name = strings.TrimSuffix(p.DNSName, ".")
		}
		d.Nodes = append(d.Nodes, Node{ID: p.ID, Name: name, OS: p.OS, Addresses: endpoints(p.TailscaleIPs), Online: p.Online, Self: self})
	}
	add(status.Self, true)
	for _, p := range status.Peer {
		add(p, false)
	}
	if err := d.finish(); err != nil {
		return Directory{}, err
	}
	return d, nil
}

func api(data []byte, id string) (Directory, error) {
	var list struct {
		Devices *[]struct {
			ID, NodeID, Hostname, Name, OS string
			Addresses                      []string
			ConnectedToControl, Authorized *bool
		}
		NextPageToken string
	}
	if len(data) > Limit || json.Unmarshal(data, &list) != nil || list.Devices == nil || list.NextPageToken != "" {
		return Directory{}, ErrUnavailable
	}
	d := Directory{Binding: "oauth:" + id, Account: "OAuth · " + id[max(0, len(id)-6):]}
	for _, v := range *list.Devices {
		if v.NodeID == "" {
			v.NodeID = v.ID
		}
		if v.Hostname == "" {
			v.Hostname = strings.TrimSuffix(v.Name, ".")
		}
		d.Nodes = append(d.Nodes, Node{ID: v.NodeID, Name: v.Hostname, OS: v.OS, Addresses: endpoints(v.Addresses), Online: v.ConnectedToControl, Authorized: v.Authorized})
	}
	if err := d.finish(); err != nil {
		return Directory{}, err
	}
	return d, nil
}

func fetch(client *http.Client, request *http.Request, limit int64) ([]byte, error) {
	res, err := client.Do(request)
	if err != nil {
		return nil, ErrUnavailable
	}
	defer res.Body.Close()
	switch res.StatusCode {
	case 401, 403, 400:
		return nil, ErrCredentials
	case 200:
	default:
		return nil, ErrUnavailable
	}
	data, err := io.ReadAll(io.LimitReader(res.Body, limit+1))
	if err != nil || int64(len(data)) > limit {
		return nil, ErrUnavailable
	}
	return data, nil
}

func All(ctx context.Context, c Credential, transport http.RoundTripper) (Directory, error) {
	if len(c.ID) == 0 || len(c.ID) > 128 || !strings.HasPrefix(c.Secret, "tskey-client-") ||
		len(c.Secret) < 20 || len(c.Secret) > 1024 || strings.IndexFunc(c.ID, func(r rune) bool {
		return !(r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '-' || r == '_')
	}) >= 0 {
		return Directory{}, ErrCredentials
	}
	client := &http.Client{Transport: transport, Timeout: 15 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse }}
	values := url.Values{"client_id": {c.ID}, "client_secret": {c.Secret}, "grant_type": {"client_credentials"}, "scope": {Scope}}
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, "https://api.tailscale.com/api/v2/oauth/token", strings.NewReader(values.Encode()))
	if err != nil {
		return Directory{}, ErrUnavailable
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	data, err := fetch(client, req, 16<<10)
	if err != nil {
		return Directory{}, err
	}
	var result struct {
		Token string `json:"access_token"`
		Type  string `json:"token_type"`
		Scope string
	}
	if json.Unmarshal(data, &result) != nil || !strings.EqualFold(result.Type, "Bearer") || result.Token == "" ||
		len(result.Token) > 8192 || result.Scope != "" && result.Scope != Scope {
		return Directory{}, ErrCredentials
	}
	req, err = http.NewRequestWithContext(ctx, http.MethodGet, "https://api.tailscale.com/api/v2/tailnet/-/devices?fields=all", nil)
	if err != nil {
		return Directory{}, ErrUnavailable
	}
	req.Header.Set("Authorization", "Bearer "+result.Token)
	data, err = fetch(client, req, Limit)
	if err != nil {
		return Directory{}, err
	}
	return api(data, c.ID)
}
