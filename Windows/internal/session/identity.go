// Package session implements the same attended TLS peer as the Apple clients.
// It deliberately has no platform capture or input dependencies.
package session

import (
	"bytes"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/hex"
	"errors"
	"fmt"
	"math/big"
	"strings"
	"time"
)

var (
	ErrIdentity = errors.New("device identity could not be verified")
	ErrChanged  = errors.New("host certificate changed")
	ErrDenied   = errors.New("sharing declined")
	ErrBusy     = errors.New("host busy")
	ErrProtocol = errors.New("incompatible Fommi session")
	ErrNetwork  = errors.New("check address, route, network policy and host")
	ErrCapture  = errors.New("main display or input unavailable")
	ErrPicture  = errors.New("unsupported picture settings")
)

type Fingerprint [sha256.Size]byte

func (f Fingerprint) String() string {
	groups := make([]string, 8)
	for i := range groups {
		groups[i] = strings.ToUpper(hex.EncodeToString(f[2*i : 2*i+2]))
	}
	return strings.Join(groups, " ")
}

type Identity struct {
	Certificate []byte
	PrivateKey  []byte
}

func NewIdentity() (Identity, error) {
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		return Identity{}, err
	}
	serial, err := rand.Int(rand.Reader, new(big.Int).Lsh(big.NewInt(1), 128))
	if err != nil {
		return Identity{}, err
	}
	now := time.Now()
	leaf := &x509.Certificate{
		SerialNumber: serial, Subject: pkix.Name{CommonName: "Fommi"},
		NotBefore: now.Add(-5 * time.Minute), NotAfter: now.Add(5 * 365 * 24 * time.Hour),
		KeyUsage: x509.KeyUsageDigitalSignature, BasicConstraintsValid: true,
		ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth},
	}
	cert, err := x509.CreateCertificate(rand.Reader, leaf, leaf, &key.PublicKey, key)
	if err != nil {
		return Identity{}, err
	}
	secret, err := x509.MarshalECPrivateKey(key)
	return Identity{Certificate: cert, PrivateKey: secret}, err
}

func (id Identity) Fingerprint() Fingerprint { return sha256.Sum256(id.Certificate) }

func validLeaf(leaf *x509.Certificate) bool {
	key, ok := leaf.PublicKey.(*ecdsa.PublicKey)
	now := time.Now()
	return ok && key.Curve == elliptic.P256() && leaf.SignatureAlgorithm == x509.ECDSAWithSHA256 &&
		bytes.Equal(leaf.RawSubject, leaf.RawIssuer) && !now.Before(leaf.NotBefore) && now.Before(leaf.NotAfter) &&
		leaf.CheckSignature(leaf.SignatureAlgorithm, leaf.RawTBSCertificate, leaf.Signature) == nil
}

func (id Identity) config(server bool, pin *Fingerprint) (*tls.Config, error) {
	leaf, err := x509.ParseCertificate(id.Certificate)
	if err != nil || !validLeaf(leaf) {
		return nil, ErrIdentity
	}
	secret, err := x509.ParseECPrivateKey(id.PrivateKey)
	if err != nil || !secret.PublicKey.Equal(leaf.PublicKey) {
		return nil, ErrIdentity
	}
	local := id.Fingerprint()
	config := &tls.Config{
		MinVersion: tls.VersionTLS13, NextProtos: []string{"fommi/1"}, SessionTicketsDisabled: true,
		Certificates: []tls.Certificate{{Certificate: [][]byte{id.Certificate}, PrivateKey: secret, Leaf: leaf}},
		// Private device certificates use explicit pinning instead of public DNS PKI.
		// VerifyConnection below runs for every handshake. Both people must still
		// compare the fingerprints before the first frame or input may pass.
		InsecureSkipVerify: !server,
		VerifyConnection: func(state tls.ConnectionState) error {
			if state.NegotiatedProtocol != "fommi/1" || len(state.PeerCertificates) != 1 ||
				!validLeaf(state.PeerCertificates[0]) {
				return ErrIdentity
			}
			remote := Fingerprint(sha256.Sum256(state.PeerCertificates[0].Raw))
			if remote == local {
				return ErrIdentity
			}
			if pin != nil && remote != *pin {
				return ErrChanged
			}
			return nil
		},
	}
	if server {
		config.ClientAuth = tls.RequireAnyClientCert
	}
	return config, nil
}

type Comparison struct{ Host, Controller Fingerprint }

func comparison(conn *tls.Conn, id Identity, server bool) (Comparison, error) {
	peers := conn.ConnectionState().PeerCertificates
	if len(peers) != 1 {
		return Comparison{}, fmt.Errorf("%w: missing peer", ErrIdentity)
	}
	peer := Fingerprint(sha256.Sum256(peers[0].Raw))
	if server {
		return Comparison{Host: id.Fingerprint(), Controller: peer}, nil
	}
	return Comparison{Host: peer, Controller: id.Fingerprint()}, nil
}
