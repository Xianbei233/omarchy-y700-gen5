import QtQuick
import Quickshell
import Quickshell.Wayland
import Quickshell.Io

// Visual-only floating virtual trackpad overlay for TB323FU (Omarchy 4.6.2).
// Dynamically matches Omarchy's live theme (colors.toml, shell.toml, active
// monospace font, and Hyprland decoration:rounding).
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

  readonly property string homeDir: Quickshell.env("HOME") || "/home/xianbei233"
  readonly property string omarchyStateDir: homeDir + "/.local/state/omarchy/current"
  readonly property string omarchyThemeDir: omarchyStateDir + "/theme"
  readonly property string runtimeDir: Quickshell.env("XDG_RUNTIME_DIR") || "/tmp"
  readonly property string rectFile: runtimeDir + "/tb323fu-trackpad.rect"

  // Live Omarchy theme state
  property string rawColorsToml: ""
  property string rawThemeShellToml: ""
  property string rawUserShellToml: ""
  property int cornerRadius: 0
  property bool isLight: false

  property color bgColor: "#282828"
  property color darkBgColor: "#1e1e1e"
  property color darkerBgColor: "#161616"
  property color lighterBgColor: "#3c3836"
  property color fgColor: "#d4be98"
  property color darkFgColor: "#7c6f64"
  property color accentColor: "#7daea3"
  property color greenColor: "#a9b665"
  property color popupBorderColor: "#7daea3"
  property color accentFgColor: "#161616"
  property real popupBgAlpha: 1.0

  readonly property int innerRadius: Math.min(Math.max(cornerRadius, 4), 8)
  readonly property color cardBg: Qt.rgba(bgColor.r, bgColor.g, bgColor.b, popupBgAlpha)
  readonly property color headerBg: darkBgColor
  readonly property color deckBg: darkerBgColor
  readonly property color outerBorderColor: leftHeld ? accentColor : popupBorderColor
  readonly property color dividerColor: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.16)
  readonly property color controlFill: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.05)
  readonly property color controlBorder: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.26)
  readonly property color deckBorder: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.14)
  readonly property color dotColor: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.10)
  readonly property color legendColor: Qt.rgba(fgColor.r, fgColor.g, fgColor.b, 0.56)
  readonly property string fontFamily: "monospace"

  function normalizeHex(val) {
    var s = String(val || "").replace(/^\s+|\s+$/g, "")
    var m = s.match(/^#([0-9A-Fa-f]{3}|[0-9A-Fa-f]{6})$/)
    if (!m) return ""
    var body = m[1]
    if (body.length === 3) {
      body = body.charAt(0) + body.charAt(0) + body.charAt(1) + body.charAt(1) + body.charAt(2) + body.charAt(2)
    }
    return "#" + body.toLowerCase()
  }

  function luminance(hex) {
    var h = normalizeHex(hex)
    if (!h) return 0.1
    function lin(c) {
      var s = c / 255.0
      return s <= 0.03928 ? s / 12.92 : Math.pow((s + 0.055) / 1.055, 2.4)
    }
    var r = parseInt(h.substr(1, 2), 16)
    var g = parseInt(h.substr(3, 2), 16)
    var b = parseInt(h.substr(5, 2), 16)
    return 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b)
  }

  function parseColorsToml(raw) {
    var parsed = {}
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i]
      var mm = line.match(/^\s*mode\s*=\s*["']?(dark|light)["']?\s*(?:#.*)?$/i)
      if (mm) {
        parsed.mode = mm[1].toLowerCase()
        continue
      }
      var km = line.match(/^\s*([A-Za-z0-9_-]+)\s*=\s*(?:"(#[0-9A-Fa-f]{3,6})"|'(#[0-9A-Fa-f]{3,6})'|(#[0-9A-Fa-f]{3,6}))(?:\s*(?:#.*)?$)/)
      if (km) {
        parsed[km[1]] = normalizeHex(km[2] || km[3] || km[4])
      }
    }
    return parsed
  }

  function parseShellToml(raw) {
    var flat = {}
    var section = ""
    var lines = String(raw || "").split("\n")
    for (var i = 0; i < lines.length; i++) {
      var line = lines[i].replace(/^\s+|\s+$/g, "")
      if (!line || line.charAt(0) === "#") continue
      var sm = line.match(/^\[([A-Za-z0-9_-]+)\]\s*(?:#.*)?$/)
      if (sm) {
        section = sm[1]
        continue
      }
      if (!section) continue
      var eq = line.indexOf("=")
      if (eq < 0) continue
      var key = line.substr(0, eq).replace(/^\s+|\s+$/g, "")
      var val = line.substr(eq + 1).replace(/\s+#.*$/, "").replace(/^\s+|\s+$/g, "").replace(/^["']|["']$/g, "")
      if (key && val) {
        flat[section + "." + key] = val
      }
    }
    return flat
  }

  function resolveShellColor(token, shellVals, colors, fallback) {
    var seen = {}
    var cur = String(token || "").replace(/^\s+|\s+$/g, "")
    while (cur && !seen[cur]) {
      seen[cur] = true
      var parts = cur.split(/\s+/)
      var first = ""
      for (var i = 0; i < parts.length; i++) {
        if (!parts[i].match(/^-?\d+(?:\.\d+)?deg$/)) {
          first = parts[i]
          break
        }
      }
      if (!first) break
      var low = first.toLowerCase()
      if (low === "foreground" || low === "text") return colors.foreground
      if (low === "accent") return colors.accent
      if (low === "urgent") return colors.red
      if (low === "muted") return colors.muted
      if (low === "background") return colors.background
      var hx = normalizeHex(first)
      if (hx) return hx
      if (shellVals[first] && shellVals[first] !== cur) {
        cur = shellVals[first]
        continue
      }
      break
    }
    return fallback
  }

  function applyTheme() {
    var c = parseColorsToml(root.rawColorsToml)
    var bg = c.background || c.color0 || "#282828"
    var darkBg = c.dark_background || c.darker_background || bg
    var darkerBg = c.darker_background || darkBg
    var lighterBg = c.lighter_background || c.selection || bg
    var fg = c.foreground || c.color7 || "#d4be98"
    var darkFg = c.dark_foreground || c.muted || "#7c6f64"
    var muted = c.muted || darkFg
    var accent = c.accent || c.blue || c.color4 || "#7daea3"
    var green = c.green || c.color2 || "#a9b665"
    var red = c.red || c.color1 || "#ea6962"
    var light = c.mode ? (c.mode === "light") : (luminance(bg) >= 0.5)

    var colors = {
      background: bg,
      foreground: fg,
      accent: accent,
      muted: muted,
      red: red
    }
    var shellTheme = parseShellToml(root.rawThemeShellToml)
    var shellUser = parseShellToml(root.rawUserShellToml)
    var merged = {}
    for (var tk in shellTheme) merged[tk] = shellTheme[tk]
    for (var uk in shellUser) merged[uk] = shellUser[uk]

    var popupBorder = resolveShellColor(merged["popups.border"], merged, colors, accent)
    var parsedAlpha = Number(merged["popups.background-alpha"])
    root.popupBgAlpha = isFinite(parsedAlpha) ? Math.max(0.0, Math.min(1.0, parsedAlpha)) : 1.0
    root.isLight = light
    root.bgColor = bg
    root.darkBgColor = darkBg
    root.darkerBgColor = darkerBg
    root.lighterBgColor = lighterBg
    root.fgColor = fg
    root.darkFgColor = darkFg
    root.accentColor = accent
    root.greenColor = green
    root.popupBorderColor = popupBorder
    root.accentFgColor = luminance(accent) > 0.36 ? darkerBg : "#ffffff"
    dotCanvas.requestPaint()
  }

  function reloadThemeFiles() {
    colorsFile.reload()
    themeShellFile.reload()
    if (!roundingQuery.running) roundingQuery.running = true
  }

  FileView {
    id: themeGenFile
    path: root.omarchyStateDir + "/theme.generation"
    watchChanges: true
    printErrors: false
    onLoaded: root.reloadThemeFiles()
    onFileChanged: reload()
  }

  FileView {
    id: colorsFile
    path: root.omarchyThemeDir + "/colors.toml"
    watchChanges: false
    printErrors: false
    onLoaded: {
      root.rawColorsToml = text()
      root.applyTheme()
    }
    onLoadFailed: {
      root.rawColorsToml = ""
      root.applyTheme()
    }
  }

  FileView {
    id: themeShellFile
    path: root.omarchyThemeDir + "/shell.toml"
    watchChanges: false
    printErrors: false
    onLoaded: {
      root.rawThemeShellToml = text()
      root.applyTheme()
    }
    onLoadFailed: {
      root.rawThemeShellToml = ""
      root.applyTheme()
    }
  }

  FileView {
    id: userShellFile
    path: root.homeDir + "/.config/omarchy/shell.toml"
    watchChanges: true
    printErrors: false
    onLoaded: {
      root.rawUserShellToml = text()
      root.applyTheme()
    }
    onLoadFailed: {
      root.rawUserShellToml = ""
      root.applyTheme()
    }
    onFileChanged: reload()
  }

  Process {
    id: roundingQuery
    command: ["hyprctl", "-j", "getoption", "decoration:rounding"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try {
          var data = JSON.parse(text)
          var n = Number(data["int"])
          if (isFinite(n) && n >= 0) root.cornerRadius = Math.round(n)
        } catch (e) {
          // Keep last known rounding
        }
      }
    }
  }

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

  Component.onCompleted: reloadThemeFiles()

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
        color: root.cardBg
        radius: root.cornerRadius
        border.width: 2
        border.color: root.outerBorderColor

        // Header drag strip: bottom sits at padCard.y + 36 (matches classify_pad_hit)
        Rectangle {
          id: headerBar
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.topMargin: 2
          anchors.leftMargin: 2
          anchors.rightMargin: 2
          height: 34
          color: root.headerBg
          radius: Math.max(0, root.cornerRadius - 2)

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: Math.max(1, root.cornerRadius)
            color: root.headerBg
          }

          Rectangle {
            anchors.left: parent.left
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            height: 1
            color: root.dividerColor
          }

          Row {
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: parent.left
            anchors.leftMargin: 10
            spacing: 8

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: "󰟸"
              color: root.accentColor
              font.family: root.fontFamily
              font.pixelSize: 15
            }

            Text {
              anchors.verticalCenter: parent.verticalCenter
              text: "触控板"
              color: root.fgColor
              font.family: root.fontFamily
              font.pixelSize: 12
              font.bold: true
            }

            Rectangle {
              anchors.verticalCenter: parent.verticalCenter
              radius: root.innerRadius
              color: root.leftHeld ? root.accentColor : Qt.rgba(root.fgColor.r, root.fgColor.g, root.fgColor.b, 0.08)
              border.width: 1
              border.color: root.leftHeld ? root.accentColor : Qt.rgba(root.fgColor.r, root.fgColor.g, root.fgColor.b, 0.16)
              height: 20
              width: statusRow.implicitWidth + 12

              Row {
                id: statusRow
                anchors.centerIn: parent
                spacing: 5

                Rectangle {
                  anchors.verticalCenter: parent.verticalCenter
                  width: 6
                  height: 6
                  radius: 3
                  color: root.leftHeld ? root.accentFgColor : root.greenColor
                }

                Text {
                  anchors.verticalCenter: parent.verticalCenter
                  text: root.leftHeld ? "拖选中" : "死区"
                  color: root.leftHeld ? root.accentFgColor : root.darkFgColor
                  font.family: root.fontFamily
                  font.pixelSize: 10
                  font.bold: root.leftHeld
                }
              }
            }
          }

          // Close button aligned within right 42px hitbox of padCard
          Rectangle {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            anchors.rightMargin: 4
            width: 34
            height: 26
            radius: root.innerRadius
            color: root.controlFill
            border.width: 1
            border.color: root.controlBorder

            Text {
              anchors.centerIn: parent
              text: "󰅖"
              color: root.fgColor
              font.family: root.fontFamily
              font.pixelSize: 13
            }
          }
        }

        // Recessed precision touchpad deck
        Rectangle {
          id: padDeck
          anchors.top: headerBar.bottom
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.bottom: bottomBar.top
          anchors.margins: 8
          radius: root.innerRadius
          color: root.deckBg
          border.width: 1
          border.color: root.deckBorder
          clip: true

          Canvas {
            id: dotCanvas
            anchors.fill: parent
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            onPaint: {
              var ctx = getContext("2d")
              ctx.clearRect(0, 0, width, height)
              ctx.fillStyle = root.dotColor.toString()
              var step = 18
              var startX = Math.floor((width % step) / 2) + step / 2
              var startY = Math.floor((height % step) / 2) + step / 2
              for (var y = startY; y < height - 4; y += step) {
                for (var x = startX; x < width - 4; x += step) {
                  ctx.beginPath()
                  ctx.arc(x, y, 1.15, 0, Math.PI * 2, false)
                  ctx.fill()
                }
              }
            }
          }

          Text {
            anchors.centerIn: parent
            text: "单指移动 / Hover · 轻点左键 · 双击拖选\n双指滚动 / 轻点右键 · 三指轻点中键"
            color: root.legendColor
            font.family: root.fontFamily
            font.pixelSize: 11
            lineHeight: 1.35
            horizontalAlignment: Text.AlignHCenter
          }
        }

        // Bottom 4 tactile buttons (hitbox matches classify_pad_hit exactly)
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
            radius: root.innerRadius
            color: root.controlFill
            border.width: 1
            border.color: root.controlBorder
            Text {
              anchors.centerIn: parent
              text: "左键"
              color: root.fgColor
              font.family: root.fontFamily
              font.pixelSize: 12
              font.weight: Font.Medium
            }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: root.innerRadius
            color: root.leftHeld ? root.accentColor : root.controlFill
            border.width: 1
            border.color: root.leftHeld ? root.accentColor : root.controlBorder
            Text {
              anchors.centerIn: parent
              text: root.leftHeld ? "● 拖住" : "拖住"
              color: root.leftHeld ? root.accentFgColor : root.fgColor
              font.family: root.fontFamily
              font.pixelSize: 12
              font.bold: root.leftHeld
            }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: root.innerRadius
            color: root.controlFill
            border.width: 1
            border.color: root.controlBorder
            Text {
              anchors.centerIn: parent
              text: "右键"
              color: root.fgColor
              font.family: root.fontFamily
              font.pixelSize: 12
              font.weight: Font.Medium
            }
          }

          Rectangle {
            width: Math.floor((bottomBar.width - 18) / 4)
            height: 36
            radius: root.innerRadius
            color: root.controlFill
            border.width: 1
            border.color: root.controlBorder
            Text {
              anchors.centerIn: parent
              text: "中键"
              color: root.fgColor
              font.family: root.fontFamily
              font.pixelSize: 12
              font.weight: Font.Medium
            }
          }
        }

        // Bottom-right resize grip (36x36 hitbox matches classify_pad_hit)
        Rectangle {
          id: resizeGrip
          width: 36
          height: 36
          anchors.right: parent.right
          anchors.bottom: parent.bottom
          anchors.rightMargin: 8
          anchors.bottomMargin: 8
          radius: root.innerRadius
          color: root.controlFill
          border.width: 1
          border.color: root.controlBorder

          Text {
            anchors.centerIn: parent
            text: "󰩨"
            color: root.darkFgColor
            font.family: root.fontFamily
            font.pixelSize: 16
          }
        }
      }
    }
  }
}
