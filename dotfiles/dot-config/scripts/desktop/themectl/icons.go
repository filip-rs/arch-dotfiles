package main

import (
	"fmt"
	"math"
	"os"
	"path/filepath"
	"regexp"
	"strings"
)

// folder-icons: build the icon theme "Palette", Adwaita with its folders in
// the accent colour. Called by theme_apply.sh (section 4b); every other icon is
// inherited from Adwaita.
//
// Adwaita draws its folders with a few blue shades: a light front panel
// (#a4caee), a darker back panel and emblem, and edge highlights. The front
// panel becomes the accent; every other shade keeps its lightness and chroma
// offset from the front panel in OKLCH, so the folders keep Adwaita's depth
// and contrast.

const adwaitaScalable = "/usr/share/icons/Adwaita/scalable"

// Context directory -> icon globs, in the order the theme lists them.
var folderIcons = []struct {
	dir, context string
	globs        []string
}{
	{"places", "Places", []string{"folder*.svg", "user-home.svg", "user-desktop.svg"}},
	{"mimetypes", "MimeTypes", []string{"inode-directory.svg"}},
	{"status", "Status", []string{"folder-open.svg", "folder-drag-accept.svg"}},
}

const (
	folderFront = "#a4caee" // the large visible front panel
	// Front-panel lightness range that still reads as a folder: lighter washes
	// the highlights out to white, darker makes the back panel and emblems muddy.
	folderLMin = 0.66
	folderLMax = 0.88
)

var hexColour = regexp.MustCompile(`#[0-9a-fA-F]{6}\b`)

func cmdFolderIcons(args []string) error {
	if len(args) != 2 {
		return fmt.Errorf("usage: themectl folder-icons <accent #rrggbb> <output theme dir>")
	}
	accent, out := args[0], args[1]

	front, _ := HexToLab(folderFront)
	f := front.LCH()
	acc, err := HexToLab(accent)
	if err != nil {
		return err
	}
	a := acc.LCH()
	a.L = math.Min(math.Max(a.L, folderLMin), folderLMax)
	grey := a.C < 0.03 // monochrome palettes get neutral grey folders

	recolour := func(m string) string {
		c, err := HexToLab(strings.ToLower(m))
		if err != nil {
			return m
		}
		p := c.LCH()
		if p.C < 0.03 || math.Abs(HueDiff(f.H, p.H)) > 45 {
			return m // greys and non-blue details stay as they are
		}
		chroma := 0.0
		if !grey {
			chroma = math.Max(a.C+(p.C-f.C), 0)
		}
		return LCH{a.L + (p.L - f.L), chroma, a.H}.Hex()
	}

	// Build next to the target and swap, so apps never see a half-written theme
	tmp := strings.TrimRight(out, "/") + ".new"
	if err := os.RemoveAll(tmp); err != nil {
		return err
	}
	var dirs []string
	var sections strings.Builder
	for _, ctx := range folderIcons {
		dst := filepath.Join(tmp, "scalable", ctx.dir)
		if err := os.MkdirAll(dst, 0o755); err != nil {
			return err
		}
		d := "scalable/" + ctx.dir
		dirs = append(dirs, d)
		fmt.Fprintf(&sections, "\n[%s]\nContext=%s\nSize=128\nMinSize=8\nMaxSize=512\nType=Scalable\n", d, ctx.context)

		for _, g := range ctx.globs {
			matches, _ := filepath.Glob(filepath.Join(adwaitaScalable, ctx.dir, g)) // sorted
			for _, src := range matches {
				svg, err := os.ReadFile(src)
				if err != nil {
					return err
				}
				out := hexColour.ReplaceAllStringFunc(string(svg), recolour)
				if err := os.WriteFile(filepath.Join(dst, filepath.Base(src)), []byte(out), 0o644); err != nil {
					return err
				}
			}
		}
	}

	index := "[Icon Theme]\nName=Palette\nComment=Adwaita with folders recoloured by theme_apply.sh\n" +
		"Inherits=Adwaita,hicolor\nDirectories=" + strings.Join(dirs, ",") + "\n" + sections.String()
	if err := os.WriteFile(filepath.Join(tmp, "index.theme"), []byte(index), 0o644); err != nil {
		return err
	}

	if err := os.RemoveAll(out); err != nil {
		return err
	}
	return os.Rename(tmp, out)
}
