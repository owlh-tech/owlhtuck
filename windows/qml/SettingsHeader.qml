import QtQuick

// A group's name in the settings window: 14 px semibold, with Settings'
// room above it and a little below.
Item {
    id: h
    property string text: ""
    function px(v) { return Math.round(v * Theme.appScale) }

    implicitHeight: label.implicitHeight + px(22) + px(5)
    Accessible.role: Accessible.Heading
    Accessible.name: text

    Text {
        id: label
        y: h.px(22)
        text: h.text
        font.family: Theme.fontSans
        font.pixelSize: h.px(14)
        font.weight: Font.DemiBold
        color: Theme.app.winText
    }
}
