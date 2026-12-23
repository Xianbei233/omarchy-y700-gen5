import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

// Visual-only floating virtual trackpad overlay for TB323FU (Omarchy 4.6.2).
// All touches inside padCard are consumed in kernel-level evdev dead-zone mode
// by tb323fu-trackpad-injector (EVIOCGRAB + tb323fu-touch-passthrough), so
// Hyprland NEVER receives touch-down inside the trackpad and never resets/warps
// the cursor across multi-stroke relay movement or button taps.
ShellRoot {
  id: root

  property real panelX: 120
  property real panelY: 160
  property real panelWidth: 380
  property real panelHeight: 240
  readonly property real minPanelWidth: 240
  readonly property real minPanelHeight: 180
  readonly property real topSafe: 30
  readonly property real edgePad: 8

  property int currentTransform: 1
  property bool leftHeld: false
  property bool injectorReady: false

  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
  readonly property string rectFile: runtimeDir + "/tb323fu-trackpad.rect"

  Process {
    id: injector
    running: true
    command: ["socat", "-", "UNIX-CONNECT:/run/tb323fu-trackpad.sock"]
    stdinEnabled: true
    stdout: SplitParser {
      onRead: function(line) {
        root.handleDaemonMessage(String(line || "").trim())
      }
    }
    onStarted: {
      root.injectorReady = true
      root.syncDeadzone()
    }
    onExited: {
      root.injectorReady = false
    }
  }

  Process {
    id: monitorQuery
    command: ["hyprctl", "-j", "monitors"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var mons = JSON.parse(text)
          if (Array.isArray(mons) && mons.length > 0) {
            var chosen = mons[0]
            for (var i = 0; i < mons.length; i++) {
              if (mons[i].focused) { chosen = mons[i]; break }
            }
            root.currentTransform = Number(chosen.transform) || 0
          }
        } catch (e) {
          // Keep last known transform
        }
        root.sendDeadzoneCmd()
      }
    }
  }

  Process {
    id: rectWriter
    command: ["sh", "-c", "true"]
  }

  Process {
    id: closeProc
    command: ["/usr/bin/tb323fu-trackpad-toggle"]
  }

  function writeRect() {
    if (rectWriter.running) return
    rectWriter.command = [
      "sh", "-c",
      "printf '%d %d %d %d\\n' \"$1\" \"$2\" \"$3\" \"$4\" > \"$5.tmp\" && mv \"$5.tmp\" \"$5\"",
      "_",
      String(Math.round(root.panelX)),
      String(Math.round(root.panelY)),
      String(Math.round(root.panelWidth)),
      String(Math.round(root.panelHeight)),
      root.rectFile
    ]
    rectWriter.running = true
  }

  function sendDeadzoneCmd() {
    if (!root.injectorReady || !(stage.width > 0) || !(stage.height > 0)) return
    var line = "DEADZONE " +
      Math.round(root.panelX) + " " +
      Math.round(root.panelY) + " " +
      Math.round(root.panelWidth) + " " +
      Math.round(root.panelHeight) + " " +
      Math.round(stage.width) + " " +
      Math.round(stage.height) + " " +
      root.currentTransform + "\n"
    injector.write(line)
  }

  function syncDeadzone() {
    writeRect()
    if (!monitorQuery.running) {
      monitorQuery.running = true
    } else {
      sendDeadzoneCmd()
    }
  }

  function clampGeometry(stageW, stageH) {
    if (!(stageW > 0) || !(stageH > 0)) return
    var maxW = Math.max(root.minPanelWidth, stageW - root.edgePad * 2)
    var maxH = Math.max(root.minPanelHeight, stageH - root.topSafe - root.edgePad)
    root.panelWidth = Math.max(root.minPanelWidth, Math.min(root.panelWidth, maxW))
    root.panelHeight = Math.max(root.minPanelHeight, Math.min(root.panelHeight, maxH))
    var maxX = Math.max(root.edgePad, stageW - root.panelWidth - root.edgePad)
    var maxY = Math.max(root.topSafe, stageH - root.panelHeight - root.edgePad)
    root.panelX = Math.max(root.edgePad, Math.min(root.panelX, maxX))
    root.panelY = Math.max(root.topSafe, Math.min(root.panelY, maxY))
    syncDeadzone()
  }

  function handleDaemonMessage(line) {
    if (!line) return
    var parts = line.split(/\s+/)
    if (parts[0] === "GEOM" && parts.length === 5) {
      root.panelX = Number(parts[1])
      root.panelY = Number(parts[2])
      root.panelWidth = Number(parts[3])
      root.panelHeight = Number(parts[4])
      writeRect()
    } else if (parts[0] === "HOLD" && parts.length === 2) {
      root.leftHeld = parts[1] === "1"
    } else if (parts[0] === "CLOSE") {
      if (!closeProc.running) closeProc.running = true
    }
  }

  PanelWindow {
    id: panel
    color: "transparent"
    exclusionMode: ExclusionMode.Ignore
    WlrLayershell.namespace: "tb323fu-trackpad"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None

    anchors {
      top: true
      bottom: true
      left: true
      right: true
    }

    // Visual-only overlay: all touch input is routed via evdev dead-zone.
    mask: Region {}

    Item {
      id: stage
      anchors.fill: parent
      onWidthChanged: root.clampGeometry(width, height)
      onHeightChanged: root.clampGeometry(width, height)
      Component.onCompleted: root.clampGeometry(width, height)

      Rectangle {
        id: padCard
        x: root.panelX
        y: root.panelY
        width: root.panelWidth
        height: root.panelHeight
        color: "#ea14181a"
        radius: 14
        border.width: 1
        border.color: root.leftHeld ? "#8be9fd" : "#44ffffff"

        Rectangle {
          id: headerBar
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: parent.right
          height: 36
          radius: 14
          color: "#22292d"

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 14
            color: "#22292d"
          }

          Text {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 12
            text: "⠿  触控板（死区隔离 · 接力移动不跳指针）"
            color: "#d8dee9"
            font.pixelSize: 12
          }

          Rectangle {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.rightMargin: 6
            width: 30
            height: 26
            radius: 7
            color: "#18ffffff"

            Text {
              anchors.centerIn: parent
              text: "✕"
              color: "#f1f5f9"
              font.pixelSize: 13
            }
          }
        }

        Item {
          anchors.top: headerBar.bottom
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: bottomBar.top
          anchors.margins: 8

          Text {
            anchors.centerIn: parent
            text: "单指移动 / Hover · 轻点左键 · 双击按住拖选\n双指滚动 / 轻点右键 · 三指轻点中键"
            color: "#55cbd5e1"
            font.pixelSize: 11
            horizontalAlignment: Text.AlignHCenter
          }
        }

        Row {
          id: bottomBar
          anchors.left: parent.left
          anchors.bottom: parent.bottom
          anchors.right: resizeGrip.left
          anchors.leftMargin: 8
          anchors.bottomMargin: 8
          anchors.rightMargin: 4
          height: 36
          spacing: 6

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: 8
            color: "#1cffffff"
            border.width: 1
            border.color: "#22ffffff"
            Text { anchors.centerIn: parent; text: "左键"; color: "#f1f5f9"; font.pixelSize: 12 }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: 8
            color: root.leftHeld ? "#6638bdf8" : "#1cffffff"
            border.width: 1
            border.color: root.leftHeld ? "#8be9fd" : "#22ffffff"
            Text { anchors.centerIn: parent; text: "拖住"; color: "#f1f5f9"; font.pixelSize: 12; font.bold: root.leftHeld }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: 8
            color: "#1cffffff"
            border.width: 1
            border.color: "#22ffffff"
            Text { anchors.centerIn: parent; text: "右键"; color: "#f1f5f9"; font.pixelSize: 12 }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: 8
            color: "#1cffffff"
            border.width: 1
            border.color: "#22ffffff"
            Text { anchors.centerIn: parent; text: "中键"; color: "#f1f5f9"; font.pixelSize: 12 }
          }
        }

        Rectangle {
          id: resizeGrip
          width: 36
          height: 36
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.rightMargin: 8
          anchors.bottomMargin: 8
          radius: 8
          color: "#18ffffff"

          Text {
            anchors.centerIn: parent
            text: "⤡"
            color: "#cbd5e1"
            font.pixelSize: 16
          }
        }
      }
    }
  }
}
