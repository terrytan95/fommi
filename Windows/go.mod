module github.com/terrytan95/fommi/windows

go 1.26.12

toolchain go1.27.5

require (
	github.com/rodrigocfd/windigo v0.2.7
	github.com/skip2/go-qrcode v0.0.0-20200617195104-da1b6568686e
	github.com/tc-hib/winres v0.2.1
	golang.org/x/sys v0.51.0
)

require (
	filippo.io/edwards25519 v1.2.0 // indirect
	filippo.io/nistec v0.0.4 // indirect
	github.com/bytemare/ecc v0.9.0 // indirect
	github.com/bytemare/hash v0.6.2 // indirect
	github.com/bytemare/hash2curve v0.5.4 // indirect
	github.com/bytemare/ksf v0.5.0 // indirect
	github.com/bytemare/opaque v0.18.0 // indirect
	github.com/bytemare/secp256k1 v0.3.0 // indirect
	github.com/gtank/ristretto255 v0.2.0 // indirect
	github.com/vishvananda/netlink v1.2.1-beta.2 // indirect
	github.com/vishvananda/netns v0.0.0-20200728191858-db3c7e526aae // indirect
	golang.org/x/crypto v0.60.0 // indirect
	golang.org/x/net v0.64.0 // indirect
)

require (
	github.com/brutella/dnssd v1.2.14
	github.com/miekg/dns v1.1.73 // indirect
	github.com/nfnt/resize v0.0.0-20180221191011-83c6a9932646 // indirect
	github.com/terrytan95/fommi/paircode v0.0.0
	golang.org/x/image v0.49.0 // indirect
)

replace github.com/terrytan95/fommi/paircode => ../PairCode
