import QtQuick

// An item's icon: "glyph:<hex>" draws a Segoe Fluent Icons glyph on a quiet
// plate; anything else is an image URL (image://pocket-appicon/..., ...), drawn at
// the size apps draw their icons at so pixels land on pixels.
Item {
    id: icon
    property string source
    property int size: 24              // physical px, already scaled
    property color glyphColor: Theme.text

    readonly property bool isGlyph: source.startsWith("glyph:")
    implicitWidth: size
    implicitHeight: size

    Rectangle {
        anchors.fill: parent
        visible: icon.isGlyph
        radius: Math.round(icon.size * 0.22)
        color: Theme.hover
        Text {
            anchors.centerIn: parent
            text: icon.isGlyph ? String.fromCodePoint(parseInt(icon.source.substring(6), 16)) : ""
            font.family: Theme.fontIcons
            font.pixelSize: Math.round(icon.size * 0.58)
            color: icon.glyphColor
        }
    }
    Image {
        anchors.fill: parent
        visible: !icon.isGlyph && icon.source.length > 0
        source: icon.isGlyph ? "" : icon.source
        sourceSize: Qt.size(icon.size, icon.size)
        asynchronous: true
        cache: true
        smooth: false
        fillMode: Image.PreserveAspectFit
    }
}
