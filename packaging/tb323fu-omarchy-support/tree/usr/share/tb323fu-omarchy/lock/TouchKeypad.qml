// SPDX-License-Identifier: MIT
// Embedded touch keyboard for Omarchy's session lock screen (ext-session-lock-v1
// hides all external OSK layers). Supports both full QWERTY ("ABC") and a large
// PIN/symbols pad ("123") so alphanumeric and numeric passwords both work.
import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

Item {
  id: root

  property bool numericMode: false
  property bool shifted: false

  signal charPressed(string ch)
  signal backspace()
  signal clearAll()
  signal submit()

  readonly property real padWidth: Math.min(parent ? Math.max(300, parent.width - 32) : 540, 540)
  readonly property int gap: 6
  readonly property int keyHeight: 46
  readonly property int numKeyHeight: 50

  width: padWidth
  implicitWidth: padWidth
  implicitHeight: numericMode ? numCol.implicitHeight : alphaCol.implicitHeight
  height: implicitHeight

  readonly property var row1: ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
  readonly property var row2: ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
  readonly property var row3: ["z", "x", "c", "v", "b", "n", "m"]
  readonly property var numDigits: ["1", "2", "3", "4", "5", "6", "7", "8", "9"]
  readonly property var symRow: ["!", "@", "#", "$", "%", "^", "&", "*", "-", "_", ".", "?"]

  component PadKey: BorderSurface {
    id: keyItem
    property string label: ""
    property bool accent: false
    property bool toggled: false
    signal triggered()
    signal held()

    radius: Math.min(Style.cornerRadius, 10)
    color: keyArea.pressed
      ? Commons.Color.lock.borderActive
      : (accent
        ? Style.selectedFillFor(Commons.Color.lock.text, Commons.Color.lock.borderActive)
        : (toggled
          ? Style.hoverFillFor(Commons.Color.lock.text, Commons.Color.lock.borderActive)
          : Commons.Color.lock.background))
    borderSpec: Border.controlSpec(
      (keyArea.pressed || accent || toggled) ? "selected" : "normal",
      Commons.Color.lock.text,
      Commons.Color.lock.borderActive
    )

    Text {
      anchors.centerIn: parent
      textFormat: Text.PlainText
      text: keyItem.label
      color: keyArea.pressed ? Commons.Color.background : Commons.Color.lock.text
      font.family: Style.font.family
      font.pixelSize: Math.max(15, Math.round(Style.font.heading * 1.05))
      font.bold: keyItem.accent || keyItem.toggled
    }

    MouseArea {
      id: keyArea
      anchors.fill: parent
      preventStealing: true
      pressAndHoldInterval: 500
      cursorShape: Qt.PointingHandCursor
      onClicked: keyItem.triggered()
      onPressAndHold: keyItem.held()
    }
  }

  Column {
    id: alphaCol
    visible: !root.numericMode
    width: root.width
    spacing: root.gap

    Row {
      width: parent.width
      spacing: root.gap
      Repeater {
        model: root.row1
        delegate: PadKey {
          required property var modelData
          readonly property string ch: root.shifted ? String(modelData).toUpperCase() : String(modelData)
          width: (alphaCol.width - root.gap * (root.row1.length - 1)) / root.row1.length
          height: root.keyHeight
          label: ch
          onTriggered: {
            root.charPressed(ch)
            if (root.shifted) root.shifted = false
          }
        }
      }
    }

    Row {
      anchors.horizontalCenter: parent.horizontalCenter
      readonly property real keyW: (alphaCol.width - root.gap * (root.row1.length - 1)) / root.row1.length
      spacing: root.gap
      Repeater {
        model: root.row2
        delegate: PadKey {
          required property var modelData
          readonly property string ch: root.shifted ? String(modelData).toUpperCase() : String(modelData)
          width: parent.keyW
          height: root.keyHeight
          label: ch
          onTriggered: {
            root.charPressed(ch)
            if (root.shifted) root.shifted = false
          }
        }
      }
    }

    Row {
      width: parent.width
      spacing: root.gap
      readonly property real stdW: (alphaCol.width - root.gap * (root.row1.length - 1)) / root.row1.length
      readonly property real sideW: (alphaCol.width - stdW * root.row3.length - root.gap * (root.row3.length + 1)) / 2

      PadKey {
        width: parent.sideW
        height: root.keyHeight
        label: root.shifted ? "⇧" : "⇪"
        toggled: root.shifted
        onTriggered: root.shifted = !root.shifted
      }

      Repeater {
        model: root.row3
        delegate: PadKey {
          required property var modelData
          readonly property string ch: root.shifted ? String(modelData).toUpperCase() : String(modelData)
          width: parent.stdW
          height: root.keyHeight
          label: ch
          onTriggered: {
            root.charPressed(ch)
            if (root.shifted) root.shifted = false
          }
        }
      }

      PadKey {
        width: parent.sideW
        height: root.keyHeight
        label: "⌫"
        onTriggered: root.backspace()
        onHeld: root.clearAll()
      }
    }

    Row {
      width: parent.width
      spacing: root.gap
      readonly property real sideW: Math.round(alphaCol.width * 0.2)

      PadKey {
        width: parent.sideW
        height: root.keyHeight
        label: "123"
        onTriggered: root.numericMode = true
      }

      PadKey {
        width: alphaCol.width - parent.sideW * 2 - root.gap * 2
        height: root.keyHeight
        label: "Space"
        onTriggered: root.charPressed(" ")
      }

      PadKey {
        width: parent.sideW
        height: root.keyHeight
        label: "↵"
        accent: true
        onTriggered: root.submit()
      }
    }
  }

  Column {
    id: numCol
    visible: root.numericMode
    width: root.width
    spacing: root.gap

    Row {
      width: parent.width
      spacing: root.gap
      Repeater {
        model: root.symRow
        delegate: PadKey {
          required property var modelData
          width: (numCol.width - root.gap * (root.symRow.length - 1)) / root.symRow.length
          height: 38
          label: String(modelData)
          onTriggered: root.charPressed(String(modelData))
        }
      }
    }

    Grid {
      anchors.horizontalCenter: parent.horizontalCenter
      columns: 3
      columnSpacing: root.gap
      rowSpacing: root.gap
      readonly property real cellW: Math.min(130, (numCol.width - root.gap * 2) / 3)

      Repeater {
        model: root.numDigits
        delegate: PadKey {
          required property var modelData
          width: parent.cellW
          height: root.numKeyHeight
          label: String(modelData)
          onTriggered: root.charPressed(String(modelData))
        }
      }

      PadKey {
        width: parent.cellW
        height: root.numKeyHeight
        label: "ABC"
        onTriggered: root.numericMode = false
      }

      PadKey {
        width: parent.cellW
        height: root.numKeyHeight
        label: "0"
        onTriggered: root.charPressed("0")
      }

      PadKey {
        width: parent.cellW
        height: root.numKeyHeight
        label: "⌫"
        onTriggered: root.backspace()
        onHeld: root.clearAll()
      }
    }

    PadKey {
      anchors.horizontalCenter: parent.horizontalCenter
      width: Math.min(numCol.width, Math.min(130, (numCol.width - root.gap * 2) / 3) * 3 + root.gap * 2)
      height: root.keyHeight
      label: "Unlock ↵"
      accent: true
      onTriggered: root.submit()
    }
  }
}
