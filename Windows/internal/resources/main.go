// This packaging tool runs on the build machine. No Windows SDK is required.
package main

import (
	"bytes"
	"debug/pe"
	"image/png"
	"log"
	"os"
	"path/filepath"
	"strconv"
	"strings"

	"github.com/tc-hib/winres"
	"github.com/tc-hib/winres/version"
)

func check(err error) {
	if err != nil {
		log.Fatal(err)
	}
}

func main() {
	if len(os.Args) != 5 {
		log.Fatal("resources <create|verify> <amd64|arm64> <png|exe> <0.0.N>")
	}
	display := os.Args[4]
	patch, err := strconv.ParseUint(strings.TrimPrefix(display, "0.0."), 10, 16)
	if err != nil || patch == 0 || display != "0.0."+strconv.FormatUint(patch, 10) {
		log.Fatal("invalid Fommi version")
	}
	var info version.Info
	check(info.Set(version.LangDefault, version.ProductName, "Fommi"))
	info.SetProductVersion(display)
	info.SetFileVersion(display)
	arch := winres.Arch(os.Args[2])
	file, err := os.Open(os.Args[3])
	check(err)
	defer file.Close()
	if os.Args[1] == "verify" {
		binary, err := pe.NewFile(file)
		check(err)
		machine := map[winres.Arch]uint16{winres.ArchAMD64: pe.IMAGE_FILE_MACHINE_AMD64, winres.ArchARM64: pe.IMAGE_FILE_MACHINE_ARM64}
		header, ok := binary.OptionalHeader.(*pe.OptionalHeader64)
		if !ok || binary.Machine != machine[arch] || header.Subsystem != pe.IMAGE_SUBSYSTEM_WINDOWS_GUI {
			log.Fatal("wrong architecture or subsystem")
		}
		_, err = file.Seek(0, 0)
		check(err)
		rs, err := winres.LoadFromEXE(file)
		check(err)
		if !bytes.Equal(rs.Get(winres.RT_VERSION, winres.ID(1), version.LangDefault), info.Bytes()) {
			log.Fatal("incorrect Fommi version resource")
		}
		_, err = rs.GetIcon(winres.ID(101))
		check(err)
		_, err = rs.GetIcon(winres.ID(102))
		check(err)
		resources, err := binary.Section(".rsrc").Data()
		check(err)
		if !bytes.Contains(resources, []byte("asInvoker")) || bytes.Contains(resources, []byte("requireAdministrator")) {
			log.Fatal("unexpected execution level")
		}
		return
	}
	if os.Args[1] != "create" {
		log.Fatal("unknown resource action")
	}
	img, err := png.Decode(file)
	check(err)
	icon, err := winres.NewIconFromResizedImage(img, nil)
	check(err)
	var rs winres.ResourceSet
	rs.SetVersionInfo(info)
	check(rs.SetIcon(winres.ID(101), icon))
	darkFile, err := os.Open(filepath.Join(filepath.Dir(os.Args[3]), "Fommi-Dark.png"))
	check(err)
	defer darkFile.Close()
	dark, err := png.Decode(darkFile)
	check(err)
	darkIcon, err := winres.NewIconFromResizedImage(dark, nil)
	check(err)
	check(rs.SetIcon(winres.ID(102), darkIcon))
	rs.SetManifest(winres.AppManifest{Description: "Fommi", Compatibility: winres.Win10AndAbove,
		ExecutionLevel: winres.AsInvoker, UseCommonControlsV6: true, DPIAwareness: winres.DPIPerMonitorV2})
	out, err := os.OpenFile("fommi_windows_"+string(arch)+".syso", os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0600)
	check(err)
	check(rs.WriteObject(out, arch))
	check(out.Close())
}
