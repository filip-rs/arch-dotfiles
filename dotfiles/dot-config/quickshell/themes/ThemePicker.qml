import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import Quickshell
import Quickshell.Io
import "../"

// Theme picker (Super+Ctrl+T, or Theme in the Super+Ctrl+Space menu).
//
// Every premade theme as a small mock-up drawn in its own colours, a large
// preview of the focused one over the current wallpaper, and the three
// wallpaper-driven modes: auto match (closest premade theme), and Material
// colours from the wallpaper in dark or light.
//
// One `themectl list` call (scripts/desktop/themectl) supplies the themes,
// what is applied, and what auto-match picks for the wallpaper. Applying goes
// through theme_set.sh, the same front door the wofi menu and
// wallpaper_split.sh use. The panel stays open while a theme applies, so
// several can be tried in a row; it recolours itself with the rest of the
// desktop.
//
// Keys: arrows or Ctrl+H/J/K/L move, Enter applies, Tab cycles
// All/Dark/Light, typing filters by name, Backspace edits the filter, Escape
// clears it (then closes). Scrolling glides (SmoothScroll).
Item {
    id: window

    Scaler {
        id: scaler
        currentWidth: Screen.width
    }

    function s(val) {
        return scaler.s(val);
    }

    focus: true

    // -------------------------------------------------------------------------
    // COLOURS of the panel itself: the theme on screen now
    // -------------------------------------------------------------------------
    MatugenColors { id: _theme }
    readonly property color base: _theme.base
    readonly property color mantle: _theme.mantle
    readonly property color crust: _theme.crust
    readonly property color text: _theme.text
    readonly property color subtext0: _theme.subtext0
    readonly property color subtext1: _theme.subtext1
    readonly property color surface0: _theme.surface0
    readonly property color surface1: _theme.surface1
    readonly property color surface2: _theme.surface2
    readonly property color overlay0: _theme.overlay0
    readonly property color overlay1: _theme.overlay1
    // MatugenColors carries no accent; themectl reports the full live palette.
    readonly property color accent: window.listing && window.listing.current && window.listing.current.accent
                                    ? window.listing.current.accent : _theme.blue

    readonly property string scripts: Quickshell.env("HOME") + "/.config/scripts/desktop"

    // -------------------------------------------------------------------------
    // DATA
    // -------------------------------------------------------------------------
    property var listing: null
    property bool loading: true
    property string loadError: ""

    Process {
        id: lister
        // The first call after a pull also builds themectl (a second or two).
        command: ["bash", window.scripts + "/themectl.sh", "list"]
        property string err: ""
        stdout: StdioCollector {
            onStreamFinished: {
                let txt = this.text.trim();
                if (txt === "") return;
                try {
                    window.listing = JSON.parse(txt);
                    window.loadError = "";
                } catch (e) {
                    window.loadError = "themectl gave unreadable output";
                }
                window.loading = false;
            }
        }
        stderr: StdioCollector {
            onStreamFinished: lister.err = this.text.trim()
        }
        onExited: (code, status) => {
            window.loading = false;
            if (code !== 0 && window.listing === null)
                window.loadError = lister.err !== "" ? lister.err.split("\n").pop()
                                                     : "themectl failed (exit " + code + ")";
        }
    }

    function refresh() {
        if (!lister.running) lister.running = true;
    }

    Component.onCompleted: refresh()

    readonly property string mode: window.listing ? window.listing.mode : ""
    readonly property string applied: window.listing ? window.listing.applied : ""

    function themeBySlug(slug) {
        if (!window.listing || !slug) return null;
        for (let t of window.listing.themes)
            if (t.slug === slug) return t;
        return null;
    }

    // Chosen directly: a theme picked by hand, or the active auto mode.
    function isActive(item) {
        return item !== null && window.mode === item.mode;
    }

    // A premade theme that is on screen because auto-match picked it.
    function isMatched(item) {
        return item !== null && item.kind === "theme" && window.mode === "match" && window.applied === item.mode;
    }

    // -------------------------------------------------------------------------
    // APPLYING
    // -------------------------------------------------------------------------
    // The mode being applied right now, and the latest one asked for while it
    // runs (clicking through themes quickly applies only the last one).
    property string applying: ""
    property string queued: ""

    Process {
        id: applier
        onExited: (code, status) => {
            window.applying = "";
            if (window.queued !== "") {
                let m = window.queued;
                window.queued = "";
                window.apply(m);
            } else {
                window.refresh();
            }
        }
    }

    function apply(mode) {
        if (window.applying !== "") {
            window.queued = mode;
            return;
        }
        window.applying = mode;
        // setsid --wait: the theme finishes applying even if the panel closes
        // half-way, and onExited still says when it is done.
        applier.command = ["setsid", "--wait", "bash", window.scripts + "/theme_set.sh", mode];
        applier.running = true;
    }

    // -------------------------------------------------------------------------
    // MODEL
    // -------------------------------------------------------------------------
    property string filter: "all" // all | dark | light
    property string query: ""

    readonly property var autoInfo: ({
        "match": {
            icon: "\u{F0068}",
            title: "Auto match",
            sub: "Closest premade theme"
        },
        "wallpaper": {
            icon: "\u{F02E9}",
            title: "Wallpaper",
            sub: "Material colours, dark"
        },
        "wallpaper-light": {
            icon: "\u{F05A8}",
            title: "Wallpaper light",
            sub: "Material colours, light"
        }
    })

    readonly property var items: {
        let q = window.query.toLowerCase();
        let out = [];
        for (let m of ["match", "wallpaper", "wallpaper-light"]) {
            let info = window.autoInfo[m];
            if (q === "" || info.title.toLowerCase().indexOf(q) >= 0)
                out.push({ kind: "auto", mode: m });
        }
        if (!window.listing) return out;
        for (let t of window.listing.themes) {
            if (window.filter !== "all" && t.variant !== window.filter) continue;
            if (q !== "" && t.name.toLowerCase().indexOf(q) < 0 && t.slug.indexOf(q) < 0) continue;
            out.push({ kind: "theme", mode: t.slug, theme: t });
        }
        return out;
    }

    function count(variant) {
        if (!window.listing) return 0;
        let n = 0;
        for (let t of window.listing.themes)
            if (variant === "all" || t.variant === variant) n++;
        return n;
    }

    // What the user last pointed at, kept across model rebuilds (a refresh
    // after applying, a filter change) so focus doesn't jump back to the top.
    property string focusMode: ""

    onItemsChanged: Qt.callLater(window.restoreFocus)

    function restoreFocus() {
        let want = window.focusMode !== "" ? window.focusMode : window.mode;
        for (let i = 0; i < window.items.length; i++) {
            if (window.items[i].mode === want) {
                grid.currentIndex = i;
                gridScroll.stop();
                grid.positionViewAtIndex(i, GridView.Contain);
                return;
            }
        }
        grid.currentIndex = window.items.length > 0 ? 0 : -1;
    }

    function focusIndex(i) {
        if (i < 0 || i >= window.items.length) return;
        grid.currentIndex = i;
        window.focusMode = window.items[i].mode;
        // Ease the row into view rather than jumping to it
        const row = Math.floor(i / 3);
        gridScroll.ensureVisible(grid.originY + row * grid.cellHeight, grid.cellHeight);
    }

    // Focus follows the pointer only while it actually moves: cards gliding
    // under a resting pointer (keyboard navigation, scrolling) must not steal
    // focus from the keyboard.
    property point lastPointer: Qt.point(-1, -1)

    function pointerMoved(p) {
        if (p.x === window.lastPointer.x && p.y === window.lastPointer.y) return;
        window.lastPointer = p;
        const i = grid.indexAt(p.x + grid.contentX, p.y + grid.contentY);
        if (i >= 0 && i !== grid.currentIndex) {
            grid.currentIndex = i;
            window.focusMode = window.items[i].mode;
        }
    }

    readonly property var focused: grid.currentIndex >= 0 && grid.currentIndex < window.items.length
                                   ? window.items[grid.currentIndex] : null

    // Colours to preview for the focused item. Wallpaper modes are only known
    // once matugen has run, so they preview the live palette when active.
    readonly property var previewColors: {
        let f = window.focused;
        if (!f || !window.listing) return null;
        if (f.kind === "theme") return f.theme.colors;
        if (f.mode === "match") {
            let t = window.themeBySlug(window.listing.match);
            return t ? t.colors : null;
        }
        return window.mode === f.mode ? window.listing.current : null;
    }

    // -------------------------------------------------------------------------
    // KEYS
    // -------------------------------------------------------------------------
    Keys.onPressed: event => {
        const k = event.key;
        const ctrl = (event.modifiers & Qt.ControlModifier) !== 0;
        let i = grid.currentIndex;
        if (k === Qt.Key_Escape) {
            if (window.query === "") return; // let Main.qml close the panel
            window.query = "";
        } else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
            if (window.focused) window.apply(window.focused.mode);
        } else if (k === Qt.Key_Left || (ctrl && k === Qt.Key_H)) {
            window.focusIndex(i - 1);
        } else if (k === Qt.Key_Right || (ctrl && k === Qt.Key_L)) {
            window.focusIndex(i + 1);
        } else if (k === Qt.Key_Up || (ctrl && k === Qt.Key_K)) {
            window.focusIndex(i - 3);
        } else if (k === Qt.Key_Down || (ctrl && k === Qt.Key_J)) {
            window.focusIndex(Math.min(i + 3, window.items.length - 1));
        } else if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
            const order = ["all", "dark", "light"];
            const step = k === Qt.Key_Backtab ? 2 : 1;
            window.filter = order[(order.indexOf(window.filter) + step) % 3];
        } else if (k === Qt.Key_Backspace) {
            window.query = ctrl ? "" : window.query.slice(0, -1);
        } else if (!ctrl && event.text.length === 1 && event.text >= " ") {
            window.query += event.text;
        } else {
            return;
        }
        event.accepted = true;
    }

    // -------------------------------------------------------------------------
    // HELPERS
    // -------------------------------------------------------------------------
    function fileUrl(path) {
        if (!path) return "";
        return "file://" + path.split("/").map(encodeURIComponent).join("/");
    }

    // c[key] with a fallback, for palettes missing optional keys.
    function pick(c, key, fallback) {
        return c && c[key] ? c[key] : fallback;
    }

    // -------------------------------------------------------------------------
    // INLINE COMPONENTS
    // -------------------------------------------------------------------------

    // A code editor in miniature, drawn entirely in palette `c`: title bar
    // with window dots, a few lines of "syntax", and a bar strip.
    component ThemeMock: Item {
        id: mock
        property var c
        clip: true

        Rectangle {
            anchors.fill: parent
            color: mock.c.base
        }

        Column {
            anchors.fill: parent
            anchors.margins: window.s(9)
            spacing: window.s(6)

            Row {
                spacing: window.s(4)
                Repeater {
                    model: ["red", "yellow", "green"]
                    Rectangle {
                        required property string modelData
                        width: window.s(6)
                        height: width
                        radius: width / 2
                        color: mock.c[modelData]
                    }
                }
                Item { width: window.s(6); height: 1 }
                Rectangle {
                    width: window.s(46)
                    height: window.s(5)
                    radius: height / 2
                    anchors.verticalCenter: parent.verticalCenter
                    color: mock.c.surface1
                }
            }

            // [key, width] segments per line: keyword, name, punctuation...
            Repeater {
                model: [
                    [["mauve", 22], ["blue", 34], ["overlay2", 8], ["peach", 14]],
                    [["overlay1", 70]],
                    [["text", 12], ["teal", 26], ["text", 6], ["green", 40]],
                    [["mauve", 18], ["yellow", 22], ["red", 16]]
                ]
                Row {
                    required property var modelData
                    required property int index
                    spacing: window.s(4)
                    x: index === 2 || index === 3 ? window.s(10) : 0
                    Repeater {
                        model: parent.modelData
                        Rectangle {
                            required property var modelData
                            width: window.s(modelData[1])
                            height: window.s(5)
                            radius: height / 2
                            color: window.pick(mock.c, modelData[0], mock.c.text)
                        }
                    }
                }
            }
        }

        // Bar strip with an accent "workspace" pill
        Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: window.s(14)
            color: mock.c.mantle

            Row {
                anchors.left: parent.left
                anchors.leftMargin: window.s(9)
                anchors.verticalCenter: parent.verticalCenter
                spacing: window.s(3)
                Rectangle { width: window.s(16); height: window.s(5); radius: height / 2; color: window.pick(mock.c, "accent", mock.c.blue) }
                Rectangle { width: window.s(5); height: window.s(5); radius: height / 2; color: mock.c.surface2 }
                Rectangle { width: window.s(5); height: window.s(5); radius: height / 2; color: mock.c.surface2 }
            }
            Rectangle {
                anchors.right: parent.right
                anchors.rightMargin: window.s(9)
                anchors.verticalCenter: parent.verticalCenter
                width: window.s(22)
                height: window.s(5)
                radius: height / 2
                color: mock.c.overlay1
            }
        }
    }

    // A row of swatches from palette `c`.
    component Swatches: Row {
        id: sw
        property var c
        property var keys: ["accent", "blue", "teal", "green", "yellow", "peach", "red", "mauve"]
        property int size: window.s(9)
        spacing: window.s(3)
        Repeater {
            model: sw.c ? sw.keys : []
            Rectangle {
                required property string modelData
                width: sw.size
                height: sw.size
                radius: sw.size / 2
                color: window.pick(sw.c, modelData, "transparent")
                border.width: 1
                border.color: Qt.rgba(0, 0, 0, 0.18)
            }
        }
    }

    // The wallpaper with a desktop in palette `c` on top: a terminal, a
    // notification and the bar, laid out like the real thing.
    component DesktopMock: Item {
        id: desk
        property var c
        property string wallpaper: ""
        clip: true

        Image {
            anchors.fill: parent
            source: window.fileUrl(desk.wallpaper)
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize.width: window.s(900)
        }

        Rectangle {
            anchors.fill: parent
            visible: desk.wallpaper === ""
            color: window.crust
        }

        // Terminal window, framed like Hyprland's active border
        Rectangle {
            visible: !!desk.c
            x: parent.width * 0.04
            y: parent.height * 0.07
            width: parent.width * 0.6
            height: parent.height * 0.68
            radius: window.s(8)
            color: desk.c ? desk.c.base : "transparent"
            border.width: window.s(2)
            border.color: desk.c ? window.pick(desk.c, "border", desk.c.surface2) : "transparent"

            Column {
                anchors.fill: parent
                anchors.margins: window.s(10)
                spacing: window.s(3)

                // [text, palette key] runs per line
                Repeater {
                    model: [
                        [["filip", "term_green"], ["@", "text"], ["arch", "term_blue"], [" ~/dotfiles", "text"]],
                        [["❯ ", "accent"], ["ls", "text"]],
                        [["nvim/  quickshell/  ", "term_blue"], ["scripts/", "term_blue"]],
                        [["README.md  ", "text"], ["install.sh", "term_green"]],
                        [["❯ ", "accent"], ["git status -s", "text"]],
                        [[" M ", "term_yellow"], ["themes/nord.json", "text"]],
                        [["?? ", "term_red"], ["themes/lapis.json", "subtext0"]],
                        [["# all clean otherwise", "overlay1"]],
                        [["❯ ", "accent"], ["█", "sapphire"]]
                    ]
                    Row {
                        required property var modelData
                        Repeater {
                            model: parent.modelData
                            Text {
                                required property var modelData
                                text: modelData[0]
                                color: desk.c ? window.pick(desk.c, modelData[1], desk.c.text) : "transparent"
                                font.family: Fonts.text
                                font.pixelSize: window.s(11)
                            }
                        }
                    }
                }
            }
        }

        // Notification
        Rectangle {
            visible: !!desk.c
            x: parent.width * 0.67
            y: parent.height * 0.07
            width: parent.width * 0.29
            height: notifCol.implicitHeight + window.s(16)
            radius: window.s(8)
            color: desk.c ? desk.c.mantle : "transparent"
            border.width: 1
            border.color: desk.c ? window.pick(desk.c, "border", desk.c.surface2) : "transparent"

            Column {
                id: notifCol
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.top: parent.top
                anchors.margins: window.s(8)
                spacing: window.s(3)
                Text {
                    width: parent.width
                    text: "Theme"
                    elide: Text.ElideRight
                    color: desk.c ? desk.c.text : "transparent"
                    font.family: Fonts.text
                    font.pixelSize: window.s(11)
                    font.bold: true
                }
                Text {
                    width: parent.width
                    text: "Applied to every app"
                    elide: Text.ElideRight
                    color: desk.c ? desk.c.subtext0 : "transparent"
                    font.family: Fonts.text
                    font.pixelSize: window.s(10)
                }
                Rectangle {
                    width: window.s(44)
                    height: window.s(14)
                    radius: height / 2
                    color: desk.c ? window.pick(desk.c, "accent", desk.c.blue) : "transparent"
                }
            }
        }

        // Bar along the bottom, as waybar sits
        Rectangle {
            visible: !!desk.c
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: window.s(22)
            color: desk.c ? desk.c.base : "transparent"

            Row {
                anchors.left: parent.left
                anchors.leftMargin: window.s(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: window.s(5)
                Rectangle { width: window.s(22); height: window.s(8); radius: height / 2; color: desk.c ? window.pick(desk.c, "accent", desk.c.blue) : "transparent" }
                Repeater {
                    model: 3
                    Rectangle { width: window.s(8); height: window.s(8); radius: height / 2; color: desk.c ? desk.c.surface2 : "transparent" }
                }
            }
            Text {
                anchors.centerIn: parent
                text: Qt.formatTime(new Date(), "HH:mm")
                color: desk.c ? desk.c.text : "transparent"
                font.family: Fonts.text
                font.pixelSize: window.s(11)
                font.bold: true
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: window.s(10)
                anchors.verticalCenter: parent.verticalCenter
                spacing: window.s(6)
                Repeater {
                    model: ["green", "yellow", "red"]
                    Rectangle {
                        required property string modelData
                        width: window.s(14)
                        height: window.s(6)
                        radius: height / 2
                        color: desk.c ? desk.c[modelData] : "transparent"
                    }
                }
            }
        }
    }

    // -------------------------------------------------------------------------
    // UI
    // -------------------------------------------------------------------------
    Rectangle {
        anchors.fill: parent
        radius: window.s(20)
        color: window.base
        border.color: window.surface0
        border.width: 1
        clip: true

        ColumnLayout {
            anchors.fill: parent
            anchors.margins: window.s(24)
            spacing: window.s(16)

            // ── HEADER ──
            RowLayout {
                Layout.fillWidth: true
                spacing: window.s(12)

                Text {
                    text: "\u{F03D8}"
                    color: window.accent
                    font.family: Fonts.icon
                    font.pixelSize: window.s(26)
                }

                ColumnLayout {
                    spacing: 0
                    Text {
                        text: "Themes"
                        color: window.text
                        font.family: Fonts.text
                        font.pixelSize: window.s(22)
                        font.bold: true
                    }
                    Text {
                        text: {
                            if (!window.listing) return window.loading ? "Loading…" : "";
                            let m = window.mode;
                            if (m === "match") {
                                let t = window.themeBySlug(window.applied);
                                return "Now: " + (t ? t.name : window.applied) + " · picked by auto match";
                            }
                            if (m === "wallpaper") return "Now: colours from the wallpaper";
                            if (m === "wallpaper-light") return "Now: light colours from the wallpaper";
                            let t = window.themeBySlug(m);
                            return "Now: " + (t ? t.name : m);
                        }
                        color: window.subtext1
                        font.family: Fonts.text
                        font.pixelSize: window.s(12)
                    }
                }

                Item { Layout.fillWidth: true }

                // Name filter, shown while typing
                Rectangle {
                    visible: window.query !== ""
                    Layout.preferredHeight: window.s(30)
                    Layout.preferredWidth: queryRow.implicitWidth + window.s(24)
                    radius: height / 2
                    color: window.surface0
                    border.width: 1
                    border.color: window.accent

                    Row {
                        id: queryRow
                        anchors.centerIn: parent
                        spacing: window.s(7)
                        Text {
                            text: "\u{F0349}"
                            color: window.accent
                            font.family: Fonts.icon
                            font.pixelSize: window.s(13)
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            text: window.query
                            color: window.text
                            font.family: Fonts.text
                            font.pixelSize: window.s(13)
                            anchors.verticalCenter: parent.verticalCenter
                        }
                    }
                }

                // All / Dark / Light
                Rectangle {
                    Layout.preferredHeight: window.s(30)
                    Layout.preferredWidth: chips.implicitWidth + window.s(6)
                    radius: height / 2
                    color: window.mantle

                    Row {
                        id: chips
                        anchors.centerIn: parent
                        spacing: window.s(2)

                        Repeater {
                            model: [
                                { key: "all", label: "All", icon: "" },
                                { key: "dark", label: "Dark", icon: "\u{F0594}" },
                                { key: "light", label: "Light", icon: "\u{F05A8}" }
                            ]
                            Rectangle {
                                id: chip
                                required property var modelData
                                readonly property bool on: window.filter === modelData.key
                                width: chipRow.implicitWidth + window.s(20)
                                height: window.s(24)
                                radius: height / 2
                                color: on ? window.surface1 : (chipMa.containsMouse ? window.surface0 : "transparent")
                                Behavior on color { ColorAnimation { duration: 120 } }

                                Row {
                                    id: chipRow
                                    anchors.centerIn: parent
                                    spacing: window.s(5)
                                    Text {
                                        visible: chip.modelData.icon !== ""
                                        text: chip.modelData.icon
                                        color: chip.on ? window.accent : window.subtext1
                                        font.family: Fonts.icon
                                        font.pixelSize: window.s(12)
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                    Text {
                                        text: chip.modelData.label + "  " + window.count(chip.modelData.key)
                                        color: chip.on ? window.text : window.subtext1
                                        font.family: Fonts.text
                                        font.pixelSize: window.s(12)
                                        font.bold: chip.on
                                        anchors.verticalCenter: parent.verticalCenter
                                    }
                                }

                                MouseArea {
                                    id: chipMa
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: window.filter = chip.modelData.key
                                }
                            }
                        }
                    }
                }
            }

            // ── BODY ──
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: window.s(20)

                // Grid of auto modes + themes
                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    HoverHandler {
                        onPointChanged: window.pointerMoved(point.position)
                    }

                    SmoothScroll {
                        id: gridScroll
                        flickable: grid
                        wheelStep: window.s(166) // one row of cards per notch
                    }

                    GridView {
                        id: grid
                        anchors.fill: parent
                        clip: true
                        cellWidth: Math.floor(width / 3)
                        cellHeight: window.s(166)
                        model: window.items
                        boundsBehavior: Flickable.StopAtBounds
                        highlightFollowsCurrentItem: false
                        currentIndex: -1

                        ScrollBar.vertical: ScrollBar {
                            policy: grid.contentHeight > grid.height ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                            contentItem: Rectangle {
                                implicitWidth: window.s(4)
                                radius: width / 2
                                color: window.surface2
                            }
                        }

                        delegate: Item {
                            id: cell
                            required property var modelData
                            required property int index

                            readonly property bool focused: grid.currentIndex === index
                            readonly property bool active: window.isActive(modelData)
                            readonly property bool matched: window.isMatched(modelData)
                            readonly property bool busy: window.applying === modelData.mode
                                                         || window.queued === modelData.mode
                            readonly property var c: modelData.kind === "theme" ? modelData.theme.colors : null

                            width: grid.cellWidth
                            height: grid.cellHeight

                            Rectangle {
                                id: card
                                anchors.fill: parent
                                anchors.margins: window.s(6)
                                anchors.rightMargin: window.s(12)
                                radius: window.s(14)
                                color: cell.c ? cell.c.mantle : window.mantle
                                clip: true

                                scale: cellMa.pressed ? 0.97 : 1.0
                                Behavior on scale { NumberAnimation { duration: 90 } }

                                // ── premade theme: mock-up + name strip ──
                                Loader {
                                    active: !!cell.c
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.top: parent.top
                                    height: parent.height - window.s(36)
                                    sourceComponent: Component {
                                        ThemeMock { c: cell.c }
                                    }
                                }

                                RowLayout {
                                    visible: !!cell.c
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: window.s(36)
                                    anchors.leftMargin: window.s(10)
                                    anchors.rightMargin: window.s(10)
                                    spacing: window.s(6)

                                    Text {
                                        text: cell.c && cell.modelData.theme.variant === "light" ? "\u{F05A8}" : "\u{F0594}"
                                        color: cell.c ? cell.c.subtext1 : "transparent"
                                        font.family: Fonts.icon
                                        font.pixelSize: window.s(12)
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        text: cell.c ? cell.modelData.theme.name : ""
                                        elide: Text.ElideRight
                                        color: cell.c ? cell.c.text : "transparent"
                                        font.family: Fonts.text
                                        font.pixelSize: window.s(12)
                                        font.bold: true
                                    }
                                    Swatches {
                                        c: cell.c
                                        keys: ["accent", "blue", "green", "yellow", "red"]
                                        size: window.s(7)
                                        spacing: window.s(2)
                                    }
                                }

                                // ── auto mode: the wallpaper, dimmed, with a label ──
                                Image {
                                    visible: !cell.c
                                    anchors.fill: parent
                                    source: !cell.c && window.listing ? window.fileUrl(window.listing.thumb) : ""
                                    fillMode: Image.PreserveAspectCrop
                                    asynchronous: true
                                    sourceSize.width: window.s(400)
                                }
                                Rectangle {
                                    visible: !cell.c
                                    anchors.fill: parent
                                    gradient: Gradient {
                                        GradientStop { position: 0.0; color: Qt.rgba(window.crust.r, window.crust.g, window.crust.b, 0.25) }
                                        GradientStop { position: 1.0; color: Qt.rgba(window.crust.r, window.crust.g, window.crust.b, 0.92) }
                                    }
                                }
                                ColumnLayout {
                                    visible: !cell.c
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    anchors.margins: window.s(12)
                                    spacing: window.s(2)

                                    readonly property var info: cell.modelData.kind === "auto" ? window.autoInfo[cell.modelData.mode] : null
                                    readonly property var matchTheme: cell.modelData.mode === "match" && window.listing
                                                                      ? window.themeBySlug(window.listing.match) : null

                                    RowLayout {
                                        spacing: window.s(7)
                                        Text {
                                            text: parent.parent.info ? parent.parent.info.icon : ""
                                            color: window.accent
                                            font.family: Fonts.icon
                                            font.pixelSize: window.s(16)
                                        }
                                        Text {
                                            text: parent.parent.info ? parent.parent.info.title : ""
                                            color: window.text
                                            font.family: Fonts.text
                                            font.pixelSize: window.s(14)
                                            font.bold: true
                                        }
                                    }
                                    Text {
                                        Layout.fillWidth: true
                                        elide: Text.ElideRight
                                        text: parent.matchTheme ? "\u{2192} " + parent.matchTheme.name
                                                                : (parent.info ? parent.info.sub : "")
                                        color: parent.matchTheme ? window.text : window.subtext0
                                        font.family: Fonts.text
                                        font.pixelSize: window.s(12)
                                    }
                                    Swatches {
                                        visible: !!parent.matchTheme
                                        c: parent.matchTheme ? parent.matchTheme.colors : null
                                        size: window.s(8)
                                    }
                                }

                                // ── state badges ──
                                Rectangle {
                                    visible: cell.active || cell.matched || cell.busy
                                    anchors.top: parent.top
                                    anchors.right: parent.right
                                    anchors.margins: window.s(8)
                                    height: window.s(20)
                                    width: badgeRow.implicitWidth + window.s(14)
                                    radius: height / 2
                                    color: Qt.rgba(window.crust.r, window.crust.g, window.crust.b, 0.85)

                                    Row {
                                        id: badgeRow
                                        anchors.centerIn: parent
                                        spacing: window.s(4)
                                        Text {
                                            text: cell.busy ? "\u{F0450}" : "\u{F05E0}"
                                            color: window.accent
                                            font.family: Fonts.icon
                                            font.pixelSize: window.s(11)
                                            anchors.verticalCenter: parent.verticalCenter
                                            RotationAnimation on rotation {
                                                running: cell.busy
                                                from: 0; to: 360; duration: 900
                                                loops: Animation.Infinite
                                            }
                                        }
                                        Text {
                                            text: cell.busy ? "Applying" : (cell.matched ? "Matched" : "Active")
                                            color: window.text
                                            font.family: Fonts.text
                                            font.pixelSize: window.s(10)
                                            anchors.verticalCenter: parent.verticalCenter
                                        }
                                    }
                                }
                            }

                            // Focus ring, in the panel's accent so it reads on any card
                            Rectangle {
                                anchors.fill: card
                                anchors.margins: -window.s(3)
                                radius: card.radius + window.s(3)
                                color: "transparent"
                                border.width: window.s(2)
                                border.color: cell.focused ? window.accent
                                                           : (cell.active || cell.matched ? Qt.rgba(window.accent.r, window.accent.g, window.accent.b, 0.35) : "transparent")
                                Behavior on border.color { ColorAnimation { duration: 120 } }
                            }

                            MouseArea {
                                id: cellMa
                                anchors.fill: card
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: {
                                    grid.currentIndex = cell.index;
                                    window.focusMode = cell.modelData.mode;
                                    window.apply(cell.modelData.mode);
                                }
                            }
                        }
                    }

                    // Loading / error / no results
                    Text {
                        anchors.centerIn: parent
                        visible: window.loadError !== "" || (window.listing && window.items.length === 0)
                        width: parent.width * 0.8
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.Wrap
                        text: window.loadError !== "" ? "Could not list themes:\n" + window.loadError
                                                      : "No theme matches \u{201C}" + window.query + "\u{201D}"
                        color: window.loadError !== "" ? _theme.red : window.subtext1
                        font.family: Fonts.text
                        font.pixelSize: window.s(13)
                    }
                }

                // ── PREVIEW ──
                ColumnLayout {
                    Layout.preferredWidth: window.s(470)
                    Layout.maximumWidth: window.s(470)
                    Layout.fillHeight: true
                    spacing: window.s(14)

                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: width * 10 / 16
                        radius: window.s(14)
                        color: window.crust
                        clip: true

                        DesktopMock {
                            id: desktop
                            anchors.fill: parent
                            c: window.previewColors
                            wallpaper: window.listing ? window.listing.thumb : ""
                        }

                        // Wallpaper modes before matugen has run
                        Rectangle {
                            visible: window.focused !== null && window.previewColors === null && window.listing !== null
                            anchors.centerIn: parent
                            width: noPrevText.implicitWidth + window.s(28)
                            height: noPrevText.implicitHeight + window.s(18)
                            radius: window.s(10)
                            color: Qt.rgba(window.crust.r, window.crust.g, window.crust.b, 0.85)
                            Text {
                                id: noPrevText
                                anchors.centerIn: parent
                                horizontalAlignment: Text.AlignHCenter
                                text: "Colours are made from this wallpaper\nwhen you apply it"
                                color: window.text
                                font.family: Fonts.text
                                font.pixelSize: window.s(12)
                            }
                        }
                    }

                    // Name and details
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: window.s(4)

                        readonly property var f: window.focused
                        readonly property var matchTheme: f && f.mode === "match" ? window.themeBySlug(window.listing ? window.listing.match : "") : null

                        Text {
                            Layout.fillWidth: true
                            elide: Text.ElideRight
                            text: {
                                let f = parent.f;
                                if (!f) return "";
                                if (f.kind === "theme") return f.theme.name;
                                if (f.mode === "match") return "Auto match" + (parent.matchTheme ? ": " + parent.matchTheme.name : "");
                                return window.autoInfo[f.mode].title;
                            }
                            color: window.text
                            font.family: Fonts.text
                            font.pixelSize: window.s(20)
                            font.bold: true
                        }
                        Text {
                            Layout.fillWidth: true
                            wrapMode: Text.Wrap
                            text: {
                                let f = parent.f;
                                if (!f || !window.listing) return "";
                                if (f.kind === "theme") {
                                    let t = f.theme;
                                    return (t.variant === "light" ? "Light" : "Dark") + " theme" + (t.author ? " by " + t.author : "");
                                }
                                if (f.mode === "match") {
                                    let rest = [];
                                    for (let r of (window.listing.ranking || []).slice(1, 4)) {
                                        let t = window.themeBySlug(r.slug);
                                        if (t) rest.push(t.name);
                                    }
                                    return "The premade " + window.listing.matchVariant + " theme closest to the wallpaper. Picks again when the wallpaper changes."
                                           + (rest.length ? "\nRunners-up: " + rest.join(", ") : "");
                                }
                                if (f.mode === "wallpaper")
                                    return "Material You colours generated from the wallpaper by matugen, dark. Follows the wallpaper.";
                                return "Material You colours generated from the wallpaper by matugen, light. Follows the wallpaper.";
                            }
                            color: window.subtext1
                            font.family: Fonts.text
                            font.pixelSize: window.s(12)
                        }
                    }

                    // Full palette: main colours, then the 16 terminal colours
                    Column {
                        Layout.fillWidth: true
                        spacing: window.s(6)
                        visible: window.previewColors !== null

                        Swatches {
                            c: window.previewColors
                            keys: ["base", "mantle", "surface1", "overlay1", "subtext0", "text", "accent", "blue", "sapphire", "teal", "green", "yellow", "peach", "red", "maroon", "mauve", "pink"]
                            size: window.s(20)
                            spacing: window.s(5)
                        }
                        Swatches {
                            c: window.previewColors
                            keys: ["term_black", "term_red", "term_green", "term_yellow", "term_blue", "term_magenta", "term_cyan", "term_white"]
                            size: window.s(14)
                            spacing: window.s(5)
                        }
                        Swatches {
                            c: window.previewColors
                            keys: ["term_bright_black", "term_bright_red", "term_bright_green", "term_bright_yellow", "term_bright_blue", "term_bright_magenta", "term_bright_cyan", "term_bright_white"]
                            size: window.s(14)
                            spacing: window.s(5)
                        }
                    }

                    Item { Layout.fillHeight: true }

                    // Apply
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: window.s(12)

                        Text {
                            Layout.fillWidth: true
                            text: "\u{2190}\u{2191}\u{2192}\u{2193} or Ctrl+HJKL move · Enter apply\nTab filter · type to search"
                            elide: Text.ElideRight
                            maximumLineCount: 2
                            color: window.overlay1
                            font.family: Fonts.text
                            font.pixelSize: window.s(10)
                        }

                        Rectangle {
                            id: applyBtn
                            readonly property var f: window.focused
                            readonly property bool busy: f !== null && (window.applying === f.mode || window.queued === f.mode)
                            // Auto modes can always be re-run (new wallpaper,
                            // new match); a theme already on screen cannot.
                            readonly property bool current: f !== null && f.kind === "theme" && window.isActive(f)
                            Layout.preferredWidth: window.s(130)
                            Layout.preferredHeight: window.s(40)
                            radius: window.s(12)
                            enabled: f !== null && !busy && !current
                            color: enabled ? (applyMa.containsMouse ? Qt.lighter(window.accent, 1.1) : window.accent) : window.surface1
                            Behavior on color { ColorAnimation { duration: 120 } }

                            Text {
                                anchors.centerIn: parent
                                text: applyBtn.busy ? "Applying…" : (applyBtn.current ? "Active" : (applyBtn.f && applyBtn.f.kind === "auto" && window.isActive(applyBtn.f) ? "Re-apply" : "Apply"))
                                // Light ink on a dark accent, dark ink on a light one
                                color: !applyBtn.enabled ? window.subtext1
                                       : ((0.299 * window.accent.r + 0.587 * window.accent.g + 0.114 * window.accent.b) > 0.55 ? "#11111b" : "#f5f5f5")
                                font.family: Fonts.text
                                font.pixelSize: window.s(14)
                                font.bold: true
                            }

                            MouseArea {
                                id: applyMa
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: applyBtn.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
                                onClicked: if (applyBtn.enabled) window.apply(applyBtn.f.mode)
                            }
                        }
                    }
                }
            }
        }
    }
}
