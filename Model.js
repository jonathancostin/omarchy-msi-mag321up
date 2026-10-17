// Pure helpers for the MSI panel: VCP table, option lists, parsing, and the
// coalescing write queue's bookkeeping. Kept free of QML so node can test it.

var VCP = {
  brightness: 0x10,
  contrast: 0x12,
  preset: 0x14,
  red: 0x16,
  green: 0x18,
  blue: 0x1a,
  input: 0x60,
  volume: 0x62,
  sharpness: 0x87,
  power: 0xd6
}

// Codes `getvcp` reads on every refresh. 0xD6 is write-only on the MAG321UP.
var READ_CODES = [VCP.brightness, VCP.contrast, VCP.preset, VCP.red, VCP.green,
                  VCP.blue, VCP.input, VCP.volume, VCP.sharpness]

var POWER_OFF = 0x05

// The MAG321UP's 0x14 doesn't follow MCCS. Each written code puts the OSD's
// Color Temperature on a different setting than its MCCS name, and reading it
// back returns a third code. Mapped on firmware 0.1 by writing each code and
// reading both the OSD (by eye) and `getvcp 14`:
//   write 0x01 -> OSD Customization, read 0x0b
//   write 0x04 -> OSD Warm,          read 0x08
//   write 0x05 -> OSD Normal,        read 0x06
//   write 0x06 -> OSD Cool,          read 0xff
//   write 0x08 -> OSD Cool,          read 0x05
//   write 0x0b -> OSD Customization, read 0x01
// 0x02 and the unlisted codes were ignored. The OSD's sRGB has no known code.
var PRESETS = [
  { value: "cool", label: "Cool", write: 0x06, reads: [0xff, 0x05] },
  { value: "normal", label: "Normal", write: 0x05, reads: [0x06] },
  { value: "warm", label: "Warm", write: 0x04, reads: [0x08] },
  { value: "custom", label: "Custom", write: 0x0b, reads: [0x01, 0x0b] }
]
var PRESET_CUSTOM = "custom"

// Preset id for a `getvcp 14` value, or "" when it matches none.
function presetFromRead(code) {
  for (var i = 0; i < PRESETS.length; i++)
    if (PRESETS[i].reads.indexOf(code) >= 0) return PRESETS[i].value
  return ""
}

function presetWrite(id) {
  for (var i = 0; i < PRESETS.length; i++)
    if (PRESETS[i].value === id) return PRESETS[i].write
  return -1
}

var INPUTS = [
  { value: 0x0f, label: "DP-1" },
  { value: 0x10, label: "DP-2" },
  { value: 0x11, label: "HDMI-1" },
  { value: 0x12, label: "HDMI-2" }
]

function clamp(v, lo, hi) {
  var n = Math.round(Number(v))
  if (!isFinite(n)) n = lo
  return Math.max(lo, Math.min(hi, n))
}

function hex(code) {
  return "0x" + ("0" + Number(code).toString(16)).slice(-2)
}

function readArgs() {
  return READ_CODES.map(function(c) { return ("0" + c.toString(16)).slice(-2) })
}

// Parses `ddcutil --brief getvcp ...` into {code: current}. The MAG321UP answers:
//   VCP 10 C 70 100              continuous: current max
//   VCP 60 SNC x12               simple non-continuous
//   VCP 14 CNC x00 x0b x00 x01   complex: mh ml sh sl (current = sh*256+sl)
function parseBrief(text) {
  var out = {}
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var f = lines[i].trim().split(/\s+/)
    if (f[0] !== "VCP" || f.length < 4) continue
    var code = parseInt(f[1], 16)
    var v = NaN
    if (f[2] === "C") v = parseInt(f[3], 10)
    else if (f[2] === "SNC") v = parseInt(f[3].replace(/^x/, ""), 16)
    else if (f[2] === "CNC" && f.length >= 7)
      v = parseInt(f[5].replace(/^x/, ""), 16) * 256 + parseInt(f[6].replace(/^x/, ""), 16)
    if (isFinite(code) && isFinite(v)) out[code] = v
  }
  return out
}

// Parses `ddcutil detect --brief` into [{bus, mfg, model}], one per display
// with an I2C bus. Blocks look like:
//   Display 1
//      I2C bus:          /dev/i2c-4
//      DRM connector:    card1-DP-1
//      Monitor:          MSI:MAG321UP OLED:
function parseDetect(text) {
  var out = []
  var blocks = String(text || "").split(/\n(?=\S)/)
  for (var i = 0; i < blocks.length; i++) {
    var bus = /I2C bus:\s*\/dev\/i2c-(\d+)/.exec(blocks[i])
    if (!bus) continue
    var mon = /Monitor:\s*([^:\n]*):([^:\n]*)/.exec(blocks[i])
    out.push({ bus: bus[1], mfg: mon ? mon[1].trim() : "", model: mon ? mon[2].trim() : "" })
  }
  return out
}

// Picks the bus to talk to: the MAG321UP first, then any MSI display, else "".
function pickBus(displays) {
  for (var i = 0; i < displays.length; i++)
    if (/MAG321UP/i.test(displays[i].model)) return displays[i].bus
  for (var j = 0; j < displays.length; j++)
    if (displays[j].mfg === "MSI") return displays[j].bus
  return ""
}

function labelFor(options, value) {
  for (var i = 0; i < options.length; i++)
    if (options[i].value === value) return options[i].label
  return typeof value === "number" ? hex(value) : "Unknown"
}

// Steps through options from the current value, stopping at either end. An
// unknown current value lands on the first option.
function step(options, value, d) {
  var i = -1
  for (var k = 0; k < options.length; k++) if (options[k].value === value) i = k
  if (i < 0) return options[0].value
  return options[Math.max(0, Math.min(options.length - 1, i + d))].value
}

// Resolves an IPC argument to an option value: a label ("warm", "hdmi-2",
// "HDMI2") or a numeric option value ("0x12", "18"). Returns null when
// nothing matches.
function resolve(options, name) {
  var key = String(name || "").toLowerCase().replace(/[^a-z0-9]/g, "")
  for (var i = 0; i < options.length; i++)
    if (options[i].label.toLowerCase().replace(/[^a-z0-9]/g, "") === key) return options[i].value
  var n = /^0x[0-9a-f]+$/i.test(String(name)) ? parseInt(name, 16) : parseInt(name, 10)
  for (var j = 0; j < options.length; j++) if (options[j].value === n) return n
  return null
}

// Coalescing queue: one pending value per code. Setting a code again replaces
// its value, so only the newest value is ever sent. Returns a new object.
function enqueue(pending, code, value) {
  var next = {}
  for (var k in pending) next[k] = pending[k]
  next[code] = value
  return next
}

// Takes the next write out of the queue: {code, value, rest} or null.
function takeNext(pending) {
  for (var k in pending) {
    var rest = {}
    for (var j in pending) if (j !== k) rest[j] = pending[j]
    return { code: Number(k), value: pending[k], rest: rest }
  }
  return null
}

if (typeof module !== "undefined") {
  module.exports = { VCP: VCP, READ_CODES: READ_CODES, POWER_OFF: POWER_OFF, PRESETS: PRESETS,
                     PRESET_CUSTOM: PRESET_CUSTOM, presetFromRead: presetFromRead, presetWrite: presetWrite,
                     INPUTS: INPUTS, clamp: clamp, hex: hex, readArgs: readArgs,
                     parseBrief: parseBrief, parseDetect: parseDetect, pickBus: pickBus,
                     labelFor: labelFor, step: step, resolve: resolve, enqueue: enqueue, takeNext: takeNext }
}
