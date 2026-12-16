import QtQuick

// A settings card, as Windows 11 Settings draws them: 4 px corners, Fluent's
// card fill and stroke, a Segoe Fluent Icons glyph (or an app's icon), a
// title with an optional grey description, and its controls on the right.
// At least 68 px high, 16 px in from each side.
//
// `sub`: a row inside an expander (SettingsExpander): the lighter fill, no
// frame of its own, a divider above, and its text lined up with the
// header's. A clickable card (an expander's header) takes the keyboard too.
Item {
    id: card
    property string glyph: ""
    property url icon: ""             // an app's icon, in the glyph's place
    property string title: ""
    property string description: ""
    // Something wrong with this row (a shortcut Windows won't give), under
    // the description in the caution colour.
    property string warning: ""
    property bool sub: false
    property bool clickable: false
    property bool roundTop: true
    property bool roundBottom: true
    property bool framed: !sub
    signal clicked()
    default property alias content: trailing.data

    function px(v) { return Math.round(v * Theme.appScale) }
    readonly property real textX: px(52)

    implicitHeight: Math.max(px(sub ? 48 : 68), texts.implicitHeight + px(sub ? 24 : 32), trailing.height + px(16))
    activeFocusOnTab: clickable && enabled
    Accessible.role: clickable ? Accessible.Button : Accessible.Grouping
    Accessible.name: title
    Accessible.description: warning !== "" ? (description !== "" ? description + ". " : "") + warning : description
    Accessible.onPressAction: if (clickable) clicked()
    Keys.onSpacePressed: if (clickable) clicked()
    Keys.onReturnPressed: if (clickable) clicked()
    Keys.onEnterPressed: if (clickable) clicked()

    readonly property bool _hover: area.containsMouse && (clickable || !sub)
    readonly property color fill: clickable && area.pressed ? Theme.app.controlFillActive
                                : _hover ? Theme.app.controlFillHover
                                : sub ? Theme.app.cardFillSecondary : Theme.app.cardFill

    // The fill, its corners rounded only where asked: a taller rounded
    // rectangle cut square by the clip on the other side. (Fills that overlap
    // would add up, being translucent.)
    Item {
        anchors.fill: parent
        clip: !card.roundTop || !card.roundBottom
        Rectangle {
            readonly property real r: card.px(Theme.radiusControl)
            y: card.roundTop ? 0 : -r
            width: parent.width
            height: parent.height + (card.roundTop ? 0 : r) + (card.roundBottom ? 0 : r)
            radius: r
            color: card.fill
        }
    }
    // An expander's rows are divided from the header and each other.
    Rectangle {
        visible: card.sub
        width: parent.width
        height: Math.max(1, card.px(1))
        color: Theme.app.winDivider
    }
    Rectangle {
        visible: card.framed
        anchors.fill: parent
        radius: card.px(Theme.radiusControl)
        color: "transparent"
        border.width: Math.max(1, card.px(1))
        border.color: Theme.app.cardStroke
    }

    MouseArea {
        id: area
        anchors.fill: parent
        hoverEnabled: true
        acceptedButtons: card.clickable ? Qt.LeftButton : Qt.NoButton
        onPressed: { ring.byMouse(); card.forceActiveFocus(Qt.MouseFocusReason) }
        onClicked: card.clicked()
    }

    Text {
        visible: card.glyph !== "" && card.icon.toString() === ""
        anchors.verticalCenter: parent.verticalCenter
        x: card.px(16)
        width: card.px(20)
        horizontalAlignment: Text.AlignHCenter
        text: card.glyph
        font.family: Theme.fontIcons
        font.pixelSize: card.px(20)
        color: card.enabled ? Theme.app.winText : Theme.app.textDisabled
    }
    Image {
        visible: card.icon.toString() !== ""
        anchors.verticalCenter: parent.verticalCenter
        x: card.px(16)
        width: card.px(20)
        height: width
        sourceSize: Qt.size(width, height)
        source: card.icon
        asynchronous: true
    }

    Column {
        id: texts
        anchors.verticalCenter: parent.verticalCenter
        x: card.sub || card.glyph !== "" || card.icon.toString() !== "" ? card.textX : card.px(16)
        width: Math.max(0, trailing.x - x - card.px(16))
        spacing: card.px(1)
        Text {
            width: parent.width
            text: card.title
            wrapMode: Text.Wrap
            font.family: Theme.fontSans
            font.pixelSize: card.px(14)
            color: card.enabled ? Theme.app.winText : Theme.app.textDisabled
        }
        Text {
            visible: card.description !== ""
            width: parent.width
            text: card.description
            wrapMode: Text.Wrap
            font.family: Theme.fontSans
            font.pixelSize: card.px(12)
            color: card.enabled ? Theme.app.winTextSecond : Theme.app.textDisabled
        }
        Text {
            objectName: "cardWarning"
            visible: card.warning !== ""
            width: parent.width
            text: card.warning
            wrapMode: Text.Wrap
            font.family: Theme.fontSans
            font.pixelSize: card.px(12)
            color: Theme.app.textCaution
        }
    }

    Row {
        id: trailing
        anchors.right: parent.right
        anchors.rightMargin: card.px(16)
        anchors.verticalCenter: parent.verticalCenter
        spacing: card.px(16)
    }

    FocusRing { id: ring; anchors.margins: -card.px(1); radius: Theme.radiusControl }
}
