import QtQuick

// The preview pane: the right side of the search view, always there while
// searching, following the selection. A window's live thumbnail and a file's
// own preview handler are native windows that Pocket keeps over `media`; the
// rest is drawn here.
Item {
    id: pane
    required property var pocket
    required property var px
    required property var iconSize

    readonly property var p: pocket.preview
    readonly property string kind: p.kind || ""
    readonly property string type: p.type || ""
    readonly property var info: p.data || ({})

    // The native previews' rectangle, in window (physical) px.
    function reportMedia() {
        var r = media.mapToItem(null, 0, 0, media.width, media.height)
        pocket.setPreviewRect(Math.round(r.x), Math.round(r.y), Math.round(r.width), Math.round(r.height))
    }
    onWidthChanged: reportMedia()
    onHeightChanged: reportMedia()
    Component.onCompleted: reportMedia()

    Rectangle {
        anchors { left: parent.left; top: parent.top; bottom: parent.bottom }
        width: Math.max(1, pane.px(1))
        color: Theme.divider
    }

    component Meta: Text {
        textFormat: Text.PlainText
        width: parent ? parent.width : 0
        visible: text.length > 0
        font.family: Theme.fontText
        font.pixelSize: pane.px(12)
        color: Theme.textThird
        elide: Text.ElideMiddle
    }

    Text {
        textFormat: Text.PlainText
        anchors.centerIn: parent
        visible: pane.kind === ""
        text: qsTr("Nothing selected")
        font.family: Theme.fontText
        font.pixelSize: pane.px(13)
        color: Theme.textThird
    }

    Item {
        anchors { fill: parent; margins: pane.px(16); leftMargin: pane.px(17) }
        visible: pane.kind !== ""

        // What a file, an image or a window looks like: the top part.
        Item {
            id: media
            anchors { left: parent.left; right: parent.right; top: parent.top }
            height: Math.round(parent.height * 0.62)
            onXChanged: pane.reportMedia()
            onYChanged: pane.reportMedia()
            onWidthChanged: pane.reportMedia()
            onHeightChanged: pane.reportMedia()
            readonly property bool used: pane.kind === "window" || pane.kind === "clip"
                                         || ((pane.kind === "file" || pane.kind === "folder") && pane.type !== "")
            // A clipboard entry: its picture, else its text.
            readonly property bool clipImage: pane.kind === "clip" && !!pane.p.url
            readonly property bool clipText: pane.kind === "clip" && !pane.p.url

            // Image: fitted.
            Image {
                anchors.fill: parent
                visible: pane.type === "image" || media.clipImage
                source: visible ? (pane.p.url || "") : ""
                sourceSize: Qt.size(width, height)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
                autoTransform: true
            }
            // Text and code: the first part, monospace.
            Rectangle {
                anchors.fill: parent
                visible: pane.type === "text" || pane.type === "markdown" || media.clipText
                color: Theme.card
                radius: pane.px(Theme.radiusControl)
                border.width: Math.max(1, pane.px(1))
                border.color: Theme.divider
                clip: true
                Text {
                    anchors { fill: parent; margins: pane.px(10) }
                    text: media.clipText ? (pane.info.text || pane.p.title || "") : (pane.p.text || "")
                    textFormat: pane.type === "markdown" ? Text.MarkdownText : Text.PlainText
                    // Copied text is mostly prose and links: wrapped. A file is code: as laid out.
                    wrapMode: pane.type === "markdown" ? Text.Wrap : media.clipText ? Text.WrapAnywhere : Text.NoWrap
                    font.family: pane.type === "markdown" ? Theme.fontText : Theme.fontMono
                    font.pixelSize: pane.type === "markdown" ? pane.px(12) : pane.px(11)
                    color: Theme.textSecond
                    linkColor: pane.pocket.accent
                    clip: true
                }
            }
            // A folder: its first items.
            Column {
                anchors.fill: parent
                visible: pane.type === "folder"
                spacing: pane.px(4)
                clip: true
                Repeater {
                    model: pane.type === "folder" ? pane.p.children : []
                    delegate: Text {
                        required property string modelData
                        width: parent.width
                        text: modelData
                        elide: Text.ElideRight
                        font.family: Theme.fontText
                        font.pixelSize: pane.px(12)
                        color: Theme.textSecond
                    }
                }
            }
            // Anything else: the shell's large thumbnail, unless the file's
            // preview handler is drawing over it.
            Image {
                anchors.centerIn: parent
                width: Math.min(parent.width, parent.height)
                height: width
                visible: pane.type === "other" && !pane.p.handler
                source: visible ? "image://pocket-thumb/" + encodeURIComponent(pane.p.target) : ""
                sourceSize: Qt.size(width, height)
                fillMode: Image.PreserveAspectFit
                asynchronous: true
            }
        }

        // Everything that is not a file or a window: a large icon instead.
        ItemIcon {
            id: bigIcon
            anchors { horizontalCenter: parent.horizontalCenter; top: parent.top; topMargin: pane.px(36) }
            size: pane.kind === "emoji" ? pane.iconSize(96) : pane.iconSize(64)
            source: pane.p.icon || ""
            visible: !media.used && pane.kind !== "calculation" && pane.kind !== "conversion"
        }

        // The answer, for a sum or a conversion.
        Column {
            visible: pane.kind === "calculation" || pane.kind === "conversion"
            anchors { left: parent.left; right: parent.right; top: parent.top; topMargin: pane.px(36) }
            spacing: pane.px(6)
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: pane.info.text || ""
                wrapMode: Text.WrapAnywhere
                horizontalAlignment: Text.AlignHCenter
                font.family: Theme.fontDisplay
                font.pixelSize: pane.px(30)
                font.weight: Font.DemiBold
                font.features: { "tnum": 1 }
                color: Theme.text
            }
            Meta { horizontalAlignment: Text.AlignHCenter; text: pane.info.expression || pane.p.subtitle || "" }
            Meta { horizontalAlignment: Text.AlignHCenter; text: pane.info.detail || "" }
            Meta {
                textFormat: Text.PlainText
                horizontalAlignment: Text.AlignHCenter
                text: pane.info.rateDate ? qsTr("ECB rate of %1").arg(Qt.formatDate(pane.info.rateDate, "d MMM yyyy")) : ""
            }
        }

        // Name and details: the bottom part.
        Column {
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
            spacing: pane.px(3)
            visible: pane.kind !== "calculation" && pane.kind !== "conversion"
            Text {
                textFormat: Text.PlainText
                width: parent.width
                text: pane.p.title || ""
                elide: Text.ElideRight
                font.family: Theme.fontDisplay
                font.pixelSize: pane.px(16)
                font.weight: Font.DemiBold
                color: Theme.text
            }
            Meta {
                textFormat: Text.PlainText
                text: pane.kind === "app" ? (pane.p.usage || "")
                    : pane.kind === "window" ? (pane.info.app || pane.p.subtitle || "")
                    : pane.kind === "setting" ? (pane.p.subtitle ? qsTr("Opens %1").arg(pane.p.subtitle) : qsTr("Opens Settings"))
                    : pane.kind === "system" ? (pane.info.confirm ? qsTr("Asks first") : qsTr("Runs at once"))
                    : pane.kind === "web" ? (pane.p.subtitle ? qsTr("Opens %1 in your default browser").arg(pane.p.subtitle) : qsTr("Opens the search in your default browser"))
                    : pane.kind === "url" ? qsTr("Opens in your default browser")
                    : pane.kind === "emoji" ? (pane.p.subtitle || "") + "  ·  " + qsTr("Enter copies it")
                    : pane.kind === "clip" ? [pane.p.when || "", pane.p.subtitle || ""].filter(function (x) { return x }).join("  ·  ")
                    : (pane.p.folder || "")
            }
            Meta {
                textFormat: Text.PlainText
                visible: (pane.kind === "file" || pane.kind === "folder") && text.length > 0
                text: {
                    var parts = []
                    if (pane.type === "image" && pane.p.imageWidth > 0) parts.push(pane.p.imageWidth + " x " + pane.p.imageHeight)
                    if (pane.type === "folder") parts.push(pane.p.childCount === 1 ? qsTr("1 item") : qsTr("%1 items").arg(pane.p.childCount))
                    if (pane.p.size) parts.push(pane.p.size)
                    if (pane.p.modified && pane.type !== "image") parts.push(pane.p.modified)
                    return parts.join("  ·  ")
                }
            }
            Meta {
                textFormat: Text.PlainText
                visible: pane.kind === "url"
                // Only a URL's: hidden or not, a Text lays its text out, and
                // an emoji's target is the emoji, which sent Qt looking
                // through the fallback fonts (half a second, the first time).
                text: pane.kind === "url" ? (pane.p.target || "") : ""
            }
            Meta {
                textFormat: Text.PlainText
                visible: pane.type === "folder"
                text: pane.pocket.browsing ? qsTr("Tab or \\ goes into it") : qsTr("\\ goes into it")
            }
        }
    }
}
