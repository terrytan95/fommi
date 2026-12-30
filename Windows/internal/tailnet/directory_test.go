package tailnet

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestLocalStatusAndEndpoints(t *testing.T) {
	const sample = `{"BackendState":"Running","CurrentTailnet":{"StableID":"net","Name":"test"},"Self":{"ID":"owner","UserID":2,"OS":"windows","Online":true,"TailscaleIPs":["100.64.0.1"]},"User":{"2":{"LoginName":"test@example.test"}},"Peer":{"p":{"ID":"peer","HostName":"Desk","OS":"macOS","Online":true,"TailscaleIPs":["127.0.0.1","fd7a:115c:a1e0::2","100.64.0.2"]},"q":{"ID":"away","OS":"windows","Online":false,"TailscaleIPs":["100.64.0.3"]},"r":{"ID":"phone","OS":"iOS","Online":true,"TailscaleIPs":["100.64.0.4"]}}}`
	d, err := Local([]byte(sample))
	if err != nil || len(d.Nodes) != 4 || d.Binding != "local:net:2" || !d.Nodes[0].Self {
		t.Fatal("missing devices", err)
	}
	calls := 0
	for _, n := range d.Nodes {
		if n.CanCheck() {
			calls++
			if n.ID != "peer" || n.Address() != "100.64.0.2" || !n.HasAddress("fd7a:115c:a1e0:0:0:0:0:2") || n.HasAddress("127.0.0.1") {
				t.Fatal("unusable node")
			}
		}
	}
	if calls != 1 {
		t.Fatal("wrong eligible count")
	}
	if len(endpoints([]string{"127.0.0.1", "::1", "100.100.100.100", "fd7a:115c:a1e0::53", "link.test", "fd7a:115c:a1e0::1%en1", "192.168.0.2"})) != 0 {
		t.Fatal("invalid endpoint")
	}
	for _, bad := range []string{strings.Replace(sample, "Running", "Stopped", 1), strings.Replace(sample, "\"peer\"", "\"owner\"", 1), `{}`} {
		if _, err = Local([]byte(bad)); err == nil {
			t.Fatal("accepted invalid status")
		}
	}
}

type fakeTransport func(req *http.Request) (*http.Response, error)

func (f fakeTransport) RoundTrip(req *http.Request) (*http.Response, error) { return f(req) }

func TestReadOnlyDirectoryAndNoRedirect(t *testing.T) {
	cred := Credential{ID: "fixture", Secret: "tskey-client-" + "test+sample"}
	for _, redirect := range []bool{false, true} {
		calls := 0
		directory, err := All(context.Background(), cred, fakeTransport(func(r *http.Request) (*http.Response, error) {
			calls++
			if r.URL.Host != "api.tailscale.com" || r.URL.Scheme != "https" {
				t.Fatal("forwarded credentials")
			}
			res := &http.Response{StatusCode: 200, Header: make(http.Header), Request: r}
			var data string
			switch calls {
			case 1:
				if r.Method != "POST" || r.URL.Path != "/api/v2/oauth/token" || r.FormValue("scope") != "devices:core:read" || r.FormValue("client_secret") != cred.Secret {
					t.Fatal("token scope")
				}
				data = `{"access_token":"synthetic","token_type":"Bearer"}`
				if redirect {
					res.StatusCode = 307
					res.Header.Set("Location", "https://example.invalid/")
				}
			case 2:
				if r.Method != "GET" || r.URL.RequestURI() != "/api/v2/tailnet/-/devices?fields=all" || r.Header.Get("Authorization") != "Bearer synthetic" {
					t.Fatal("devices request")
				}
				data = `{"devices":[{"nodeId":"first","hostname":"Desktop","os":"macOS","addresses":["100.67.1.1"],"lastSeen":"2026-02-01"},{"nodeId":"other","os":"windows","authorized":false,"addresses":["100.90.0.1"]}]}`
			default:
				t.Fatal("extra API call")
			}
			res.Body = io.NopCloser(strings.NewReader(data))
			return res, nil
		}))
		if redirect {
			if calls != 1 || !errors.Is(err, ErrUnavailable) {
				t.Fatal("redirect not blocked")
			}
			continue
		}
		if err != nil || len(directory.Nodes) != 2 || directory.Nodes[0].Online != nil || !directory.Nodes[0].CanCheck() || directory.Nodes[1].CanCheck() {
			t.Fatal("unexpected access", err)
		}
	}
}
