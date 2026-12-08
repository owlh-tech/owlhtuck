import QtQuick

// Grey text under a group of settings cards: what the group does, said once
// below it, so the cards themselves can keep short names (as the Mac's
// section footers do).
Item {
    id: n
    property string text: ""
    function px(v) { return Math.round(v * Theme.appScale) }

    implicitHeight: label.implicitHeight + px(6) + px(4)
    Accessible.role: Accessible.StaticText
    Accessible.name: text

    Text {
        id: label
        x: n.px(2)
        y: n.px(6)
        width: parent.width - n.px(4)
        text: n.text
        wrapMode: Text.Wrap
        font.family: Theme.fontSans
        font.pixelSize: n.px(12)
        color: Theme.app.winTextSecond
    }
}
