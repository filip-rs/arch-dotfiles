import QtQuick

// Smooth, momentum scrolling for a Flickable, ListView, GridView or a
// ScrollView's contentItem. Declare it next to the view and point it there:
//
//     SmoothScroll { id: listScroll; flickable: myList }
//
// Qt Quick has no kinetic touchpad scrolling on Linux (GTK and browsers do
// their own): content follows the fingers and stops dead when they lift, and
// a mouse wheel jumps a notch at a time. This takes over the view's wheel
// events:
//   - touchpad (pixel deltas): content follows the fingers 1:1, then glides on
//     at the speed the fingers had when they lifted, slowing at
//     `deceleration`. The glide is the view's own flick(), so bounds and
//     overshoot behave as with a drag.
//   - mouse wheel (angle deltas): each notch eases to its target instead of
//     jumping; quick spins add up.
// Ctrl/Shift + wheel are left to the view (zoom, horizontal scroll).
//
// Vertical only. `active` is true while this is moving the view. The view's
// own `moving` stays false during the 1:1 part, so bind a transient
// ScrollBar's `active` to it (see MullvadPopup) or it won't show.
//
// An invisible Item rather than a QtObject: Qt 6.12 crashes when a pointer
// handler owned by a QtObject is moved onto an item. Layouts and positioners
// skip invisible items, so it takes no space wherever it is declared.
Item {
    id: root
    visible: false
    width: 0
    height: 0

    property Flickable flickable: null
    property bool enabled: true

    // Mouse wheel: pixels per notch, and how long the ease to it takes.
    property real wheelStep: 110
    property int wheelDuration: 280
    // Touchpad glide: slowdown in px/s², and top speed in px/s.
    property real deceleration: 2200
    property real maxVelocity: 6000

    readonly property bool active: touching || ease.running || (flickable !== null && flickable.flicking)

    // ---- internals ----------------------------------------------------------
    property bool touching: false
    property var samples: []   // recent touchpad deltas: { t: ms, d: px }
    property real target: 0    // where the wheel ease is heading

    function bounds() {
        const f = root.flickable;
        const lo = f.originY - f.topMargin;
        return [lo, Math.max(lo, f.originY + f.contentHeight + f.bottomMargin - f.height)];
    }

    function clamp(y) {
        const b = root.bounds();
        return Math.min(Math.max(y, b[0]), b[1]);
    }

    // Stop whatever is moving the view: call before repositioning it yourself
    // (positionViewAtIndex), so a glide doesn't carry on from the old spot.
    function stop() {
        root.ease.stop();
        root.endTimer.stop();
        root.touching = false;
        root.samples = [];
        if (root.flickable && root.flickable.flicking)
            root.flickable.cancelFlick();
    }

    // Ease to a content position, e.g. to follow keyboard focus.
    function scrollTo(y) {
        if (!root.flickable) return;
        root.stop();
        root.target = root.clamp(y);
        root.ease.from = root.flickable.contentY;
        root.ease.to = root.target;
        root.ease.start();
    }

    // Ease just far enough that [start, start + length) is in view.
    function ensureVisible(start, length) {
        if (!root.flickable) return;
        const cur = root.ease.running ? root.target : root.flickable.contentY;
        let y = cur;
        if (start < cur)
            y = start;
        else if (start + length > cur + root.flickable.height)
            y = start + length - root.flickable.height;
        if (Math.abs(y - cur) > 0.5) root.scrollTo(y);
    }

    function handle(event) {
        const f = root.flickable;
        if (!f || (event.modifiers & (Qt.ControlModifier | Qt.ShiftModifier))) {
            event.accepted = false;
            return;
        }

        // Touchpads send pixel deltas and gesture phases; wheels send neither.
        if (event.phase !== Qt.NoScrollPhase || event.pixelDelta.y !== 0) {
            if (event.phase === Qt.ScrollBegin || !root.touching) {
                root.stop(); // fingers down: catch any glide
                root.touching = true;
            }
            const d = event.pixelDelta.y;
            if (d !== 0) {
                const now = Date.now();
                f.contentY = root.clamp(f.contentY - d);
                root.samples.push({ t: now, d: d });
                while (root.samples.length > 0 && now - root.samples[0].t > 150)
                    root.samples.shift();
            }
            // Lift arrives as ScrollEnd. Only when events carry no phases at
            // all (a compositor without axis_stop) does a pause stand in for
            // it; otherwise fingers resting mid-gesture would start a glide.
            if (event.phase === Qt.ScrollEnd)
                root.release(Date.now());
            else if (event.phase === Qt.NoScrollPhase)
                root.endTimer.restart();
        } else {
            const notches = event.angleDelta.y / 120;
            if (notches === 0) {
                event.accepted = false;
                return;
            }
            const from = root.ease.running ? root.target : f.contentY;
            root.stop();
            root.target = root.clamp(from - notches * root.wheelStep);
            root.ease.from = f.contentY;
            root.ease.to = root.target;
            root.ease.start();
        }
        event.accepted = true;
    }

    // Fingers lifted at `liftTime`: glide on at the speed of the last ~80 ms
    // of movement. Fingers that rested before lifting mean "stop here".
    function release(liftTime) {
        root.endTimer.stop();
        root.touching = false;
        const s = root.samples;
        root.samples = [];
        if (s.length < 2) return;
        const last = s[s.length - 1].t;
        if (liftTime - last > 60) return;

        const recent = s.filter(x => last - x.t <= 80);
        if (recent.length < 2) return;
        let sum = 0;
        for (let i = 1; i < recent.length; i++)
            sum += recent[i].d; // the first delta happened before the window opened
        const span = Math.max(last - recent[0].t, 10);
        let v = sum / span * 1000;
        if (Math.abs(v) < 100) return;
        v = Math.max(-root.maxVelocity, Math.min(root.maxVelocity, v));

        const f = root.flickable;
        f.flickDeceleration = root.deceleration;
        f.maximumFlickVelocity = root.maxVelocity;
        f.flick(0, v); // positive = towards the top, like a positive pixelDelta
    }

    property NumberAnimation ease: NumberAnimation {
        target: root.flickable
        property: "contentY"
        duration: root.wheelDuration
        easing.type: Easing.OutCubic
    }

    property Timer endTimer: Timer {
        interval: 90
        onTriggered: {
            const s = root.samples;
            root.release(s.length > 0 ? s[s.length - 1].t + 16 : 0);
        }
    }

    // Moved onto the view itself, so it sees wheel events before the view's
    // own handling (which it then blocks) wherever SmoothScroll is declared.
    WheelHandler {
        parent: root.flickable
        target: null
        // Qt 6.12 defaults this to mouse only (touchpad joins the default in
        // 6.13), which silently left every touchpad scroll to the view's own
        // momentum-less handling. Wheel events only come from mice and
        // touchpads anyway.
        acceptedDevices: PointerDevice.AllDevices
        enabled: root.enabled && root.flickable !== null && root.flickable.interactive
        onWheel: event => root.handle(event)
    }
}
