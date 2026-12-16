pragma ComponentBehavior: Bound
import QtQuick

// Keys drawn as key caps, for the settings window's list of shortcuts:
// "Win", "Alt", "H". A "/" between them is drawn as a plain slash, for
// alternatives (H / L).
Row {
    id: caps
    objectName: "keyCaps"
    property var keys: []
    function px(v) { return Math.round(v * Theme.appScale) }

    spacing: px(4)
    Accessible.role: Accessible.StaticText
    // "Win+Alt+H or L": each alternative's keys joined by "+".
    Accessible.name: {
        var alts = keys.join(" ").split(" / ").map(function(a) { return a.replace(/ /g, "+") })
        var out = alts[0] || ""
        for (var i = 1; i < alts.length; i++) out = qsTr("%1 or %2").arg(out).arg(alts[i])
        return out
    }

    Repeater {
        model: caps.keys
        Item {
            id: cap
            required property string modelData
            readonly property bool slash: modelData === "/"
            anchors.verticalCenter: parent ? parent.verticalCenter : undefined
            width: slash ? label.implicitWidth + caps.px(4) : Math.max(caps.px(28), label.implicitWidth + caps.px(14))
            height: caps.px(26)

            Rectangle {
                visible: !cap.slash
                anchors.fill: parent
                radius: caps.px(Theme.radiusControl)
                color: Theme.app.controlFill
                border.width: Math.max(1, caps.px(1))
                border.color: Theme.app.controlStroke
            }
            Text {
                id: label
                anchors.centerIn: parent
                text: cap.modelData
                font.family: Theme.fontSans
                font.pixelSize: caps.px(12)
                color: cap.slash ? Theme.app.winTextSecond : Theme.app.winText
            }
        }
    }
}
