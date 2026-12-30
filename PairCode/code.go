// Package paircode authenticates one existing Fommi TLS channel with a short code.
// No password, registration record or reusable session key goes on the wire.
package paircode

import (
	"bytes"
	"errors"

	"github.com/bytemare/opaque"
)

var ErrCode = errors.New("invalid or expired pairing code")

func Valid(code string) bool {
	if len(code) != 6 {
		return false
	}
	for i := range len(code) {
		if code[i] < '0' || code[i] > '9' {
			return false
		}
	}
	return true
}

// Both sides must observe the same two authenticated TLS certificates in role order.
func configuration(code string, host, controller []byte) (*opaque.Configuration, error) {
	if !Valid(code) || len(host) != 32 || len(controller) != 32 || bytes.Equal(host, controller) {
		return nil, ErrCode
	}
	c := opaque.DefaultConfiguration()
	c.Context = append(append([]byte("fommi/code/1"), host...), controller...)
	return c, nil
}

type Exchange struct {
	client           *opaque.Client
	server           *opaque.Server
	expected         []byte
	host, controller []byte
}

func Start(code string, host, controller []byte) (*Exchange, []byte, error) {
	conf, err := configuration(code, host, controller)
	if err != nil {
		return nil, nil, err
	}
	client, err := conf.Client()
	if err != nil {
		return nil, nil, err
	}
	first, err := client.GenerateKE1([]byte(code))
	if err != nil {
		client.ClearState()
		return nil, nil, ErrCode
	}
	return &Exchange{client: client, host: host, controller: controller}, first.Serialize(), nil
}

func Respond(code string, host, controller, first []byte) (*Exchange, []byte, error) {
	conf, err := configuration(code, host, controller)
	if err != nil {
		return nil, nil, err
	}
	server, err := conf.Server()
	if err != nil {
		return nil, nil, err
	}
	request, err := server.Deserialize.KE1(first)
	if err != nil {
		return nil, nil, ErrCode
	}

	// The host already knows its displayed code. Do RFC 9807 registration locally,
	// with fresh keys for this attempt, then discard the record after KE2.
	sk, pk := conf.KeyGen()
	if err = server.SetKeyMaterial(&opaque.ServerKeyMaterial{
		Identity: host, PrivateKey: sk, PublicKeyBytes: pk.Encode(), OPRFGlobalSeed: conf.GenerateOPRFSeed(),
	}); err != nil {
		return nil, nil, err
	}
	local, err := conf.Client()
	if err != nil {
		return nil, nil, err
	}
	defer local.ClearState()
	init, err := local.RegistrationInit([]byte(code))
	if err != nil {
		return nil, nil, err
	}
	credential := opaque.RandomBytes(64)
	registration, err := server.RegistrationResponse(init, credential, nil)
	if err != nil {
		return nil, nil, err
	}
	record, export, err := local.RegistrationFinalize(registration, controller, host)
	clear(export)
	if err != nil {
		return nil, nil, err
	}
	second, output, err := server.GenerateKE2(request, &opaque.ClientRecord{
		CredentialIdentifier: credential, ClientIdentity: controller, RegistrationRecord: record,
	})
	if err != nil {
		return nil, nil, ErrCode
	}
	clear(output.SessionSecret)
	return &Exchange{server: server, expected: output.ClientMAC}, second.Serialize(), nil
}

// Finish consumes this attempt even on malformed input. Only the controller produces a reply.
func (e *Exchange) Finish(packet []byte) ([]byte, error) {
	defer e.Close()
	if e.client != nil {
		second, err := e.client.Deserialize.KE2(packet)
		if err != nil {
			return nil, ErrCode
		}
		proof, key, export, err := e.client.GenerateKE3(second, e.controller, e.host)
		clear(key)
		clear(export)
		if err != nil {
			return nil, ErrCode
		}
		return proof.Serialize(), nil
	}
	if e.server != nil {
		proof, err := e.server.Deserialize.KE3(packet)
		if err == nil && e.server.LoginFinish(proof, e.expected) == nil {
			return nil, nil
		}
	}
	return nil, ErrCode
}

func (e *Exchange) Close() {
	if e.client != nil {
		e.client.ClearState()
	}
	clear(e.expected)
	*e = Exchange{}
}
