import QtQuick

// An item's icon: "glyph:<hex>" draws a Segoe Fluent Icons glyph on a quiet
// plate; "emoji:<text>" draws the emoji in Segoe UI Emoji; anything else is
// an image URL (image://pocket-appicon/..., ...), drawn at the size apps
// draw their icons at so pixels land on pixels. A file:/// image (a site's
// icon, a copied picture) is smoothed, as it comes at whatever size it has.
Item {
    id: icon
    property string source
    property int size: 24              // physical px, already scaled
    property color glyphColor: Theme.text

    readonly property bool isGlyph: source.startsWith("glyph:")
    readonly property bool isEmoji: source.startsWith("emoji:")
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
    Text {
        anchors.centerIn: parent
        visible: icon.isEmoji
        text: icon.isEmoji ? icon.source.substring(6) : ""
        textFormat: Text.PlainText
        font.family: Theme.fontEmoji
        font.pixelSize: Math.round(icon.size * 0.8)
        color: Theme.text
    }
    Image {
        anchors.fill: parent
        visible: !icon.isGlyph && !icon.isEmoji && icon.source.length > 0
        source: icon.isGlyph || icon.isEmoji ? "" : icon.source
        sourceSize: Qt.size(icon.size, icon.size)
        asynchronous: true
        cache: true
        smooth: icon.source.startsWith("file:")
        fillMode: Image.PreserveAspectFit
    }
}
