import QtQuick
import qs.Commons
import qs.Commons as Commons
import qs.Ui

BarWidget {
  id: root
  moduleName: "tb323fu.tablet-controls"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  property bool popupOpen: false
  property bool androidArmed: false
  property bool bypassActive: false
  property bool dt2wActive: false
  property bool torchActive: false
  property string perfProfile: "balanced"

  function close() {
    popupOpen = false
    androidArmed = false
  }

  function execCmd(cmd) {
    if (root.bar) {
      root.bar.run(cmd)
    }
  }

  Translations {
    id: strings
    directory: Qt.resolvedUrl("i18n")
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: "󰓶"
    centerFigures: false
    active: root.androidArmed
    tooltipText: strings.t("tooltip")
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.execCmd("/usr/bin/tb323fu-osk-toggle")
      } else {
        root.popupOpen = !root.popupOpen
        if (!root.popupOpen) root.androidArmed = false
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(320))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)

      Text {
        textFormat: Text.PlainText
        text: strings.t("title")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }

      Grid {
        width: parent.width
        columns: 2
        columnSpacing: Style.space(6)
        rowSpacing: Style.space(6)

        Repeater {
          model: [
            { glyph: "󰌓", label: strings.t("osk"), cmd: "/usr/bin/tb323fu-osk-toggle" },
            { glyph: "󰑵", label: strings.t("rotate"), cmd: "/usr/bin/tb323fu-autorotate-toggle" },
            { glyph: "󰑐", label: strings.t("refresh"), cmd: "/usr/bin/tb323fu-refresh-cycle" },
            { glyph: "󰉄", label: root.torchActive ? strings.t("torch_off") : strings.t("torch_on"), toggle: "torch" },
            { glyph: "󰂄", label: root.bypassActive ? strings.t("bypass_off") : strings.t("bypass_on"), toggle: "bypass" },
            { glyph: "󰝁", label: root.dt2wActive ? strings.t("dt2w_off") : strings.t("dt2w_on"), toggle: "dt2w" }
          ]

          delegate: BorderSurface {
            required property var modelData
            width: Math.floor((column.width - Style.space(6)) / 2)
            height: Style.space(38)
            radius: Style.spacing.labelGap
            color: tileArea.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
            borderSpec: Border.controlSpec(
              tileArea.containsMouse ? "hover" : "normal",
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Row {
              anchors.centerIn: parent
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: modelData.glyph
                color: Commons.Color.popups.text
                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                font.pixelSize: Style.font.body
              }

              Text {
                textFormat: Text.PlainText
                text: modelData.label
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
              }
            }

            MouseArea {
              id: tileArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                if (modelData.toggle === "torch") {
                  root.torchActive = !root.torchActive
                  root.execCmd("tb323fu-ctl torch " + (root.torchActive ? "on" : "off"))
                } else if (modelData.toggle === "bypass") {
                  root.bypassActive = !root.bypassActive
                  root.execCmd("tb323fu-ctl bypass " + (root.bypassActive ? "on" : "off"))
                } else if (modelData.toggle === "dt2w") {
                  root.dt2wActive = !root.dt2wActive
                  root.execCmd("tb323fu-ctl touch tap-to-wake " + (root.dt2wActive ? "on" : "off"))
                } else if (modelData.cmd) {
                  root.execCmd(modelData.cmd)
                }
              }
            }
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        text: "󰓅 " + strings.t("perf")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Row {
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: [
            { id: "power-saver", label: strings.t("perf_saver") },
            { id: "balanced", label: strings.t("perf_balanced") },
            { id: "performance", label: strings.t("perf_max") }
          ]

          delegate: BorderSurface {
            required property var modelData
            readonly property bool selected: root.perfProfile === modelData.id
            width: Math.floor((column.width - Style.space(12)) / 3)
            height: Style.space(34)
            radius: Style.spacing.labelGap
            color: selected
              ? Commons.Color.accent
              : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
            borderSpec: Border.controlSpec(
              selected ? "focus" : "normal",
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: modelData.label
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: selected
            }

            MouseArea {
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.perfProfile = modelData.id
                root.execCmd("tb323fu-ctl gpu profile " + modelData.id)
              }
            }
          }
        }
      }

      BorderSurface {
        width: parent.width
        height: Style.space(38)
        radius: Style.spacing.labelGap
        color: root.androidArmed
          ? Commons.Color.urgent
          : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
        borderSpec: Border.controlSpec(
          root.androidArmed ? "focus" : "normal",
          Commons.Color.popups.text,
          Commons.Color.accent
        )

        Row {
          anchors.centerIn: parent
          spacing: Style.space(6)

          Text {
            textFormat: Text.PlainText
            text: "󰀲"
            color: Commons.Color.popups.text
            font.family: root.bar ? root.bar.fontFamily : Style.font.family
            font.pixelSize: Style.font.body
          }

          Text {
            textFormat: Text.PlainText
            text: root.androidArmed ? strings.t("android_confirm") : strings.t("android")
            color: Commons.Color.popups.text
            font.family: Style.font.family
            font.pixelSize: Style.font.body
            font.bold: root.androidArmed
          }
        }

        MouseArea {
          anchors.fill: parent
          hoverEnabled: true
          cursorShape: Qt.PointingHandCursor
          onClicked: {
            if (!root.androidArmed) {
              root.androidArmed = true
            } else {
              root.androidArmed = false
              root.popupOpen = false
              root.execCmd("/usr/bin/tb323fu-switch-to-android")
            }
          }
        }
      }
    }
  }
}
