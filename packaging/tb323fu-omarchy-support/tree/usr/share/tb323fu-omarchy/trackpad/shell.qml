import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

// Floating virtual trackpad for TB323FU (Omarchy 4.6.2).
// Adapted from javon27/omarchy-surface-touch (trackpad/shell.qml), using a
// stationary full-screen transparent PanelWindow with mask: Region so dragging
// and resizing map 1:1 in both landscape and portrait with zero feedback loop.
ShellRoot {
  id: root

  property real gain: 2.2
  property real scrollGain: 3.0
  property int tapMaxDurationMs: 250
  property real tapMaxMovePx: 12
  property int doubleTapWindowMs: 300
  property real doubleTapMaxDistPx: 25

  property var touchState: ({})
  property var lastTap: null

  property real panelX: 120
  property real panelY: 160
  property real panelWidth: 380
  property real panelHeight: 240
  readonly property real minPanelWidth: 240
  readonly property real minPanelHeight: 180
  readonly property real topSafe: 30
  readonly property real edgePad: 8

  property bool dragging: false
  property bool resizing: false
  property bool leftHeld: false

  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
  readonly property string rectFile: runtimeDir + "/tb323fu-trackpad.rect"

  Process {
    id: injector
    running: true
    command: ["socat", "-", "UNIX-CONNECT:/run/tb323fu-trackpad.sock"]
    stdinEnabled: true
  }

  Process {
    id: rectWriter
    command: ["sh", "-c", "printf '%d %d %d %d\\n' \"$1\" \"$2\" \"$3\" \"$4\" > \"$5.tmp\" && mv \"$5.tmp\" \"$5\"", "_", "0", "0", "0", "0", root.rectFile]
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

  function send(cmd) {
    injector.write(cmd + "\n")
  }

  function toggleHoldLeft() {
    root.leftHeld = !root.leftHeld
    root.send(root.leftHeld ? "DOWN left" : "UP left")
  }

  function releaseHeldIfNeeded() {
    if (root.leftHeld) {
      root.leftHeld = false
      root.send("UP left")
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
    writeRect()
  }

  // Skip clicks whose synthetic pointer sits over our own card to avoid implicit grab lock.
  Process {
    id: clickSafetyProc
    property string pendingClick: ""
    command: ["hyprctl", "-j", "cursorpos"]
    stdout: StdioCollector {
      onStreamFinished: {
        if (clickSafetyProc.pendingClick === "") return
        var cmd = clickSafetyProc.pendingClick
        clickSafetyProc.pendingClick = ""
        var pos
        try {
          pos = JSON.parse(text)
        } catch (e) {
          return
        }
        var overPanel = pos.x >= root.panelX && pos.x <= root.panelX + root.panelWidth &&
                        pos.y >= root.panelY && pos.y <= root.panelY + root.panelHeight
        if (!overPanel) {
          root.send(cmd)
        }
      }
    }
  }

  function sendClickSafely(cmd) {
    clickSafetyProc.pendingClick = cmd
    clickSafetyProc.running = true
  }

  Process {
    id: closeProc
    command: ["/usr/bin/tb323fu-trackpad-toggle"]
  }

  Component.onDestruction: releaseHeldIfNeeded()

  function onPointsPressed(points) {
    var next = Object.assign({}, root.touchState)
    var isFirst = points.length === 1 && Object.keys(root.touchState).length === 0
    for (var i = 0; i < points.length; i++) {
      var p = points[i]
      var entry = { startX: p.x, startY: p.y, lastX: p.x, lastY: p.y, startTime: Date.now(), dragSelect: false }
      if (isFirst && root.lastTap) {
        var dt = Date.now() - root.lastTap.time
        var dist = Math.abs(p.x - root.lastTap.x) + Math.abs(p.y - root.lastTap.y)
        if (dt <= root.doubleTapWindowMs && dist <= root.doubleTapMaxDistPx) {
          entry.dragSelect = true
          if (!root.leftHeld) root.send("DOWN left")
          root.lastTap = null
        }
      }
      next[p.pointId] = entry
    }
    root.touchState = next
  }

  function onPointsUpdated(points) {
    var ids = Object.keys(root.touchState)
    if (ids.length === 1) {
      var p = points[0]
      var st = root.touchState[p.pointId]
      if (!st) return
      var dx = p.x - st.lastX
      var dy = p.y - st.lastY
      if (dx !== 0 || dy !== 0) {
        root.send("MOVE " + Math.round(dx * root.gain) + " " + Math.round(dy * root.gain))
      }
      st.lastX = p.x
      st.lastY = p.y
      return
    }
    if (ids.length === 2 && points.length === 2) {
      var totalDx = 0, totalDy = 0, counted = 0
      for (var i = 0; i < points.length; i++) {
        var pt = points[i]
        var s = root.touchState[pt.pointId]
        if (!s) continue
        totalDx += pt.x - s.lastX
        totalDy += pt.y - s.lastY
        counted++
        s.lastX = pt.x
        s.lastY = pt.y
      }
      if (counted > 0) {
        var avgDx = totalDx / counted
        var avgDy = totalDy / counted
        if (avgDx !== 0 || avgDy !== 0) {
          root.send("SCROLL " + Math.round(avgDx * root.scrollGain) + " " + Math.round(avgDy * root.scrollGain))
        }
      }
    }
  }

  function onPointsReleased(points) {
    var ids = Object.keys(root.touchState)
    var fingerCount = ids.length
    var now = Date.now()
    var wasDragSelect = false
    for (var k = 0; k < ids.length; k++) {
      if (root.touchState[ids[k]].dragSelect) wasDragSelect = true
    }

    if (wasDragSelect) {
      if (!root.leftHeld) root.send("UP left")
    } else if (fingerCount >= 1) {
      var allQuickTaps = true
      for (var i = 0; i < ids.length; i++) {
        var st = root.touchState[ids[i]]
        var moved = Math.abs(st.lastX - st.startX) + Math.abs(st.lastY - st.startY)
        if (now - st.startTime > root.tapMaxDurationMs || moved > root.tapMaxMovePx) {
          allQuickTaps = false
          break
        }
      }
      if (allQuickTaps) {
        if (fingerCount === 1) {
          root.sendClickSafely("CLICK left")
          var tapped = root.touchState[ids[0]]
          root.lastTap = { time: now, x: tapped.lastX, y: tapped.lastY }
        } else if (fingerCount === 2) {
          root.sendClickSafely("CLICK right")
        } else if (fingerCount === 3) {
          root.sendClickSafely("CLICK middle")
        }
      } else {
        root.lastTap = null
      }
    }

    var next = Object.assign({}, root.touchState)
    for (var j = 0; j < points.length; j++) delete next[points[j].pointId]
    root.touchState = next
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

    mask: Region {
      item: (root.dragging || root.resizing) ? stage : padCard
    }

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
            text: "⠿  触控板（单指移动/Hover · 双指滚动/右键）"
            color: "#d8dee9"
            font.pixelSize: 12
          }

          MouseArea {
            id: dragArea
            anchors.top: parent.top
            anchors.bottom: parent.bottom
            anchors.left: parent.left
            anchors.right: closeBtn.left
            property real startStageX: 0
            property real startStageY: 0
            property real startPanelX: 0
            property real startPanelY: 0
            onPressed: function(mouse) {
              var pt = mapToItem(stage, mouse.x, mouse.y)
              startStageX = pt.x
              startStageY = pt.y
              startPanelX = root.panelX
              startPanelY = root.panelY
              root.dragging = true
            }
            onPositionChanged: function(mouse) {
              if (!root.dragging) return
              var pt = mapToItem(stage, mouse.x, mouse.y)
              var maxX = Math.max(root.edgePad, stage.width - root.panelWidth - root.edgePad)
              var maxY = Math.max(root.topSafe, stage.height - root.panelHeight - root.edgePad)
              root.panelX = Math.max(root.edgePad, Math.min(startPanelX + (pt.x - startStageX), maxX))
              root.panelY = Math.max(root.topSafe, Math.min(startPanelY + (pt.y - startStageY), maxY))
            }
            onReleased: {
              root.dragging = false
              root.writeRect()
            }
            onCanceled: {
              root.dragging = false
              root.writeRect()
            }
          }

          Rectangle {
            id: closeBtn
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.rightMargin: 6
            width: 30
            height: 26
            radius: 7
            color: closeArea.pressed ? "#55f87171" : "#18ffffff"

            Text {
              anchors.centerIn: parent
              text: "✕"
              color: "#f1f5f9"
              font.pixelSize: 13
            }

            MouseArea {
              id: closeArea
              anchors.fill: parent
              onClicked: {
                root.releaseHeldIfNeeded()
                closeProc.running = true
              }
            }
          }
        }

        Item {
          id: touchSurface
          anchors.top: headerBar.bottom
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: bottomBar.top
          anchors.margins: 6

          MultiPointTouchArea {
            anchors.fill: parent
            mouseEnabled: false
            minimumTouchPoints: 1
            maximumTouchPoints: 3
            onPressed: function(points) { root.onPointsPressed(points) }
            onUpdated: function(points) { root.onPointsUpdated(points) }
            onReleased: function(points) { root.onPointsReleased(points) }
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
            color: leftBtnArea.pressed ? "#4438bdf8" : "#1cffffff"
            border.width: 1
            border.color: "#22ffffff"
            Text { anchors.centerIn: parent; text: "左键"; color: "#f1f5f9"; font.pixelSize: 12 }
            MouseArea {
              id: leftBtnArea
              anchors.fill: parent
              onClicked: root.sendClickSafely("CLICK left")
            }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: 8
            color: root.leftHeld ? "#6638bdf8" : (holdBtnArea.pressed ? "#4438bdf8" : "#1cffffff")
            border.width: 1
            border.color: root.leftHeld ? "#8be9fd" : "#22ffffff"
            Text { anchors.centerIn: parent; text: "拖住"; color: "#f1f5f9"; font.pixelSize: 12; font.bold: root.leftHeld }
            MouseArea {
              id: holdBtnArea
              anchors.fill: parent
              onClicked: root.toggleHoldLeft()
            }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: 8
            color: rightBtnArea.pressed ? "#4438bdf8" : "#1cffffff"
            border.width: 1
            border.color: "#22ffffff"
            Text { anchors.centerIn: parent; text: "右键"; color: "#f1f5f9"; font.pixelSize: 12 }
            MouseArea {
              id: rightBtnArea
              anchors.fill: parent
              onClicked: root.sendClickSafely("CLICK right")
            }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: 8
            color: midBtnArea.pressed ? "#4438bdf8" : "#1cffffff"
            border.width: 1
            border.color: "#22ffffff"
            Text { anchors.centerIn: parent; text: "中键"; color: "#f1f5f9"; font.pixelSize: 12 }
            MouseArea {
              id: midBtnArea
              anchors.fill: parent
              onClicked: root.sendClickSafely("CLICK middle")
            }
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

          MouseArea {
            anchors.fill: parent
            property real startStageX: 0
            property real startStageY: 0
            property real startW: 0
            property real startH: 0
            onPressed: function(mouse) {
              var pt = mapToItem(stage, mouse.x, mouse.y)
              startStageX = pt.x
              startStageY = pt.y
              startW = root.panelWidth
              startH = root.panelHeight
              root.resizing = true
            }
            onPositionChanged: function(mouse) {
              if (!root.resizing) return
              var pt = mapToItem(stage, mouse.x, mouse.y)
              var maxW = Math.max(root.minPanelWidth, stage.width - root.panelX - root.edgePad)
              var maxH = Math.max(root.minPanelHeight, stage.height - root.panelY - root.edgePad)
              root.panelWidth = Math.max(root.minPanelWidth, Math.min(startW + (pt.x - startStageX), maxW))
              root.panelHeight = Math.max(root.minPanelHeight, Math.min(startH + (pt.y - startStageY), maxH))
            }
            onReleased: {
              root.resizing = false
              root.writeRect()
            }
            onCanceled: {
              root.resizing = false
              root.writeRect()
            }
          }
        }
      }
    }
  }
}
