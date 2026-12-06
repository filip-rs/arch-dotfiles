pragma Singleton

import Quickshell

// Font families for the panels, in one place. Panels pick these up through
// their `import "../"`: font.family: Fonts.text / Fonts.icon.
//
// Both must be installed families (check with `fc-list : family`). A family
// that isn't installed doesn't fail: Qt quietly falls back to Noto Sans and
// takes each icon from whichever font happens to have it.
//   text: ttf-jetbrains-mono-nerd   icon: ttf-nerd-fonts-symbols
// The lockscreen (lock/) is a separate shell and sets its own fonts.
Singleton {
    readonly property string text: "JetBrainsMono Nerd Font"
    readonly property string icon: "Symbols Nerd Font"
}
