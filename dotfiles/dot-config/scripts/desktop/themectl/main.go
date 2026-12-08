// themectl is the compiled half of the theme pipeline in scripts/desktop.
//
//	themectl list [--variant V]               JSON for the Quickshell theme picker
//	themectl match [--variant V] [--explain] [IMAGE]
//	                                          best premade theme for a wallpaper
//	themectl folder-icons ACCENT OUTDIR       Adwaita folders in the accent colour
//	themectl qt6ct CONF SCHEME FONT MONO      point qt6ct at the Palette scheme
//	themectl flatten FILE                     matugen 4 nested JSON -> flat palette
//
// V is auto (default), dark, light or any. IMAGE defaults to the applied
// wallpaper. Built on demand into ~/.cache/themectl by ../themectl.sh, so a
// pull never needs a manual build step.
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"
	"path/filepath"
	"strings"
)

func home() string {
	h, _ := os.UserHomeDir()
	return h
}

func themesDir() string {
	if d := os.Getenv("THEMECTL_THEMES"); d != "" {
		return d
	}
	return filepath.Join(home(), ".config/scripts/desktop/themes")
}

func cacheDir() string {
	if d := os.Getenv("XDG_CACHE_HOME"); d != "" {
		return filepath.Join(d, "themectl")
	}
	return filepath.Join(home(), ".cache/themectl")
}

func readTrimmed(path string) string {
	b, _ := os.ReadFile(path)
	return strings.TrimSpace(string(b))
}

// currentWallpaper is the image wallpaper_split.sh last applied, falling back
// to the active centre split for wallpapers applied before it recorded that.
func currentWallpaper() string {
	if p := readTrimmed(filepath.Join(home(), ".cache/wallpaper/current")); p != "" {
		if _, err := os.Stat(p); err == nil {
			return p
		}
	}
	p := filepath.Join(home(), ".config/scripts/desktop/WallpaperSplitter/center.png")
	if _, err := os.Stat(p); err == nil {
		return p
	}
	return ""
}

func main() {
	if len(os.Args) < 2 {
		usage()
	}
	var err error
	switch cmd, args := os.Args[1], os.Args[2:]; cmd {
	case "list":
		err = cmdList(args)
	case "match":
		err = cmdMatch(args)
	case "folder-icons":
		err = cmdFolderIcons(args)
	case "qt6ct":
		err = cmdQt6ct(args)
	case "flatten":
		err = cmdFlatten(args)
	default:
		usage()
	}
	if err != nil {
		fmt.Fprintln(os.Stderr, "themectl:", err)
		os.Exit(1)
	}
}

func usage() {
	fmt.Fprintln(os.Stderr, "usage: themectl list|match|folder-icons|qt6ct|flatten ... (see main.go)")
	os.Exit(2)
}

func variantFlag(fs *flag.FlagSet) *string {
	return fs.String("variant", "auto", "themes to match against: auto, dark, light or any")
}

func cmdMatch(args []string) error {
	fs := flag.NewFlagSet("match", flag.ExitOnError)
	variant := variantFlag(fs)
	explain := fs.Bool("explain", false, "print the full ranking")
	_ = fs.Parse(args)

	img := fs.Arg(0)
	if img == "" {
		if img = currentWallpaper(); img == "" {
			return fmt.Errorf("no wallpaper applied; pass an image")
		}
	}
	sig, err := WallpaperSignature(img)
	if err != nil {
		return err
	}
	ranking := Rank(sig, loadThemes(themesDir()), *variant)
	if len(ranking) == 0 {
		return fmt.Errorf("no %s themes to match against", MatchVariant(sig, *variant))
	}
	if *explain {
		fmt.Printf("%s\n  lightness %.2f  bright %.0f%%  saturation %.3f  -> %s themes\n\n",
			filepath.Base(img), sig.L, sig.Bright*100, sig.Sat, MatchVariant(sig, *variant))
		for _, s := range ranking {
			fmt.Printf("  %-22s %.3f  (hue %.3f, sat %.3f, light %.3f)\n", s.Slug, s.Total, s.Hue, s.Sat, s.Light)
		}
		return nil
	}
	fmt.Println(ranking[0].Slug)
	return nil
}

type listOut struct {
	Mode         string            `json:"mode"`         // ~/.cache/current_theme: a slug, wallpaper, wallpaper-light or match
	Applied      string            `json:"applied"`      // slug whose colours are on screen ("" for the wallpaper modes)
	Wallpaper    string            `json:"wallpaper"`    // the applied wallpaper image
	Thumb        string            `json:"thumb"`        // a small copy of it for previews
	Match        string            `json:"match"`        // what auto-match picks for the wallpaper now
	MatchVariant string            `json:"matchVariant"` // which themes auto-match chose between
	Ranking      []Score           `json:"ranking"`      // auto-match runners-up, best first
	Current      map[string]string `json:"current"`      // the palette on screen now (qs_colors.json)
	Themes       []*Theme          `json:"themes"`
}

func cmdList(args []string) error {
	fs := flag.NewFlagSet("list", flag.ExitOnError)
	variant := variantFlag(fs)
	_ = fs.Parse(args)

	out := listOut{
		Mode:      readTrimmed(filepath.Join(home(), ".cache/current_theme")),
		Wallpaper: currentWallpaper(),
		Themes:    loadThemes(themesDir()),
	}
	if cur, err := loadTheme(filepath.Join(home(), ".config/quickshell/qs_colors.json")); err == nil {
		out.Current = cur.Colors
	}
	switch out.Mode {
	case "wallpaper", "wallpaper-light":
	case "match":
		out.Applied = readTrimmed(filepath.Join(home(), ".cache/current_theme_match"))
	default:
		out.Applied = out.Mode
	}
	if out.Wallpaper != "" {
		if out.Thumb = thumbFor(out.Wallpaper); out.Thumb == "" {
			out.Thumb = out.Wallpaper
		}
		if sig, err := WallpaperSignature(out.Wallpaper); err == nil {
			out.MatchVariant = MatchVariant(sig, *variant)
			out.Ranking = Rank(sig, out.Themes, *variant)
			if len(out.Ranking) > 0 {
				out.Match = out.Ranking[0].Slug
			}
			if len(out.Ranking) > 4 {
				out.Ranking = out.Ranking[:4]
			}
		} else {
			fmt.Fprintln(os.Stderr, "themectl:", err)
		}
	}
	enc := json.NewEncoder(os.Stdout)
	return enc.Encode(out)
}
