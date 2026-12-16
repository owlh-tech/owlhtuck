import QtQuick

// A WinUI 3 combo box: a 32 px button with the choice and a chevron, and
// its list opening over it with the current choice on the button. Closed,
// Up and Down change the choice at once, as WinUI's do; Space, Enter or
// Alt+Down open the list. `currentValue` is bound by the owner; `activated`
// asks for a new one.
Item {
    id: c
    // [{ text, value, tag }]: `tag`, when given, is a remark shown as a pill
    // after the text (Tag.qml), on the button and in the list.
    property var model: []
    property var currentValue
    signal activated(var value)

    function px(v) { return Math.round(v * Theme.appScale) }
    readonly property int currentIndex: {
        for (var i = 0; i < model.length; i++) if (model[i].value === currentValue) return i
        return -1
    }
    function focusBack(byMouse) { if (byMouse) ring.byMouse(); c.forceActiveFocus() }
    function _open(byMouse) {
        menu.items = model.map(function(m, i) { return { text: m.text, tag: m.tag || "", selected: i === c.currentIndex } })
        menu.open(c, byMouse)
    }
    function _step(d) {
        var i = Math.max(0, Math.min(model.length - 1, currentIndex + d))
        if (i !== currentIndex) activated(model[i].value)
    }

    implicitWidth: Math.max(px(150), widest + px(12) + px(38))
    implicitHeight: px(32)
    activeFocusOnTab: enabled
    Accessible.role: Accessible.ComboBox
    Accessible.name: currentTag ? label.text + ", " + currentTag : label.text

    // Measured again when the font changes too (the scale: the settings
    // window takes its monitor's DPI after it is made). advanceWidth() is a
    // call, so reading `font` here is what ties the binding to it.
    readonly property real widest: {
        var m = 0, f = metrics.font
        for (var i = 0; i < model.length; i++)
            m = Math.max(m, metrics.advanceWidth(model[i].text) + (model[i].tag ? px(8) + tag.widthOf(model[i].tag) : 0))
        return Math.ceil(m)
    }
    readonly property string currentTag: currentIndex >= 0 && model[currentIndex].tag ? model[currentIndex].tag : ""
    FontMetrics { id: metrics; font: label.font }

    Keys.onUpPressed: _step(-1)
    Keys.onDownPressed: (e) => { if (e.modifiers & Qt.AltModifier) _open(false); else _step(1) }
    Keys.onSpacePressed: _open(false)
    Keys.onReturnPressed: _open(false)
    Keys.onEnterPressed: _open(false)

    readonly property bool _down: area.pressed && area.containsMouse

    Rectangle {
        id: bg
        anchors.fill: parent
        radius: c.px(Theme.radiusControl)
        color: !c.enabled ? Theme.app.controlFillDisabled : c._down ? Theme.app.controlFillActive
             : area.containsMouse ? Theme.app.controlFillHover : Theme.app.controlFill
        border.width: Math.max(1, c.px(1))
        border.color: Theme.app.controlStroke
    }
    Rectangle {
        visible: c.enabled && !c._down
        x: bg.radius; width: parent.width - 2 * bg.radius
        height: Math.max(1, c.px(1))
        y: Theme.app.light ? parent.height - height : 0
        color: Theme.app.controlStrokeSecondary
    }

    Text {
        id: label
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: -c.px(1) / 2
        x: c.px(12)
        // Never over the chevron (or the tag): elided if the box is ever
        // narrower.
        width: Math.max(0, Math.min(implicitWidth, c.width - c.px(12) - c.px(38) - (tag.visible ? tag.width + c.px(8) : 0)))
        elide: Text.ElideRight
        text: c.currentIndex >= 0 ? c.model[c.currentIndex].text : ""
        font.family: Theme.fontSans
        font.pixelSize: c.px(14)
        color: c.enabled ? Theme.app.winText : Theme.app.textDisabled
    }
    Tag {
        id: tag
        objectName: "comboTag"
        visible: c.currentTag !== ""
        anchors.verticalCenter: parent.verticalCenter
        x: label.x + label.width + c.px(8)
        text: c.currentTag
        opacity: c.enabled ? 1 : 0.5
    }
    Text {
        anchors.verticalCenter: parent.verticalCenter
        anchors.right: parent.right
        anchors.rightMargin: c.px(14)
        anchors.verticalCenterOffset: c._down ? c.px(1) : 0
        text: ""          // ChevronDown
        font.family: Theme.fontIcons
        font.pixelSize: c.px(12)
        color: c.enabled ? Theme.app.winTextSecond : Theme.app.textDisabled
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        enabled: c.enabled
        onPressed: { ring.byMouse(); c.forceActiveFocus(Qt.MouseFocusReason) }
        onClicked: c._open(true)
    }

    FluentMenu {
        id: menu
        over: true
        onPicked: (i) => { if (i !== c.currentIndex) c.activated(c.model[i].value) }
    }

    FocusRing { id: ring }
}
