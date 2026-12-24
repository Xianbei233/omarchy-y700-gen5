import QtQuick
import Quickshell.Io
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
  property bool rotateLocked: false
  property bool trackpadActive: false
  property string ledMode: "off"
  property string perfProfile: "balanced"

  readonly property var winActionIds: ["apps", "float", "fullscreen", "close"]
  readonly property var tileIds: ["osk", "trackpad", "rotate", "refresh", "torch", "bypass", "dt2w", "sleep"]
  readonly property var ledModeIds: ["off", "charge", "solid", "breathe", "rainbow"]
  readonly property var perfIds: ["power-saver", "balanced", "performance"]

  function winActionGlyph(id) {
    if (id === "apps") return "󰀻"
    if (id === "float") return "󰖲"
    if (id === "fullscreen") return "󰊓"
    if (id === "close") return "󰅖"
    return "󰖯"
  }

  function winActionLabel(id) {
    if (id === "apps") return strings.t("win_apps")
    if (id === "float") return strings.t("win_float")
    if (id === "fullscreen") return strings.t("win_fullscreen")
    if (id === "close") return strings.t("win_close")
    return id
  }

  function triggerWinAction(id) {
    root.close()
    if (id === "apps") {
      root.execCmd("omarchy-shell omarchy.dock apps")
    } else if (id === "float") {
      root.execCmd("hyprctl dispatch 'hl.dsp.window.float({ action = \"toggle\" })'")
    } else if (id === "fullscreen") {
      root.execCmd("hyprctl dispatch 'hl.dsp.window.fullscreen({ mode = \"fullscreen\" })'")
    } else if (id === "close") {
      root.execCmd("hyprctl dispatch 'hl.dsp.window.close()'")
    }
  }

  function close() {
    popupOpen = false
    androidArmed = false
  }

  function execCmd(cmd) {
    if (root.bar) {
      root.bar.run(cmd)
    }
  }

  function refreshHardware() {
    if (!statusProc.running) {
      statusProc.running = true
    }
  }

  function applyStatusOutput(raw) {
    var text = String(raw || "")
    var padParts = text.split("___PAD___")
    if (padParts.length > 1) {
      root.trackpadActive = padParts[1].indexOf("on") !== -1
    }
    var parts = padParts[0].split("___LOCK___")
    if (parts.length > 1) {
      root.rotateLocked = parts[1].indexOf("locked") !== -1
    }
    var jsonText = parts[0].trim()
    if (!jsonText) return
    try {
      var data = JSON.parse(jsonText)
      if (data.Battery && typeof data.Battery.Bypass === "boolean") {
        root.bypassActive = data.Battery.Bypass
      }
      if (data.Torch && typeof data.Torch.On === "boolean") {
        root.torchActive = data.Torch.On
      }
      if (data.Touch && typeof data.Touch.TapToWake === "boolean") {
        root.dt2wActive = data.Touch.TapToWake
      }
      if (data.LedRing && typeof data.LedRing.Mode === "string") {
        root.ledMode = data.LedRing.Mode
      }
      if (data.Gpu && typeof data.Gpu.Profile === "string") {
        root.perfProfile = data.Gpu.Profile
      }
    } catch (e) {
      // Ignore transient parse errors if helperd is restarting
    }
  }

  function tileGlyph(id) {
    if (id === "osk") return "󰌓"
    if (id === "trackpad") return "󰟸"
    if (id === "rotate") return root.rotateLocked ? "󰑴" : "󰑵"
    if (id === "refresh") return "󰑐"
    if (id === "torch") return "󰉄"
    if (id === "bypass") return "󰂄"
    if (id === "dt2w") return "󰝁"
    if (id === "sleep") return "󰤄"
    return "󰓶"
  }

  function tileLabel(id) {
    if (id === "osk") return strings.t("osk")
    if (id === "trackpad") return strings.t("trackpad")
    if (id === "rotate") return root.rotateLocked ? strings.t("rotate_locked") : strings.t("rotate_auto")
    if (id === "refresh") return strings.t("refresh")
    if (id === "torch") return root.torchActive ? strings.t("torch_off") : strings.t("torch_on")
    if (id === "bypass") return root.bypassActive ? strings.t("bypass_off") : strings.t("bypass_on")
    if (id === "dt2w") return root.dt2wActive ? strings.t("dt2w_off") : strings.t("dt2w_on")
    if (id === "sleep") return strings.t("sleep")
    return id
  }

  function tileActive(id) {
    if (id === "trackpad") return root.trackpadActive
    if (id === "rotate") return root.rotateLocked
    if (id === "torch") return root.torchActive
    if (id === "bypass") return root.bypassActive
    if (id === "dt2w") return root.dt2wActive
    return false
  }

  function triggerTile(id) {
    if (id === "osk") {
      root.execCmd("/usr/bin/tb323fu-osk-toggle")
    } else if (id === "trackpad") {
      root.trackpadActive = !root.trackpadActive
      root.close()
      root.execCmd("/usr/bin/tb323fu-trackpad-toggle")
    } else if (id === "rotate") {
      root.rotateLocked = !root.rotateLocked
      root.execCmd("/usr/bin/tb323fu-autorotate-toggle")
    } else if (id === "refresh") {
      root.execCmd("/usr/bin/tb323fu-refresh-cycle")
    } else if (id === "torch") {
      root.torchActive = !root.torchActive
      root.execCmd("tb323fu-ctl torch " + (root.torchActive ? "on" : "off"))
    } else if (id === "bypass") {
      root.bypassActive = !root.bypassActive
      root.execCmd("tb323fu-ctl bypass " + (root.bypassActive ? "on" : "off"))
    } else if (id === "dt2w") {
      root.dt2wActive = !root.dt2wActive
      root.execCmd("tb323fu-ctl touch tap-to-wake " + (root.dt2wActive ? "on" : "off"))
    } else if (id === "sleep") {
      root.close()
      root.execCmd("/usr/bin/tb323fu-power-button")
    }
  }

  function ledLabel(id) {
    if (id === "off") return strings.t("led_off")
    if (id === "charge") return strings.t("led_charge")
    if (id === "solid") return strings.t("led_solid")
    if (id === "breathe") return strings.t("led_breathe")
    if (id === "rainbow") return strings.t("led_rainbow")
    return id
  }

  function setLedMode(id) {
    root.ledMode = id
    if (id === "off") {
      root.execCmd("tb323fu-ctl ledring charge-override off && tb323fu-ctl ledring off")
    } else if (id === "charge") {
      root.execCmd("tb323fu-ctl ledring charge-override on && tb323fu-ctl ledring charge")
    } else {
      root.execCmd("tb323fu-ctl ledring charge-override off && tb323fu-ctl ledring " + id)
    }
  }

  function perfLabel(id) {
    if (id === "power-saver") return strings.t("perf_saver")
    if (id === "balanced") return strings.t("perf_balanced")
    if (id === "performance") return strings.t("perf_max")
    return id
  }

  function setPerf(id) {
    root.perfProfile = id
    root.execCmd("tb323fu-ctl gpu profile " + id)
  }

  onPopupOpenChanged: {
    if (popupOpen) {
      refreshHardware()
    }
  }

  Process {
    id: statusProc
    command: ["sh", "-c", "tb323fu-ctl --json status 2>/dev/null; echo '___LOCK___'; [ -f \"${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/tb323fu-autorotate-locked\" ] && echo locked || echo auto; echo '___PAD___'; pgrep -f 'tb323fu-omarchy/trackpad/shell.qml' >/dev/null 2>&1 && echo on || echo off"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyStatusOutput(text)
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
    contentWidth: popup.fittedContentWidth(Style.space(340))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(8)

      Row {
        width: parent.width
        spacing: Style.space(6)

        Text {
          width: Math.max(0, parent.width - quickHeaderActions.implicitWidth - Style.space(6))
          anchors.verticalCenter: parent.verticalCenter
          textFormat: Text.PlainText
          text: strings.t("title")
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
          elide: Text.ElideRight
        }

        Row {
          id: quickHeaderActions
          spacing: Style.space(4)
          anchors.verticalCenter: parent.verticalCenter

          BorderSurface {
            width: Style.space(32)
            height: Style.space(28)
            radius: Style.spacing.labelGap
            color: switcherBtnArea.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
            borderSpec: Border.controlSpec(
              switcherBtnArea.containsMouse ? "hover" : "normal",
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: "󰕮"
              color: Commons.Color.popups.text
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            MouseArea {
              id: switcherBtnArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.close()
                root.execCmd("omarchy-shell -q shell toggle tb323fu.switcher")
              }
            }
          }

          BorderSurface {
            width: Style.space(32)
            height: Style.space(28)
            radius: Style.spacing.labelGap
            color: qsBtnArea.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
            borderSpec: Border.controlSpec(
              qsBtnArea.containsMouse ? "hover" : "normal",
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: "󰀻"
              color: Commons.Color.popups.text
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            MouseArea {
              id: qsBtnArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: {
                root.close()
                root.execCmd("omarchy-shell -q shell toggle tb323fu.quicksettings")
              }
            }
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        text: "󰖯 " + strings.t("win_actions")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Row {
        width: parent.width
        spacing: Style.space(6)

        Repeater {
          model: root.winActionIds

          delegate: BorderSurface {
            required property var modelData
            readonly property string actionId: String(modelData)
            width: Math.floor((column.width - Style.space(18)) / 4)
            height: Style.space(36)
            radius: Style.spacing.labelGap
            color: winArea.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
            borderSpec: Border.controlSpec(
              winArea.containsMouse ? "hover" : "normal",
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Row {
              anchors.centerIn: parent
              spacing: Style.space(4)

              Text {
                textFormat: Text.PlainText
                text: root.winActionGlyph(actionId)
                color: Commons.Color.popups.text
                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                font.pixelSize: Style.font.bodySmall
              }

              Text {
                textFormat: Text.PlainText
                text: root.winActionLabel(actionId)
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.bodySmall
              }
            }

            MouseArea {
              id: winArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.triggerWinAction(actionId)
            }
          }
        }
      }

      Grid {
        width: parent.width
        columns: 2
        columnSpacing: Style.space(6)
        rowSpacing: Style.space(6)

        Repeater {
          model: root.tileIds

          delegate: BorderSurface {
            required property var modelData
            readonly property string tileId: String(modelData)
            readonly property bool isSelected: root.tileActive(tileId)
            width: Math.floor((column.width - Style.space(6)) / 2)
            height: Style.space(38)
            radius: Style.spacing.labelGap
            color: isSelected
              ? Style.selectedFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : (tileArea.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent))
            borderSpec: Border.controlSpec(
              isSelected ? "selected" : (tileArea.containsMouse ? "hover" : "normal"),
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Row {
              anchors.centerIn: parent
              spacing: Style.space(6)

              Text {
                textFormat: Text.PlainText
                text: root.tileGlyph(tileId)
                color: Commons.Color.popups.text
                font.family: root.bar ? root.bar.fontFamily : Style.font.family
                font.pixelSize: Style.font.body
              }

              Text {
                textFormat: Text.PlainText
                text: root.tileLabel(tileId)
                color: Commons.Color.popups.text
                font.family: Style.font.family
                font.pixelSize: Style.font.body
                font.bold: isSelected
              }
            }

            MouseArea {
              id: tileArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.triggerTile(tileId)
            }
          }
        }
      }

      Text {
        textFormat: Text.PlainText
        text: "󰌵 " + strings.t("ledring")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.body
      }

      Row {
        width: parent.width
        spacing: Style.space(4)

        Repeater {
          model: root.ledModeIds

          delegate: BorderSurface {
            required property var modelData
            readonly property string modeId: String(modelData)
            readonly property bool selected: root.ledMode === modeId
            width: Math.floor((column.width - Style.space(16)) / 5)
            height: Style.space(32)
            radius: Style.spacing.labelGap
            color: selected
              ? Commons.Color.accent
              : (ledArea.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent))
            borderSpec: Border.controlSpec(
              selected ? "focus" : (ledArea.containsMouse ? "hover" : "normal"),
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: root.ledLabel(modeId)
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
              font.bold: selected
            }

            MouseArea {
              id: ledArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.setLedMode(modeId)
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
          model: root.perfIds

          delegate: BorderSurface {
            required property var modelData
            readonly property string perfId: String(modelData)
            readonly property bool selected: root.perfProfile === perfId
            width: Math.floor((column.width - Style.space(12)) / 3)
            height: Style.space(34)
            radius: Style.spacing.labelGap
            color: selected
              ? Commons.Color.accent
              : (perfArea.containsMouse
                ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
                : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent))
            borderSpec: Border.controlSpec(
              selected ? "focus" : (perfArea.containsMouse ? "hover" : "normal"),
              Commons.Color.popups.text,
              Commons.Color.accent
            )

            Text {
              anchors.centerIn: parent
              textFormat: Text.PlainText
              text: root.perfLabel(perfId)
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.body
              font.bold: selected
            }

            MouseArea {
              id: perfArea
              anchors.fill: parent
              hoverEnabled: true
              cursorShape: Qt.PointingHandCursor
              onClicked: root.setPerf(perfId)
            }
          }
        }
      }

      Row {
        width: parent.width
        spacing: Style.space(6)

        BorderSurface {
          width: Math.floor((column.width - Style.space(6)) / 2)
          height: Style.space(38)
          radius: Style.spacing.labelGap
          color: settingsArea.containsMouse
            ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
            : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent)
          borderSpec: Border.controlSpec(
            settingsArea.containsMouse ? "hover" : "normal",
            Commons.Color.popups.text,
            Commons.Color.accent
          )

          Row {
            anchors.centerIn: parent
            spacing: Style.space(6)

            Text {
              textFormat: Text.PlainText
              text: "󰒓"
              color: Commons.Color.popups.text
              font.family: root.bar ? root.bar.fontFamily : Style.font.family
              font.pixelSize: Style.font.body
            }

            Text {
              textFormat: Text.PlainText
              text: strings.t("settings")
              color: Commons.Color.popups.text
              font.family: Style.font.family
              font.pixelSize: Style.font.bodySmall
            }
          }

          MouseArea {
            id: settingsArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: {
              root.popupOpen = false
              root.androidArmed = false
              root.execCmd("tb323fu-settings")
            }
          }
        }

        BorderSurface {
          width: Math.floor((column.width - Style.space(6)) / 2)
          height: Style.space(38)
          radius: Style.spacing.labelGap
          color: root.androidArmed
            ? Commons.Color.urgent
            : (androidArea.containsMouse
              ? Style.hoverFillFor(Commons.Color.popups.text, Commons.Color.accent)
              : Style.normalFillFor(Commons.Color.popups.text, Commons.Color.accent))
          borderSpec: Border.controlSpec(
            root.androidArmed ? "focus" : (androidArea.containsMouse ? "hover" : "normal"),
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
              font.pixelSize: Style.font.bodySmall
              font.bold: root.androidArmed
              elide: Text.ElideRight
            }
          }

          MouseArea {
            id: androidArea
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
}
