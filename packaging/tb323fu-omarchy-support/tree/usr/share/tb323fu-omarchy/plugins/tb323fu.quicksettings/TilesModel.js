// SPDX-License-Identifier: MIT
// Adapted from omamobile/omamobile (omamobile.quicksettings/TilesModel.js) for TB323FU.
//
// The layout is per user, in ~/.config/tb323fu/quicksettings.json:
//   { "version": 1, "tiles": ["wifi", "bluetooth", ...] }
// Unknown ids (a tile a later version dropped) and duplicates are skipped;
// a missing or unreadable file means the default layout.

var VERSION = 1

// Every tile the sheet knows, in the order the "available" list shows them.
var CATALOG = [
  { id: "wifi", label: "Wi-Fi" },
  { id: "bluetooth", label: "Bluetooth" },
  { id: "rotation-lock", label: "Rotation lock" },
  { id: "trackpad", label: "Trackpad" },
  { id: "keyboard", label: "Keyboard" },
  { id: "dnd", label: "Do not disturb" },
  { id: "torch", label: "Torch" },
  { id: "bypass-charge", label: "Bypass" },
  { id: "refresh-rate", label: "Refresh" },
  { id: "dark-theme", label: "Dark theme" },
  { id: "night-light", label: "Night light" },
  { id: "stay-awake", label: "Stay awake" },
  { id: "battery-saver", label: "Battery saver" },
  { id: "screenshot", label: "Screenshot" },
  { id: "clipboard", label: "Clipboard" },
  { id: "sleep", label: "Sleep" },
  { id: "lock", label: "Lock" },
  { id: "airplane", label: "Airplane mode" },
  { id: "hotspot", label: "Hotspot" },
  { id: "mic", label: "Microphone" },
  { id: "camera", label: "Camera" }
]

// 16 live tiles = 2 clean pages of 8; first 4 form the collapsed quick row.
var DEFAULT_LAYOUT = [
  "wifi", "bluetooth", "rotation-lock", "trackpad",
  "keyboard", "dnd", "torch", "bypass-charge",
  "refresh-rate", "dark-theme", "lock", "stay-awake",
  "battery-saver", "screenshot", "clipboard", "sleep"
]

var QUICK_COUNT = 4
var PAGE_SIZE = 8

function known(id) {
  for (var i = 0; i < CATALOG.length; i++)
    if (CATALOG[i].id === id) return true
  return false
}

function label(id) {
  for (var i = 0; i < CATALOG.length; i++)
    if (CATALOG[i].id === id) return CATALOG[i].label
  return String(id)
}

function defaults() {
  return DEFAULT_LAYOUT.slice()
}

function sanitize(layout) {
  if (!Array.isArray(layout)) return defaults()
  var seen = {}
  var out = []
  for (var i = 0; i < layout.length; i++) {
    var id = layout[i]
    if (typeof id !== "string" || !known(id) || seen[id]) continue
    seen[id] = true
    out.push(id)
  }
  return out
}

function parseConfig(text) {
  var data = null
  try { data = JSON.parse(String(text || "")) } catch (error) { return defaults() }
  if (!data || typeof data !== "object" || !Array.isArray(data.tiles)) return defaults()
  return sanitize(data.tiles)
}

function parseList(text) {
  var value = String(text === undefined || text === null ? "" : text).trim()
  if (value.charAt(0) === "[") {
    var list = null
    try { list = JSON.parse(value) } catch (error) { return null }
    return Array.isArray(list) ? sanitize(list) : null
  }
  if (value === "" || !/^[a-z, -]*$/.test(value)) return null
  return sanitize(value.split(/[\s,]+/).filter(function(id) { return id.length > 0 }))
}

function serialize(layout) {
  return JSON.stringify({ version: VERSION, tiles: sanitize(layout) }, null, 2) + "\n"
}

function available(layout) {
  var shown = {}
  var list = sanitize(layout)
  for (var i = 0; i < list.length; i++) shown[list[i]] = true
  var out = []
  for (var j = 0; j < CATALOG.length; j++)
    if (!shown[CATALOG[j].id]) out.push(CATALOG[j].id)
  return out
}

function indexOf(layout, id) {
  for (var i = 0; i < layout.length; i++)
    if (layout[i] === id) return i
  return -1
}

function move(layout, from, to) {
  var list = sanitize(layout)
  if (from < 0 || from >= list.length) return list
  var target = Math.max(0, Math.min(list.length - 1, to))
  var item = list.splice(from, 1)[0]
  list.splice(target, 0, item)
  return list
}

function add(layout, id, at) {
  var list = sanitize(layout)
  if (!known(id) || indexOf(list, id) >= 0) return list
  var index = (typeof at === "number" && at >= 0 && at <= list.length) ? at : list.length
  list.splice(index, 0, id)
  return list
}

function remove(layout, id) {
  return sanitize(layout).filter(function(item) { return item !== id })
}

function sameLayout(a, b) {
  if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length) return false
  for (var i = 0; i < a.length; i++)
    if (a[i] !== b[i]) return false
  return true
}

function isDefault(layout) {
  return sameLayout(sanitize(layout), DEFAULT_LAYOUT)
}

function quickRow(layout, count) {
  return sanitize(layout).slice(0, typeof count === "number" ? count : QUICK_COUNT)
}

function pages(layout, size) {
  var per = Math.max(1, size || PAGE_SIZE)
  var list = sanitize(layout)
  var out = []
  for (var i = 0; i < list.length; i += per) out.push(list.slice(i, i + per))
  if (out.length === 0) out.push([])
  return out
}

function parseProbe(text) {
  var out = {}
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i]
    var eq = line.indexOf("=")
    if (eq <= 0) continue
    var key = line.slice(0, eq).trim()
    if (!/^[a-z_]+$/.test(key)) continue
    out[key] = line.slice(eq + 1).trim()
  }
  return out
}

function powerStatus(profile) {
  if (profile === "power-saver") return "On"
  if (profile === "performance") return "Off · performance"
  if (profile === "balanced") return "Off"
  return "No power profiles"
}

function themeName(name) {
  return String(name || "").split("-").filter(function(part) { return part.length > 0 })
    .map(function(part) { return part.charAt(0).toUpperCase() + part.slice(1) }).join(" ")
}

if (typeof module !== "undefined") {
  module.exports = {
    VERSION: VERSION,
    CATALOG: CATALOG,
    DEFAULT_LAYOUT: DEFAULT_LAYOUT,
    QUICK_COUNT: QUICK_COUNT,
    PAGE_SIZE: PAGE_SIZE,
    known: known,
    label: label,
    defaults: defaults,
    sanitize: sanitize,
    parseConfig: parseConfig,
    parseList: parseList,
    serialize: serialize,
    available: available,
    indexOf: indexOf,
    move: move,
    add: add,
    remove: remove,
    sameLayout: sameLayout,
    isDefault: isDefault,
    quickRow: quickRow,
    pages: pages,
    parseProbe: parseProbe,
    powerStatus: powerStatus,
    themeName: themeName
  }
}
