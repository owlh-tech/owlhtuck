import QtQuick

// A small pill after a text, for a remark on it ("Needs verification" on a
// language nobody has checked yet). In the caution colour: a remark, not an
// error.
Rectangle {
    id: tag
    property alias text: label.text
    function px(v) { return Math.round(v * Theme.appScale) }
    // What a tag saying `s` takes, for the lists that size themselves by
    // their widest row before any tag is drawn.
    function widthOf(s) { return s ? Math.ceil(metrics.advanceWidth(s)) + 2 * px(7) : 0 }

    implicitWidth: label.implicitWidth + 2 * px(7)
    implicitHeight: px(18)
    radius: height / 2
    color: Qt.rgba(Theme.app.textCaution.r, Theme.app.textCaution.g, Theme.app.textCaution.b, Theme.app.light ? 0.12 : 0.14)
    border.width: Math.max(1, px(1))
    border.color: Qt.rgba(Theme.app.textCaution.r, Theme.app.textCaution.g, Theme.app.textCaution.b, 0.45)
    Accessible.ignored: true

    FontMetrics { id: metrics; font: label.font }
    Text {
        id: label
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -tag.px(1) / 2
        font.family: Theme.fontSans
        font.pixelSize: tag.px(11)
        color: Theme.app.textCaution
    }
}
