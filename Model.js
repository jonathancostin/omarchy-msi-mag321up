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

// Codes `getvcp` reads on every full refresh. 0xD6 is write-only on the MAG321UP.
var READ_CODES = [VCP.brightness, VCP.contrast, VCP.preset, VCP.red, VCP.green,
                  VCP.blue, VCP.input, VCP.volume, VCP.sharpness]

var POWER_OFF = 0x05

// Continuous VCP codes whose readback matches the written value. ddcutil can
// verify these writes itself; presets map write codes to different read codes,
// input blanks the panel, and power-off has no readback.
var LEVEL_CODES = [VCP.brightness, VCP.contrast, VCP.volume, VCP.sharpness,
                   VCP.red, VCP.green, VCP.blue]

function verifyWrite(code) {
  return LEVEL_CODES.indexOf(Number(code)) >= 0
}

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

// Only HDMI-2 (0x12) has been witnessed on the MAG321UP. 0x10 is left as its
// raw code until the user opts in to the Type-C mapping after checking the OSD.
var INPUTS = [
  { value: 0x0f, label: "DP" },
  { value: 0x10, label: "0x10" },
  { value: 0x11, label: "HDMI-1" },
  { value: 0x12, label: "HDMI-2" }
]

// Type-C code explicitly confirmed by the user ("0x10" or "0x0f"), with the
// other low input code shown as DP. An empty or unknown value keeps INPUTS.
function inputsFor(typeCCode) {
  if (typeCCode !== "0x10" && typeCCode !== "0x0f") return INPUTS
  var usbc = typeCCode === "0x10" ? 0x10 : 0x0f
  return [
    { value: 0x0f, label: usbc === 0x0f ? "USB-C" : "DP" },
    { value: 0x10, label: usbc === 0x10 ? "USB-C" : "DP" },
    { value: 0x11, label: "HDMI-1" },
    { value: 0x12, label: "HDMI-2" }
  ]
}

function clamp(v, lo, hi) {
  var n = Math.round(Number(v))
  if (!isFinite(n)) n = lo
  return Math.max(lo, Math.min(hi, n))
}

function hex(code) {
  return "0x" + ("0" + Number(code).toString(16)).slice(-2)
}

function readArgs(brightnessOnly) {
  if (brightnessOnly) return [("0" + VCP.brightness.toString(16)).slice(-2)]
  return READ_CODES.map(function(c) { return ("0" + c.toString(16)).slice(-2) })
}

// Strict whole decimal in 0..max, or null. Rejects hex, signs, fractions,
// whitespace, prefixes and trailing garbage.
function parseLevel(value, max) {
  if (typeof value !== "string" && typeof value !== "number") return null
  var cap = Number(max)
  if (!Number.isSafeInteger(cap) || cap < 0) return null
  var s = String(value)
  if (!/^[0-9]+$/.test(s)) return null
  var n = Number(s)
  if (!Number.isSafeInteger(n) || n < 0 || n > cap) return null
  return n
}

function parseByte(token) {
  if (typeof token !== "string" || !/^x[0-9a-f]{1,2}$/i.test(token)) return null
  return parseInt(token.slice(1), 16)
}

// Parses `ddcutil --brief getvcp ...` into values and explicit VCP XX ERR
// replies. The MAG321UP answers:
//   VCP 10 C 70 100              continuous: current max
//   VCP 60 SNC x12               simple non-continuous
//   VCP 14 CNC x00 x0b x00 x01   complex: mh ml sh sl (current = sh*256+sl)
function parseBriefReport(text) {
  var values = {}
  var errors = {}
  var lines = String(text || "").split("\n")
  for (var i = 0; i < lines.length; i++) {
    var f = lines[i].trim().split(/\s+/)
    if (f[0] !== "VCP" || f.length < 3) continue
    if (!/^[0-9a-f]{1,2}$/i.test(f[1])) continue
    var code = parseInt(f[1], 16)
    if (f[2] === "ERR") { errors[code] = true; continue }
    if (f.length < 4) continue
    var v = null
    if (f[2] === "C" && f.length >= 5) {
      var max = parseLevel(f[4], 65535)
      if (max !== null) v = parseLevel(f[3], max)
    } else if (f[2] === "SNC") {
      v = parseByte(f[3])
    } else if (f[2] === "CNC" && f.length >= 7) {
      var mh = parseByte(f[3]), ml = parseByte(f[4])
      var sh = parseByte(f[5]), sl = parseByte(f[6])
      if (mh !== null && ml !== null && sh !== null && sl !== null)
        v = sh * 256 + sl
    }
    if (v !== null) values[code] = v
  }
  return { values: values, errors: errors }
}

function parseBrief(text) {
  return parseBriefReport(text).values
}

// Requested codes with neither a value nor an explicit VCP XX ERR line.
// ddcutil exits 1 when any requested code is ERR; a missing code with no ERR
// line means the output was truncated or the process failed before finishing.
function missingBriefCodes(report, codes) {
  var values = report && report.values ? report.values : {}
  var errors = report && report.errors ? report.errors : {}
  var missing = []
  for (var i = 0; i < codes.length; i++) {
    var raw = codes[i]
    var code = typeof raw === "number" ? raw : parseInt(String(raw), 16)
    if (values[code] === undefined && !errors[code]) missing.push(raw)
  }
  return missing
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

// Picks the bus to talk to: an exact MSI MAG321UP OLED or MAG321UP, else "".
function pickBus(displays) {
  for (var i = 0; i < displays.length; i++)
    if (displays[i].mfg === "MSI" &&
        (displays[i].model === "MAG321UP OLED" || displays[i].model === "MAG321UP"))
      return displays[i].bus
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
// "HDMI2"), legacy input names ("DP-1", "DP-2") by code, or an exact numeric
// option value ("0x12", "18"). Returns null when nothing matches.
function resolve(options, name) {
  if (typeof name !== "string" && typeof name !== "number") return null
  var text = String(name)
  if (text === "") return null
  var lower = text.toLowerCase()
  var labelSyntax = /^[A-Za-z0-9]+(?:-[A-Za-z0-9]+)*$/.test(text)
  for (var i = 0; i < options.length; i++) {
    var label = String(options[i].label).toLowerCase()
    if (lower === label) return options[i].value
    if (labelSyntax && /^[a-z0-9]+$/.test(lower) && lower === label.replace(/-/g, ""))
      return options[i].value
  }
  var legacy = /^dp-?1$/i.test(text) ? 0x0f : /^dp-?2$/i.test(text) ? 0x10 : -1
  if (legacy >= 0) {
    for (var j = 0; j < options.length; j++)
      if (options[j].value === legacy) return legacy
    return null
  }
  var n = null
  if (/^0x[0-9a-f]+$/i.test(text)) n = parseInt(text.slice(2), 16)
  else if (/^[0-9]+$/.test(text)) n = parseInt(text, 10)
  if (n === null || !Number.isSafeInteger(n)) return null
  for (var k = 0; k < options.length; k++) if (options[k].value === n) return n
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

// Reads one QSettings-style INI value written under [section]. QSettings
// quotes strings containing JSON punctuation and escapes embedded quotes and
// backslashes; returns null when the section or key is absent.
function parseIniValue(text, section, key) {
  if (typeof text !== "string") return null
  var lines = text.split(/\r?\n/)
  var current = ""
  for (var i = 0; i < lines.length; i++) {
    var line = lines[i].trim()
    if (line === "" || line.charAt(0) === ";" || line.charAt(0) === "#") continue
    if (line.charAt(0) === "[" && line.charAt(line.length - 1) === "]") {
      current = line.slice(1, -1)
      continue
    }
    if (current !== section) continue
    var eq = line.indexOf("=")
    if (eq < 0 || line.slice(0, eq).trim() !== key) continue
    var raw = line.slice(eq + 1).trim()
    if (raw.length < 2 || raw.charAt(0) !== '"' || raw.charAt(raw.length - 1) !== '"')
      return raw
    var out = ""
    for (var j = 1; j < raw.length - 1; j++) {
      var c = raw.charAt(j)
      if (c !== "\\" || j + 1 >= raw.length - 1) { out += c; continue }
      var next = raw.charAt(++j)
      if (next === "n") out += "\n"
      else if (next === "r") out += "\r"
      else if (next === "t") out += "\t"
      else out += next
    }
    return out
  }
  return null
}

// Returns a validated profile with only its whitelisted fields, or null.
// Day and evening have no RGB; custom keeps RGB only for the custom preset.
function profile(name, custom) {
  if (name === "day") return { brightness: 70, contrast: 70, preset: "normal" }
  if (name === "evening") return { brightness: 30, contrast: 70, preset: "warm" }
  if (name !== "custom") return null
  if (!custom || typeof custom !== "object" || Array.isArray(custom)) return null
  var brightness = parseLevel(custom.brightness, 100)
  var contrast = parseLevel(custom.contrast, 100)
  if (brightness === null || contrast === null) return null
  if (typeof custom.preset !== "string" || presetWrite(custom.preset) < 0) return null
  var out = { brightness: brightness, contrast: contrast, preset: custom.preset }
  if (custom.preset === PRESET_CUSTOM) {
    var red = parseLevel(custom.red, 100)
    var green = parseLevel(custom.green, 100)
    var blue = parseLevel(custom.blue, 100)
    if (red === null || green === null || blue === null) return null
    out.red = red
    out.green = green
    out.blue = blue
  }
  return out
}

if (typeof module !== "undefined") {
  module.exports = { VCP: VCP, READ_CODES: READ_CODES, POWER_OFF: POWER_OFF, PRESETS: PRESETS,
                     PRESET_CUSTOM: PRESET_CUSTOM, presetFromRead: presetFromRead, presetWrite: presetWrite,
                     LEVEL_CODES: LEVEL_CODES, verifyWrite: verifyWrite,
                     INPUTS: INPUTS, inputsFor: inputsFor, clamp: clamp, hex: hex,
                     readArgs: readArgs, parseLevel: parseLevel, parseBrief: parseBrief,
                     parseBriefReport: parseBriefReport, missingBriefCodes: missingBriefCodes,
                     parseDetect: parseDetect, pickBus: pickBus, labelFor: labelFor, step: step,
                     resolve: resolve, profile: profile, parseIniValue: parseIniValue,
                     enqueue: enqueue, takeNext: takeNext }
}
