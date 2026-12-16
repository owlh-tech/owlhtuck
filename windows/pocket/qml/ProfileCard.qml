import QtQuick

// "This PC": the account picture, the name, the machine, and a quiet list of
// live stats (refreshed every few seconds while Pocket is open). The power
// button in the corner opens Lock, Sleep, Restart, Shut down, Sign out.
Rectangle {
    id: card
    required property var pocket
    required property var px
    signal powerMenu(real x, real y)

    readonly property var profile: pocket.profile
    readonly property var stats: pocket.stats

    color: Theme.card
    radius: px(Theme.radiusControl)
    border.width: Math.max(1, px(1))
    border.color: Theme.divider

    // The account picture, round. Drawn on a canvas: the software renderer
    // has no shader effects to mask an image with.
    Item {
        id: avatar
        x: card.px(16); y: card.px(16)
        width: card.px(52); height: width
        Rectangle {
            anchors.fill: parent
            radius: width / 2
            visible: !card.profile.picture
            gradient: Gradient {
                GradientStop { position: 0; color: card.pocket.accent }
                GradientStop { position: 1; color: Qt.darker(card.pocket.accent, 1.8) }
            }
            Text {
                textFormat: Text.PlainText
                anchors.centerIn: parent
                text: card.profile.initials || ""
                font.family: Theme.fontDisplay
                font.pixelSize: card.px(19)
                font.weight: Font.DemiBold
                color: Theme.onAccent
            }
        }
        Canvas {
            id: picture
            anchors.fill: parent
            visible: !!card.profile.picture
            property string src: card.profile.picture || ""
            onSrcChanged: if (src) loadImage(src)
            onImageLoaded: requestPaint()
            onPaint: {
                var ctx = getContext("2d")
                ctx.reset()
                if (!src || !isImageLoaded(src)) return
                ctx.beginPath()
                ctx.arc(width / 2, height / 2, width / 2, 0, 2 * Math.PI)
                ctx.closePath()
                ctx.clip()
                ctx.drawImage(src, 0, 0, width, height)
            }
        }
    }

    Column {
        anchors { left: avatar.right; leftMargin: card.px(14); right: power.left; rightMargin: card.px(6); verticalCenter: avatar.verticalCenter }
        spacing: card.px(2)
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: card.profile.name || ""
            elide: Text.ElideRight
            font.family: Theme.fontDisplay
            font.pixelSize: card.px(16)
            font.weight: Font.DemiBold
            color: Theme.text
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: card.profile.machine || ""
            elide: Text.ElideRight
            font.family: Theme.fontText
            font.pixelSize: card.px(12)
            color: Theme.textSecond
        }
        Text {
            textFormat: Text.PlainText
            width: parent.width
            text: card.profile.edition || ""
            elide: Text.ElideRight
            font.family: Theme.fontText
            font.pixelSize: card.px(11)
            color: Theme.textThird
        }
    }

    Item {
        id: power
        anchors { right: parent.right; top: parent.top; margins: card.px(8) }
        width: card.px(32); height: width
        Selection {
            anchors.fill: parent
            px: card.px
            hovered: powerMouse.containsMouse
            pressed: powerMouse.pressed
        }
        Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            text: ""
            font.family: Theme.fontIcons
            font.pixelSize: card.px(14)
            color: Theme.textSecond
        }
        MouseArea {
            id: powerMouse
            anchors.fill: parent
            hoverEnabled: true
            onClicked: {
                var p = power.mapToItem(null, power.width, power.height)
                card.powerMenu(p.x, p.y)
            }
        }
    }

    Rectangle {
        id: divider
        anchors { left: parent.left; right: parent.right; top: avatar.bottom; margins: card.px(16); topMargin: card.px(14) }
        height: Math.max(1, card.px(1))
        color: Theme.divider
    }

    component Stat: Item {
        id: stat
        property string label
        property string value
        property real share: -1        // a thin bar when 0..1
        width: parent ? parent.width : 0
        height: card.px(20)
        Text {
            textFormat: Text.PlainText
            id: statLabel
            width: card.px(64)
            anchors.verticalCenter: parent.verticalCenter
            // A longer word (a translation) is drawn smaller, then cut.
            fontSizeMode: Text.HorizontalFit
            minimumPixelSize: card.px(9)
            elide: Text.ElideRight
            text: stat.label
            font.family: Theme.fontText
            font.pixelSize: card.px(12)
            color: Theme.textThird
        }
        Text {
            textFormat: Text.PlainText
            id: statValue
            anchors { left: statLabel.right; verticalCenter: parent.verticalCenter }
            width: Math.min(implicitWidth, parent.width - statLabel.width - (stat.share >= 0 ? card.px(70) : 0))
            text: stat.value
            elide: Text.ElideRight
            font.family: Theme.fontMono
            font.pixelSize: card.px(11)
            color: Theme.textSecond
        }
        Rectangle {
            visible: stat.share >= 0
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            width: card.px(56); height: card.px(4)
            radius: height / 2
            color: Theme.divider
            Rectangle {
                width: Math.round(parent.width * Math.max(0, Math.min(1, stat.share)))
                height: parent.height
                radius: parent.radius
                color: card.pocket.accent
            }
        }
    }

    Column {
        anchors { left: parent.left; right: parent.right; top: divider.bottom; margins: card.px(16); topMargin: card.px(8) }
        Stat { label: qsTr("Uptime"); value: card.stats.uptime || "" }
        Stat { label: qsTr("Network"); value: card.stats.network || "" }
        Stat { label: qsTr("Memory"); value: card.stats.memory || ""; share: card.stats.memoryShare !== undefined ? card.stats.memoryShare : -1 }
        Stat { label: qsTr("Disk C:"); value: card.stats.disk || ""; share: card.stats.diskShare !== undefined ? card.stats.diskShare : -1 }
        Stat {
            visible: card.stats.battery !== undefined && card.stats.battery >= 0
            label: qsTr("Battery")
            value: card.stats.charging ? qsTr("%1%, charging").arg(card.stats.battery || 0) : (card.stats.battery || 0) + "%"
            share: (card.stats.battery || 0) / 100
        }
    }
}
