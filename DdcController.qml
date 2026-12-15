// DDC/CI transport for the MSI MAG321UP panel: exact target selection,
// serialized reads/writes, optimistic values with rollback, and recovery.
import QtQuick
import Quickshell.Io
import "Model.js" as Model

Item {
  id: root
  property string busOverride: ""
  property bool opened: false
  property string detectedBus: ""
  property string detectedName: ""
  readonly property string bus: busOverride !== "" ? busOverride : detectedBus

  // "detecting" until a bus is known, "missing" when no exact MAG321UP was
  // found, then "ready" or "silent" depending on whether the last read answered.
  property string status: busOverride !== "" ? "silent" : "detecting"
  readonly property bool ready: status === "ready"
  property string lastError: ""

  // One source of truth for monitor fields and VCP codes.
  readonly property var fields: ["brightness", "contrast", "preset", "red", "green",
                                 "blue", "input", "volume", "sharpness"]
  readonly property var levels: ["brightness", "contrast", "volume", "sharpness",
                                 "red", "green", "blue"]

  property int brightness: 0
  property int contrast: 0
  property int volume: 0
  property int sharpness: 0
  property string preset: ""
  property int red: 0
  property int green: 0
  property int blue: 0
  property int input: 0

  property var pending: ({})
  property int inflightCode: -1
  readonly property int queued: Object.keys(pending).length + (inflightCode >= 0 ? 1 : 0)

  // Last read/committed values, used to roll back optimistic changes.
  property var confirmed: ({})
  property var availability: ({})
  property int generation: 0
  property string refreshQueued: "" // "", "brightness", or "full"; full wins
  property bool componentCompleted: false

  function resetConfirmed() {
    for (let i = 0; i < root.fields.length; i++) {
      const name = root.fields[i]
      root.confirmed[name] = name === "preset" ? "" : 0
    }
  }

  function rollbackFields(names) {
    for (let i = 0; i < names.length; i++) root[names[i]] = root.confirmed[names[i]]
  }

  function rollbackAll() { root.rollbackFields(root.fields) }

  function dropWrites() {
    root.pending = ({})
    root.inflightCode = -1
  }

  function resetTarget() {
    root.generation++
    root.dropWrites()
    root.refreshQueued = ""
    root.lastError = ""
    root.availability = ({})
    root.resetConfirmed()
    for (let i = 0; i < root.fields.length; i++) {
      const name = root.fields[i]
      root[name] = name === "preset" ? "" : 0
    }
  }

  function validBus() { return root.busOverride === "" || /^[0-9]+$/.test(root.busOverride) }
  function online() { return root.bus !== "" && root.status === "ready" }

  function available(name) {
    if (root.fields.indexOf(name) < 0) return false
    return root.availability[name] === true
  }

  function canControl(name) { return root.online() && root.availability[name] === true }
  function busy(code) { return root.inflightCode === code || root.pending[code] !== undefined }

  function removePending(code) {
    if (root.pending[code] === undefined) return false
    const next = {}
    for (const k in root.pending) if (Number(k) !== code) next[k] = root.pending[k]
    root.pending = next
    return true
  }

  function inputAllowed(value) {
    for (let i = 0; i < Model.INPUTS.length; i++)
      if (Model.INPUTS[i].value === value) return true
    return false
  }

  function fieldForCode(code) {
    for (let i = 0; i < root.fields.length; i++) {
      const field = root.fields[i]
      if (Model.VCP[field] === code) return field
    }
    return ""
  }

  function confirmWrite(code, value) {
    const field = root.fieldForCode(code)
    if (field === "") return
    if (field === "preset") {
      let id = ""
      for (let i = 0; i < Model.PRESETS.length; i++)
        if (Model.PRESETS[i].write === value) id = Model.PRESETS[i].value
      root.confirmed[field] = id
    } else {
      root.confirmed[field] = value
    }
  }

  function writeErrorText(code) {
    if (code === Model.VCP.power) return "Could not turn off display"
    let field = root.fieldForCode(code)
    if (field === "") return "DDC/CI write failed"
    if (field === "preset") field = "color preset"
    else if (field === "input") field = "input source"
    else if (field === "red" || field === "green" || field === "blue") field += " gain"
    return "Could not change " + field
  }

  // Leaving Custom cancels queued RGB gains so old values cannot land later.
  function dropRGB() {
    const V = Model.VCP
    const names = []
    if (root.removePending(V.red)) names.push("red")
    if (root.removePending(V.green)) names.push("green")
    if (root.removePending(V.blue)) names.push("blue")
    if (names.length) root.rollbackFields(names)
  }

  function setLevel(name, n) {
    if (root.levels.indexOf(name) < 0) return false
    const value = Model.parseLevel(n, name === "sharpness" ? 5 : 100)
    if (value === null || !root.canControl(name)) return false
    if (value === root[name]) return true
    root[name] = value
    root.pending = Model.enqueue(root.pending, Model.VCP[name], value)
    root.pump()
    return true
  }

  function setInput(n) {
    if (typeof n !== "number" || !isFinite(n) || Math.floor(n) !== n) return false
    if (!root.inputAllowed(n) || !root.canControl("input")) return false
    if (n === root.input) return true
    root.input = n
    root.pending = Model.enqueue(root.pending, Model.VCP.input, n)
    root.pump()
    return true
  }

  function setPreset(id) {
    if (typeof id !== "string") return false
    const code = Model.presetWrite(id)
    if (code < 0 || !root.canControl("preset")) return false
    if (id !== Model.PRESET_CUSTOM) root.dropRGB()
    // Presets are always reapplied; RGB availability is not required.
    root.preset = id
    root.pending = Model.enqueue(root.pending, Model.VCP.preset, code)
    root.pump()
    return true
  }

  function powerOff() {
    if (!root.online()) return false
    root.pending = Model.enqueue(root.pending, Model.VCP.power, Model.POWER_OFF)
    root.pump()
    return true
  }

  function applyProfile(p) {
    const prof = Model.profile("custom", p)
    if (!prof || !root.online()) return false
    const keys = Object.keys(prof)
    for (let i = 0; i < keys.length; i++)
      if (!root.available(keys[i])) return false
    if (prof.preset !== Model.PRESET_CUSTOM) root.dropRGB()
    const V = Model.VCP
    // Preset reapplication precedes any Custom RGB gains.
    root.preset = prof.preset
    root.pending = Model.enqueue(root.pending, V.preset, Model.presetWrite(prof.preset))
    for (let i = 0; i < keys.length; i++) {
      const key = keys[i]
      if (key === "preset") continue
      if (prof[key] !== root[key]) {
        root[key] = prof[key]
        root.pending = Model.enqueue(root.pending, V[key], prof[key])
      }
    }
    root.requestRead(true)
    return true
  }

  function refresh() { root.requestRead(true) }

  function requestRead(full) {
    if (full) root.refreshQueued = "full"
    else if (root.refreshQueued === "") root.refreshQueued = "brightness"
    root.pump()
  }

  function takeNextWrite() {
    const V = Model.VCP
    let next = Model.takeNext(root.pending)
    if (!next) return null
    // Guarantee a queued preset is written before Custom RGB gains.
    const isRGB = next.code === V.red || next.code === V.green || next.code === V.blue
    if (isRGB && root.pending[V.preset] !== undefined) {
      const rest = {}
      for (const k in root.pending) if (Number(k) !== V.preset) rest[k] = root.pending[k]
      next = { code: V.preset, value: root.pending[V.preset], rest: rest }
    }
    return next
  }

  function pump() {
    if (proc.running || proc.mode !== "" || !root.validBus()) return
    if (root.bus === "") {
      if (root.busOverride === "" && root.refreshQueued === "full") root.startDetect()
      else if (root.refreshQueued === "brightness") root.refreshQueued = ""
      return
    }
    const next = root.takeNextWrite()
    if (next) {
      root.pending = next.rest
      root.startWrite(next.code, next.value)
      return
    }
    if (root.refreshQueued !== "") {
      const mode = root.refreshQueued
      root.refreshQueued = ""
      root.startRead(mode)
    }
  }

  function startDetect() {
    root.status = "detecting"
    root.lastError = ""
    root.runProcess("detect", ["ddcutil", "detect", "--brief"], "", -1, 0)
  }

  function startRead(mode) {
    const args = ["ddcutil", "--bus", root.bus, "--brief", "getvcp"]
                 .concat(Model.readArgs(mode === "brightness"))
    root.runProcess("read", args, mode, -1, 0)
  }

  function startWrite(code, value) {
    const args = ["ddcutil"]
    if (root.busOverride === "") {
      if (root.detectedName === "") {
        root.dropWrites()
        root.lastError = "Monitor not identified"
        return
      }
      // Auto writes target the exact detected model, never a bus or other model.
      args.push("--mfg", "MSI", "--model", root.detectedName)
    } else {
      args.push("--bus", root.bus)
    }
    args.push("--noverify", "setvcp", Model.hex(code), String(value))
    root.inflightCode = code
    root.runProcess("write", args, "", code, value)
  }

  function applyRead(s, mode) {
    const names = mode === "brightness" ? ["brightness"] : root.fields
    const av = {}
    for (const k in root.availability) av[k] = root.availability[k]
    const dropped = []
    for (let i = 0; i < names.length; i++) {
      const name = names[i], code = Model.VCP[name]
      const present = s[code] !== undefined
      if (root.busy(code)) {
        // Never bounce a pending write backwards; cancel it if read says ERR.
        if (present) av[name] = true
        else {
          if (root.removePending(code)) dropped.push(name)
          av[name] = false
        }
        continue
      }
      if (present) {
        const value = name === "preset" ? Model.presetFromRead(s[code]) : s[code]
        root[name] = value
        root.confirmed[name] = value
        av[name] = true
      } else {
        av[name] = false
      }
    }
    if (dropped.length) root.rollbackFields(dropped)
    root.availability = av
  }

  function readFailed() {
    root.status = "silent"
    root.lastError = "Monitor did not respond"
    root.dropWrites()
    root.rollbackAll()
    root.availability = ({})
  }

  function finishDetect(out, ok) {
    const displays = ok ? Model.parseDetect(out) : []
    const picked = ok ? Model.pickBus(displays) : ""
    let target = null
    for (let i = 0; i < displays.length; i++)
      if (String(displays[i].bus) === String(picked)) { target = displays[i]; break }
    root.resetTarget()
    root.detectedBus = ""
    root.detectedName = ""
    if (!ok) {
      root.status = "missing"
      root.lastError = "Could not detect monitor"
      return
    }
    if (picked === "" || !target) {
      root.status = "missing"
      root.lastError = "No MSI MAG321UP found"
      return
    }
    root.detectedBus = String(picked)
    root.detectedName = target.model
    root.status = "silent"
    root.refreshQueued = "full"
  }

  function finishRead(out, mode) {
    const parsed = Model.parseBrief(out)
    const names = mode === "brightness" ? ["brightness"] : root.fields
    let any = false
    for (let i = 0; i < names.length; i++)
      if (parsed[Model.VCP[names[i]]] !== undefined) { any = true; break }
    if (!any) {
      root.readFailed()
      return
    }
    const was = root.status
    root.applyRead(parsed, mode)
    root.status = "ready"
    if (was !== "ready") root.lastError = ""
  }

  function finishWrite(ok, code, value) {
    const V = Model.VCP
    if (ok) {
      root.confirmWrite(code, value)
      root.inflightCode = -1
      root.lastError = ""
      if (code === V.power) {
        root.dropWrites()
        root.rollbackAll()
        root.availability = ({})
        root.refreshQueued = ""
        root.status = "silent"
      } else if (code === V.preset || code === V.input) {
        root.requestRead(true)
      }
      return
    }
    // Failure drops later queued work (including input/power), rolls back and
    // rereads; a failed input can be retried manually once the UI is back.
    root.dropWrites()
    root.rollbackAll()
    root.lastError = root.writeErrorText(code)
    root.requestRead(true)
  }

  function runProcess(mode, args, readMode, code, value) {
    proc.mode = mode
    proc.readMode = readMode
    proc.writeCode = code
    proc.writeValue = value
    proc.procGen = root.generation
    proc.outDone = false
    proc.processExited = false
    proc.exitCode = 0
    proc.exitStatus = 0
    proc.handled = false
    proc.command = args
    proc.running = true
  }

  function maybeFinishProcess() {
    if (proc.handled || !proc.outDone || !proc.processExited) return
    proc.handled = true
    const mode = proc.mode
    const out = String(stdout.text || "")
    const ok = proc.exitCode === 0 && proc.exitStatus === 0
    if (proc.procGen === root.generation) {
      if (mode === "detect") root.finishDetect(out, ok)
      else if (mode === "read") root.finishRead(out, proc.readMode)
      else if (mode === "write") root.finishWrite(ok, proc.writeCode, proc.writeValue)
    }
    proc.mode = ""
    root.pump()
  }

  Component.onCompleted: {
    root.componentCompleted = true
    root.resetConfirmed()
    if (root.busOverride !== "") root.status = root.validBus() ? "silent" : "missing"
    if (!root.validBus()) {
      root.lastError = "Invalid bus override"
      return
    }
    root.refresh()
  }

  onBusOverrideChanged: {
    if (!root.componentCompleted) return
    root.resetTarget()
    root.detectedBus = ""
    root.detectedName = ""
    if (!root.validBus()) {
      root.status = "missing"
      root.lastError = "Invalid bus override"
      return
    }
    root.status = root.busOverride !== "" ? "silent" : "detecting"
    root.requestRead(true)
  }

  onOpenedChanged: {
    if (!root.componentCompleted || !root.opened) return
    // Startup/open already has a detect or full read in progress.
    if (proc.mode === "detect" || (proc.mode === "read" && proc.readMode === "full")) return
    // A silent auto-detected bus may be stale after a hotplug; re-detect.
    if (root.busOverride === "" && root.status === "silent") {
      root.resetTarget()
      root.detectedBus = ""
      root.detectedName = ""
      root.status = "detecting"
    }
    root.requestRead(true)
  }

  Timer {
    interval: 5000
    repeat: true
    running: root.opened
    onTriggered: root.requestRead(true)
  }

  Timer {
    interval: 60000
    repeat: true
    running: !root.opened && root.bus !== ""
    onTriggered: {
      if (root.status !== "ready" || !root.available("brightness")) root.requestRead(true)
      else root.requestRead(false)
    }
  }

  Process {
    id: proc
    running: false
    property string mode: ""
    property string readMode: ""
    property int writeCode: -1
    property int writeValue: 0
    property int procGen: 0
    property bool outDone: false
    property bool processExited: false
    property bool handled: false
    property int exitCode: 0
    property int exitStatus: 0
    stdout: StdioCollector {
      id: stdout
      waitForEnd: true
      onStreamFinished: {
        proc.outDone = true
        root.maybeFinishProcess()
      }
    }
    onExited: function(code, status) {
      proc.exitCode = code
      proc.exitStatus = status
      proc.processExited = true
      root.maybeFinishProcess()
    }
    onRunningChanged: if (!running) root.pump()
  }
}
