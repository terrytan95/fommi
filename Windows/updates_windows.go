package main

import (
	"github.com/rodrigocfd/windigo/co"
	"github.com/rodrigocfd/windigo/ui"
	"github.com/rodrigocfd/windigo/win"
	"golang.org/x/sys/windows"
)

func (a *application) showUpdates() {
	w := ui.NewModal(a.window, ui.OptsModal().Title(tr("Updates and compatibility")).Size(ui.Dpi(540, 365)))
	label := func(text string, y, height int) *ui.Static {
		return ui.NewStatic(w, ui.OptsStatic().Text(text).Position(ui.Dpi(20, y)).Size(ui.Dpi(500, height)))
	}
	info, err := win.VersionLoad("")
	var installed uint64
	if err == nil {
		installed = versionPatch(info.ProductVersion)
	}
	if installed != 0 {
		label("Fommi "+info.ProductVersion, 18, 25)
		label(tr("Paste the version line from GitHub or enter the other device’s version to compare locally."), 50, 45)
		ui.NewStatic(w, ui.OptsStatic().Text(tr("Version to compare")).Position(ui.Dpi(20, 106)).Size(ui.Dpi(165, 25)))
		entry := ui.NewEdit(w, ui.OptsEdit().Position(ui.Dpi(190, 103)).Width(ui.DpiX(320)))
		result := ui.NewStatic(w, ui.OptsStatic().Position(ui.Dpi(20, 145)).Size(ui.Dpi(500, 61)))
		entry.On().EnChange(func() { result.Hwnd().SetWindowText(versionResult(installed, entry.Text())) })
		w.On().WmCreate(func(ui.WmCreate) int { entry.LimitText(64); return 0 })
	} else {
		label(tr("Version unavailable"), 18, 25)
	}
	label(tr("The private repository may require access. A newer version doesn’t guarantee a download. Use only approved builds."), 210, 70)
	link := func(title, page string, x int) {
		b := ui.NewButton(w, ui.OptsButton().Text(title).Position(ui.Dpi(x, 290)).Width(ui.DpiX(172)))
		b.On().BnClicked(func() {
			url, _ := windows.UTF16PtrFromString(page)
			if windows.ShellExecute(windows.Handle(w.Hwnd()), nil, url, nil, nil, 1) != nil {
				w.Hwnd().MessageBox(tr("Couldn’t open the project page."), "Fommi", co.MB_OK|co.MB_ICONERROR)
			}
		})
	}
	link(tr("Version on GitHub"), "https://github.com/terrytan95/fommi/blob/main/Version.xcconfig", 20)
	link(tr("Update guide"), "https://github.com/terrytan95/fommi/blob/main/docs/RELEASE.md#updates-and-rollback", 202)
	done := ui.NewButton(w, ui.OptsButton().Text(tr("Done")).Position(ui.Dpi(400, 290)).Width(ui.DpiX(110)))
	done.On().BnClicked(func() { w.Hwnd().PostMessage(co.WM_CLOSE, 0, 0) })
	w.ShowModal()
}
