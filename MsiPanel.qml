pragma ComponentBehavior: Bound

// MSI MAG321UP OLED bar widget + popup: brightness, contrast, volume,
// sharpness, color temperature (last DDC setting), RGB gain in Custom,
// saved profiles, input source, power off.
// Structure follows Omarchy's built-in monitor panel and PanelKeyCatcher.
import QtCore as Core
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons
import qs.Commons as Commons
import "Model.js" as Model

Panel {
  id: root
  moduleName: "jonathancostin.msi-mag321up"
  ipcTarget: "jonathancostin.msi-mag321up"

  // An explicit "bus" setting wins; otherwise the controller finds the monitor.
  readonly property string busOverride: String(root.setting("bus", ""))

  // DDC state exposed by DdcController.
  readonly property string bus: ddc.bus
  readonly property bool ready: ddc.ready
  readonly property string status: ddc.status
  readonly property string lastError: ddc.lastError
  readonly property int queued: ddc.queued
  readonly property int brightness: ddc.brightness
  readonly property int contrast: ddc.contrast
  readonly property int volume: ddc.volume
  readonly property int sharpness: ddc.sharpness
  readonly property string preset: ddc.preset
  readonly property int red: ddc.red
  readonly property int green: ddc.green
  readonly property int blue: ddc.blue
  readonly property int input: ddc.input
  readonly property bool customPreset: root.preset === Model.PRESET_CUSTOM

  // Input labels follow the optional physical-port mapping, never guessing
  // that a port code is USB-C by default.
  readonly property string typeCCode: String(root.setting("typeCCode", ""))
  readonly property var inputs: Model.inputsFor(root.typeCCode)

  readonly property var levelSpec: ({
    brightness: { max: 100, step: 5 },
    contrast: { max: 100, step: 5 },
    volume: { max: 100, step: 5 },
    sharpness: { max: 5, step: 1 },
    red: { max: 100, step: 5 },
    green: { max: 100, step: 5 },
    blue: { max: 100, step: 5 }
  })
  readonly property var controlNames: [
    "brightness", "contrast", "volume", "sharpness", "preset",
    "red", "green", "blue", "input"
  ]
  readonly property var unavailable: {
    const missing = []
    for (let i = 0; i < root.controlNames.length; i++) {
      const name = root.controlNames[i]
      if (!ddc.available(name)) missing.push(name)
    }
    return missing
  }

  // Keyboard cursor: one entry per visible row.
  readonly property var rows: {
    const r = ["brightness", "contrast", "volume", "sharpness", "preset"]
    if (root.customPreset) r.push("red", "green", "blue")
    r.push("profile", "input", "power")
    return r
  }
  property string cursorRow: "brightness"
  property bool cursorActive: false
  property int inputCursor: 0
  property int profileCursor: 0

  // Input switching blanks this screen, so the keyboard picks a chip first and
  // Enter commits. Power off takes two physical activations.
  property bool powerArmed: false

  // Saved profile state, persisted outside the shell's own settings file.
  readonly property string profileCategory: "jonathancostin.msi-mag321up"
  readonly property string profilesPath: Quickshell.statePath("jonathancostin.msi-mag321up-profiles.ini")
  readonly property var profileActions: [
    { id: "day", label: "Day" },
    { id: "evening", label: "Evening" },
    { id: "custom", label: "Custom" },
    { id: "save", label: "Save" }
  ]
  property var customProfile: null
  property string profileMessage: ""
  property bool profileMessageError: false

  // Wheel brightness feedback.
  property real wheelAccumulator: 0
  property int wheelValue: 0
  property bool wheelFeedback: false
  readonly property bool hasHostOsd: !!(root.bar && root.bar.shell
                                        && typeof root.bar.shell.summon === "function")
  readonly property bool horizontalBar: !(root.bar && root.bar.vertical)

  readonly property string heroStatus: {
    if (root.status === "detecting") return "LOOKING FOR MONITOR"
    if (root.status === "missing") return "NO MSI MAG321UP FOUND"
    if (root.status === "silent")
      return root.bus !== "" ? "NO RESPONSE · BUS " + root.bus : "MONITOR NOT RESPONDING"
    if (root.status === "ready") {
      let text = "DDC/CI · BUS " + root.bus
      if (root.fieldAvailable("input")) {
        const label = Model.labelFor(root.inputs, root.input)
        if (label !== "") text += " · " + label
      }
      return text
    }
    return String(root.status || "").toUpperCase()
  }

  DdcController {
    id: ddc
    busOverride: root.busOverride
    opened: root.opened
  }

  Core.Settings {
    id: profileSettings
    category: root.profileCategory
    location: root.profilesPath !== "" ? "file://" + root.profilesPath : ""
    Component.onCompleted: root.loadCustomProfile()
  }

  // Reads the profile file from disk so saves are verified against what
  // actually persisted, not QSettings' cached in-memory value.
  FileView {
    id: profileFile
    path: root.profilesPath
    blockLoading: true
    printErrors: false
  }

  function refresh() { ddc.refresh() }

  function fieldAvailable(name) {
    return root.unavailable.indexOf(name) < 0
  }

  function setField(name, n) {
    const spec = root.levelSpec[name]
    if (!root.ready || !root.fieldAvailable(name) || !spec) return false
    if (typeof n !== "number" || !isFinite(n) || Math.round(n) !== n) return false
    return ddc.setLevel(name, Math.max(0, Math.min(spec.max, n)))
  }

  function adjustLevel(name, delta) {
    const spec = root.levelSpec[name]
    if (!root.ready || !root.fieldAvailable(name) || !spec) return false
    const current = Number(ddc[name])
    const next = Math.max(0, Math.min(spec.max, Math.round(current + delta)))
    if (next === current) return false
    return ddc.setLevel(name, next)
  }

  function setPreset(id) {
    if (!root.ready || !root.fieldAvailable("preset")) return false
    if (Model.presetWrite(id) < 0) return false
    return ddc.setPreset(id)
  }

  function setInput(v) {
    if (!root.ready || !root.fieldAvailable("input")) return false
    let known = false
    for (let i = 0; i < root.inputs.length; i++)
      if (root.inputs[i].value === v) { known = true; break }
    if (!known) return false
    const accepted = ddc.setInput(v)
    if (accepted) root.inputCursor = v
    return accepted
  }

  function powerOff() {
    if (!root.ready || root.bus === "") return false
    root.powerArmed = false
    return ddc.powerOff()
  }

  function pressPower() {
    if (!root.ready || root.bus === "") {
      root.powerArmed = false
      return false
    }
    if (root.powerArmed) return root.powerOff()
    root.powerArmed = true
    return true
  }

  function parseStored(raw) {
    if (raw && typeof raw === "object") return raw
    if (typeof raw !== "string" || raw === "") return null
    try { return JSON.parse(raw) } catch (e) { return null }
  }

  function sameProfile(a, b) {
    if (!a || !b || a.brightness !== b.brightness || a.contrast !== b.contrast
        || a.preset !== b.preset) return false
    if (a.preset === Model.PRESET_CUSTOM)
      return a.red === b.red && a.green === b.green && a.blue === b.blue
    return true
  }

  function profileFields(p) {
    const fields = ["brightness", "contrast", "preset"]
    if (p && p.preset === Model.PRESET_CUSTOM) fields.push("red", "green", "blue")
    return fields
  }

  function currentFields() {
    return ["brightness", "contrast", "preset"].concat(
      root.customPreset ? ["red", "green", "blue"] : [])
  }

  function missingField(p) {
    const fields = root.profileFields(p)
    for (let i = 0; i < fields.length; i++)
      if (!root.fieldAvailable(fields[i])) return fields[i]
    return ""
  }

  function currentProfile() {
    if (!root.ready) return null
    const fields = root.currentFields()
    for (let i = 0; i < fields.length; i++)
      if (!root.fieldAvailable(fields[i])) return null
    const raw = { brightness: root.brightness, contrast: root.contrast, preset: root.preset }
    if (root.customPreset) {
      raw.red = root.red
      raw.green = root.green
      raw.blue = root.blue
    }
    return Model.profile("custom", raw)
  }

  function loadCustomProfile() {
    root.customProfile = Model.profile("custom",
      root.parseStored(profileSettings.value("custom", "")))
  }

  function profileForAction(action) {
    if (!action) return null
    if (action.id === "save") return root.currentProfile()
    return Model.profile(action.id, action.id === "custom" ? root.customProfile : null)
  }

  function profileActionEnabled(action) {
    if (!action || !root.ready) return false
    const p = root.profileForAction(action)
    return p !== null && root.missingField(p) === ""
  }

  function applyNamedProfile(name) {
    if (!root.ready) return "monitor not ready"
    const p = Model.profile(name, name === "custom" ? root.customProfile : null)
    if (p === null) return name === "custom" ? "no saved custom profile" : "unknown profile " + name
    const missing = root.missingField(p)
    if (missing !== "") return missing + " unavailable"
    if (!ddc.applyProfile(p))
      return root.lastError !== "" ? root.lastError : "could not apply " + name + " profile"
    return ""
  }

  function saveCustomProfile() {
    if (!root.ready) return "monitor not ready"
    const fields = root.currentFields()
    for (let i = 0; i < fields.length; i++)
      if (!root.fieldAvailable(fields[i])) return fields[i] + " unavailable"
    const p = root.currentProfile()
    if (p === null) return "current values are not a valid profile"
    // Initialize FileView's path binding before the first reload; then wait for
    // the reload job so the readback reflects what sync() actually wrote.
    profileFile.text()
    profileSettings.setValue("custom", JSON.stringify(p))
    profileSettings.sync()
    profileFile.reload()
    profileFile.waitForJob()
    const stored = Model.profile("custom",
      root.parseStored(Model.parseIniValue(profileFile.text(), root.profileCategory, "custom")))
    if (!root.sameProfile(stored, p)) return "could not save custom profile"
    root.customProfile = stored
    return ""
  }

  function setProfileMessage(text, isError) {
    if (!root.opened) return
    root.profileMessage = text
    root.profileMessageError = !!isError
    if (!isError && text !== "") profileMessageTimer.restart()
    else profileMessageTimer.stop()
  }

  function runProfileAction(action) {
    if (!action) return "unknown profile action"
    const err = action.id === "save"
      ? root.saveCustomProfile()
      : root.applyNamedProfile(action.id)
    if (action.id === "save")
      root.setProfileMessage(err === "" ? "Saved custom profile" : err, err !== "")
    else
      root.setProfileMessage(err === "" ? "Applied " + action.label + " profile" : err, err !== "")
    return err
  }

  function notReadyMessage() {
    if (root.status === "missing")
      return "No MSI MAG321UP OLED found on DDC/CI. Check the display cable and that DDC/CI is enabled on the monitor."
    if (root.status === "detecting")
      return "Looking for the MSI MAG321UP OLED on DDC/CI."
    if (root.status === "silent")
      return "The monitor did not answer. Check that it is on and DDC/CI is enabled, then reopen this panel."
    return "Waiting for monitor controls."
  }

  function showBrightnessFeedback(value) {
    if (root.hasHostOsd) {
      const shown = root.bar.shell.summon("omarchy.osd", JSON.stringify({
        icon: "brightness",
        message: "",
        value: String(value),
        max: "100",
        progressText: value + "%",
        duration: ""
      }))
      if (shown === true) return
    }
    root.wheelValue = value
    root.wheelFeedback = true
    wheelFeedbackTimer.restart()
  }

  function moveCursor(d) {
    const index = root.rows.indexOf(root.cursorRow) + d
    root.cursorRow = root.rows[Math.max(0, Math.min(root.rows.length - 1, index))]
  }

  function adjust(d) {
    const spec = root.levelSpec[root.cursorRow]
    if (spec) root.adjustLevel(root.cursorRow, d * spec.step)
    else if (root.cursorRow === "preset")
      root.setPreset(Model.step(Model.PRESETS, root.preset, d))
    else if (root.cursorRow === "profile")
      root.profileCursor = Math.max(0, Math.min(root.profileActions.length - 1, root.profileCursor + d))
    else if (root.cursorRow === "input")
      root.inputCursor = Model.step(root.inputs, root.inputCursor, d)
  }

  function activate() {
    if (root.cursorRow === "input") root.setInput(root.inputCursor)
    else if (root.cursorRow === "profile") root.runProfileAction(root.profileActions[root.profileCursor])
    else if (root.cursorRow === "power") root.pressPower()
  }

  // Runs on the focused key filter below, before PanelKeyCatcher sees the
  // event. Only Enter/Space on the power row is consumed; movement repeats,
  // Esc and Tab fall through to the shared key catcher.
  function handleRawKey(event) {
    if (!root.cursorActive || root.cursorRow !== "power") return false
    const activation = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
      || event.key === Qt.Key_Space
    if (!activation) return false
    if (event.isAutoRepeat) return true
    root.pressPower()
    return true
  }

  function revealRow(row) {
    if (!root.opened || !scrollArea.visible) return
    let item = null
    let offsetY = 0
    const groups = [readyColumn.children, column.children]
    for (let g = 0; g < groups.length && !item; g++) {
      const list = groups[g]
      for (let i = 0; i < list.length; i++) {
        const child = list[i]
        if (child && child.row === row && child.visible) {
          item = child
          offsetY = g === 0 ? readyColumn.y : 0
          break
        }
      }
    }
    if (!item) return
    const flick = scrollArea.contentItem
    if (!flick) return
    const top = item.y + offsetY
    const bottom = top + item.height
    const margin = Style.space(10)
    const current = flick.contentY
    const maxY = flick.originY + Math.max(0, flick.contentHeight - flick.height)
    if (top < current + margin) flick.contentY = Math.max(flick.originY, top - margin)
    else if (bottom > current + flick.height - margin)
      flick.contentY = Math.min(maxY, bottom - flick.height + margin)
  }

  function stateJson() {
    return JSON.stringify({
      brightness: root.brightness,
      contrast: root.contrast,
      volume: root.volume,
      sharpness: root.sharpness,
      preset: Model.labelFor(Model.PRESETS, root.preset),
      red: root.red,
      green: root.green,
      blue: root.blue,
      input: Model.labelFor(root.inputs, root.input),
      rows: root.rows,
      status: root.status,
      bus: root.bus,
      queued: root.queued,
      lastError: root.lastError,
      unavailable: root.unavailable
    })
  }

  // Same entry points the popup uses, so scripts (and tests) drive the real path:
  //   quickshell -p $OMARCHY_PATH/shell ipc call jonathancostin.msi-mag321up.monitor set brightness 40
  function setIpc(name, value) {
    const spec = Object.prototype.hasOwnProperty.call(root.levelSpec, name)
      ? root.levelSpec[name] : null
    if (spec) {
      const n = Model.parseLevel(value, spec.max)
      if (n === null) return "invalid " + name + ": " + String(value)
      if (!root.ready || !root.fieldAvailable(name)) return name + " unavailable"
      if (!root.setField(name, n))
        return root.lastError !== "" ? root.lastError : name + " rejected"
      return root.stateJson()
    }
    switch (name) {
      case "preset": {
        const p = Model.resolve(Model.PRESETS, value)
        if (p === null) return "unknown preset " + value
        if (!root.ready || !root.fieldAvailable("preset")) return "preset unavailable"
        if (!root.setPreset(p))
          return root.lastError !== "" ? root.lastError : "preset rejected"
        return root.stateJson()
      }
      case "input": {
        const input = Model.resolve(root.inputs, value)
        if (input === null) return "unknown input " + value
        if (!root.ready || !root.fieldAvailable("input")) return "input unavailable"
        if (!root.setInput(input))
          return root.lastError !== "" ? root.lastError : "input rejected"
        return root.stateJson()
      }
      case "power":
        if (value !== "off") return "power accepts only off"
        if (!root.ready || root.bus === "") return "monitor unavailable"
        if (!root.powerOff())
          return root.lastError !== "" ? root.lastError : "power off rejected"
        return root.stateJson()
      case "profile": {
        if (value !== "day" && value !== "evening" && value !== "custom")
          return "unknown profile " + value
        let action = null
        for (let j = 0; j < root.profileActions.length; j++)
          if (root.profileActions[j].id === value) { action = root.profileActions[j]; break }
        const err = root.runProfileAction(action)
        return err !== "" ? err : root.stateJson()
      }
      case "save": {
        if (value !== "custom") return "save accepts only custom"
        const saveError = root.runProfileAction(root.profileActions[3])
        return saveError !== "" ? saveError : root.stateJson()
      }
      default:
        return "unknown " + name
    }
  }

  // The host owns the "jonathancostin.msi-mag321up" target (open/close/toggle);
  // state and set live on their own target. ShellIpc coordinates copies across
  // monitors and reloads so only the first live one answers.
  ShellIpc {
    target: "jonathancostin.msi-mag321up.monitor"
    function state(): string { return root.stateJson() }
    function refresh(): void { root.refresh() }
    function set(name: string, value: string): string { return root.setIpc(name, value) }
  }

  onCursorRowChanged: {
    root.powerArmed = false
    if (root.cursorRow === "input") root.inputCursor = root.input
    Qt.callLater(root.revealRow, root.cursorRow)
  }
  onRowsChanged: {
    if (root.rows.indexOf(root.cursorRow) < 0) root.cursorRow = root.rows[0]
    else Qt.callLater(root.revealRow, root.cursorRow)
  }
  onInputChanged: if (root.cursorRow !== "input") root.inputCursor = root.input
  onReadyChanged: if (!root.ready) root.powerArmed = false
  onOpenedChanged: {
    if (root.opened) {
      root.cursorActive = false
      root.cursorRow = "brightness"
      root.inputCursor = root.input
      root.profileCursor = 0
    } else {
      root.powerArmed = false
      profileMessageTimer.stop()
      root.profileMessage = ""
      root.profileMessageError = false
    }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Timer {
    id: powerDisarmTimer
    interval: 4000
    running: root.powerArmed
    onTriggered: root.powerArmed = false
  }

  Timer {
    id: wheelFeedbackTimer
    interval: 1200
    onTriggered: root.wheelFeedback = false
  }

  Timer {
    id: profileMessageTimer
    interval: 2200
    onTriggered: root.profileMessage = ""
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    labelText: root.wheelFeedback && root.horizontalBar ? root.wheelValue + "%" : ""
    text: root.wheelFeedback && !root.horizontalBar
      ? root.wheelValue + "%"
      : (root.status === "missing" ? "󰶐" : "󰍹")
    onPressed: function(b) { root.toggle() }
    onWheelMoved: function(delta) {
      const wheel = Util.wheelSteps(root.wheelAccumulator, delta)
      root.wheelAccumulator = wheel.remainder
      if (wheel.steps === 0 || !root.ready || !root.fieldAvailable("brightness")) return
      const spec = root.levelSpec.brightness
      const next = Math.max(0, Math.min(spec.max, Math.round(root.brightness + wheel.steps * spec.step)))
      if (next === root.brightness) return
      if (root.setField("brightness", next)) root.showBrightnessFeedback(next)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyFilter
    contentWidth: panel.fittedContentWidth(Style.space(360))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      focus: false
      implicitHeight: column.implicitHeight

      // Keeps keyboard focus so activation repeats can be consumed before
      // PanelKeyCatcher handles them. Everything else propagates to it.
      Item {
        id: keyFilter
        anchors.fill: parent
        focus: true
        Keys.priority: Keys.BeforeItem
        onActiveFocusChanged: if (!activeFocus) root.powerArmed = false
        Keys.onPressed: function(event) {
          if (root.handleRawKey(event)) event.accepted = true
        }
      }

      onMoveRequested: function(dx, dy) {
        root.powerArmed = false
        if (!root.cursorActive) { root.cursorActive = true; return }
        if (dy !== 0) root.moveCursor(dy)
        else if (dx !== 0) root.adjust(dx)
      }
      onActivateRequested: if (root.cursorActive) root.activate()
      onCloseRequested: { root.powerArmed = false; root.close() }
      onTabRequested: function(direction) { root.powerArmed = false; root.switchPanel(direction) }

      ScrollView {
        id: scrollArea
        anchors.fill: parent
        clip: true
        ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
        ScrollBar.vertical.policy: column.implicitHeight > height ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
        Binding {
          target: scrollArea.contentItem
          property: "interactive"
          value: column.implicitHeight > scrollArea.height
        }

        Column {
          id: column
          width: scrollArea.availableWidth
          spacing: Style.space(12)

          // ---------- Hero ----------
          Item {
            width: parent.width
            implicitHeight: Math.max(heroIcon.implicitHeight, heroText.implicitHeight)
            Text {
              id: heroIcon
              text: "󰍹"
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.display
              opacity: root.ready ? 1 : 0.65
              anchors.verticalCenter: parent.verticalCenter
            }
            Column {
              id: heroText
              anchors.left: heroIcon.right
              anchors.leftMargin: Style.space(14)
              anchors.right: parent.right
              anchors.verticalCenter: parent.verticalCenter
              spacing: Style.space(2)
              Text {
                text: "MSI MAG321UP OLED"
                textFormat: Text.PlainText
                width: parent.width
                elide: Text.ElideRight
                color: root.bar.foreground
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.title
                font.bold: true
              }
              Text {
                text: root.heroStatus
                textFormat: Text.PlainText
                width: parent.width
                wrapMode: Text.Wrap
                color: Qt.darker(root.bar.foreground, 1.4)
                font.family: root.bar.fontFamily
                font.pixelSize: Style.font.caption
                font.bold: true
                font.letterSpacing: 1.2
              }
            }
          }

          Text {
            visible: root.lastError !== ""
            width: parent.width
            text: root.lastError
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Commons.Color.urgent
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.caption
          }

          Text {
            visible: !root.ready
            width: parent.width
            text: root.notReadyMessage()
            textFormat: Text.PlainText
            wrapMode: Text.Wrap
            color: Qt.darker(root.bar.foreground, 1.4)
            font.family: root.bar.fontFamily
            font.pixelSize: Style.font.caption
            lineHeight: 1.15
          }

          Column {
            id: readyColumn
            visible: root.ready
            width: parent.width
            spacing: Style.space(12)

            PanelSeparator { foreground: root.bar.foreground }

            SliderRow {
              row: "brightness"; icon: "󰃠"; label: "BRIGHTNESS"
              available: root.fieldAvailable("brightness")
              value: root.brightness; suffix: "%"
              onPicked: function(v) { root.setField("brightness", v) }
            }
            SliderRow {
              row: "contrast"; icon: "󰆗"; label: "CONTRAST"
              available: root.fieldAvailable("contrast")
              value: root.contrast
              onPicked: function(v) { root.setField("contrast", v) }
            }
            SliderRow {
              row: "volume"; icon: "󰕾"; label: "SPEAKER VOLUME"
              available: root.fieldAvailable("volume")
              value: root.volume
              onPicked: function(v) { root.setField("volume", v) }
            }
            SliderRow {
              row: "sharpness"; icon: "󰋱"; label: "SHARPNESS"
              available: root.fieldAvailable("sharpness")
              maximum: 5; ticks: 6; value: root.sharpness
              onPicked: function(v) { root.setField("sharpness", v) }
            }

            PanelSeparator { foreground: root.bar.foreground }

            ChoiceRow {
              row: "preset"; icon: "󰏘"; label: "COLOR TEMPERATURE"
              available: root.fieldAvailable("preset")
              hint: "Last DDC setting"
              options: Model.PRESETS; columns: 4
              value: root.preset; cursorValue: root.preset
              onPicked: function(v) { root.setPreset(v) }
            }
            SliderRow {
              visible: root.customPreset
              row: "red"; icon: "󰈊"; label: "RED GAIN"
              available: root.fieldAvailable("red")
              value: root.red
              onPicked: function(v) { root.setField("red", v) }
            }
            SliderRow {
              visible: root.customPreset
              row: "green"; icon: "󰈊"; label: "GREEN GAIN"
              available: root.fieldAvailable("green")
              value: root.green
              onPicked: function(v) { root.setField("green", v) }
            }
            SliderRow {
              visible: root.customPreset
              row: "blue"; icon: "󰈊"; label: "BLUE GAIN"
              available: root.fieldAvailable("blue")
              value: root.blue
              onPicked: function(v) { root.setField("blue", v) }
            }

            ProfileRow { width: parent.width }

            PanelSeparator { foreground: root.bar.foreground }

            ChoiceRow {
              row: "input"; icon: "󰕩"; label: "INPUT SOURCE"
              available: root.fieldAvailable("input")
              options: root.inputs; columns: 4
              value: root.input; cursorValue: root.inputCursor
              onPicked: function(v) { root.setInput(v) }
            }

            Column {
              property string row: "power"
              width: parent.width
              spacing: 0
              CursorSurface {
                width: parent.width
                implicitHeight: powerButton.implicitHeight + Style.spacing.controlGap
                hasCursor: root.cursorActive && root.cursorRow === "power"
                foreground: root.bar.foreground
                outline: true
                HoverHandler { onHoveredChanged: if (hovered) { root.cursorActive = true; root.cursorRow = "power" } }
                Button {
                  id: powerButton
                  anchors.centerIn: parent
                  width: parent.width - Style.space(12)
                  text: root.powerArmed ? "󰐥 Press again to turn off" : "󰐥 Turn off display"
                  fontSize: Style.font.caption
                  foreground: root.bar.foreground
                  fontFamily: root.bar.fontFamily
                  verticalPadding: Style.spacing.controlPaddingY
                  bordered: true
                  active: root.powerArmed
                  enabled: root.ready && root.bus !== ""
                  onClicked: root.pressPower()
                }
              }
            }
          }

          Item { width: parent.width; height: Style.space(4) }
        }
      }
    }
  }

  component ProfileRow: Column {
    id: pr
    property string row: "profile"
    width: parent ? parent.width : 0
    spacing: Style.space(6)

    PanelSectionHeader {
      text: "󰒓  PROFILES"
      foreground: root.bar.foreground
      fontFamily: root.bar.fontFamily
    }
    Text {
      visible: root.profileMessage !== ""
      width: parent.width
      text: root.profileMessage
      textFormat: Text.PlainText
      wrapMode: Text.Wrap
      color: root.profileMessageError ? Commons.Color.urgent : Qt.darker(root.bar.foreground, 1.4)
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.caption
      font.bold: true
    }

    CursorSurface {
      width: parent.width
      implicitHeight: buttons.implicitHeight + Style.spacing.controlGap
      hasCursor: root.cursorActive && root.cursorRow === "profile"
      foreground: root.bar.foreground
      outline: true

      Flow {
        id: buttons
        anchors.centerIn: parent
        width: parent.width - Style.space(12)
        spacing: Style.spacing.xs
        Repeater {
          model: root.profileActions
          Button {
            required property var modelData
            required property int index
            width: (buttons.width - buttons.spacing * (root.profileActions.length - 1)) / root.profileActions.length
            text: modelData.label
            fontSize: Style.font.caption
            foreground: root.bar.foreground
            fontFamily: root.bar.fontFamily
            verticalPadding: Style.spacing.controlPaddingY
            bordered: true
            enabled: root.profileActionEnabled(modelData)
            opacity: enabled ? 1 : 0.45
            hasCursor: root.cursorActive && root.cursorRow === "profile"
                       && root.profileCursor === index
            onClicked: if (enabled) root.runProfileAction(modelData)
            onHovered: function(isHovered) {
              if (!isHovered) return
              root.cursorActive = true
              root.cursorRow = "profile"
              root.profileCursor = index
            }
          }
        }
      }
    }
  }

  component SliderRow: Column {
    id: sr
    property string row
    property string icon
    property string label
    property bool available: true
    property real minimum: 0
    property real maximum: 100
    property int ticks: 0
    property int value: 0
    property string suffix: ""
    property string valueText: String(Math.round(slider.dragging ? slider.liveValue : value)) + suffix
    signal picked(int v)

    width: parent ? parent.width : 0
    spacing: Style.space(6)

    Item {
      width: parent.width
      implicitHeight: Math.max(header.implicitHeight, valueLabel.implicitHeight)
      PanelSectionHeader {
        id: header
        text: sr.icon + "  " + sr.label
        foreground: root.bar.foreground
        fontFamily: root.bar.fontFamily
        anchors.left: parent.left
        anchors.right: valueLabel.left
        anchors.rightMargin: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        elide: Text.ElideRight
      }
      Text {
        id: valueLabel
        text: sr.available ? sr.valueText : "UNAVAILABLE"
        textFormat: Text.PlainText
        color: sr.available ? Qt.darker(root.bar.foreground, 1.4) : Commons.Color.urgent
        font.family: root.bar.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
        anchors.right: parent.right
        anchors.rightMargin: Style.space(6)
        anchors.verticalCenter: parent.verticalCenter
      }
    }

    CursorSurface {
      width: parent.width
      height: slider.implicitHeight + Style.spacing.controlGap
      hasCursor: root.cursorActive && root.cursorRow === sr.row
      foreground: root.bar.foreground
      outline: true
      PanelSlider {
        id: slider
        bar: root.bar
        anchors.fill: parent
        anchors.leftMargin: Style.space(6)
        anchors.rightMargin: Style.space(6)
        enabled: sr.available
        opacity: sr.available ? 1 : 0.5
        minimum: sr.minimum
        maximum: sr.maximum
        step: 1
        integer: true
        tickCount: sr.ticks
        value: sr.value
        onMoved: function(v) {
          if (sr.available && Math.round(v) !== sr.value) sr.picked(Math.round(v))
        }
        onReleased: function(v) {
          if (sr.available && Math.round(v) !== sr.value) sr.picked(Math.round(v))
        }
      }
      HoverHandler { onHoveredChanged: if (hovered) { root.cursorActive = true; root.cursorRow = sr.row } }
    }
  }

  // Pick-one chips. `value` is the monitor's current option (filled chip);
  // `cursorValue` is where the keyboard cursor sits within the row.
  component ChoiceRow: Column {
    id: cr
    property string row
    property string icon
    property string label
    property bool available: true
    property string hint: ""
    property var options: []
    property int columns: 4
    property var value
    property var cursorValue
    signal picked(var v)

    width: parent ? parent.width : 0
    spacing: Style.space(6)

    Item {
      width: parent.width
      implicitHeight: Math.max(header.implicitHeight, statusLabel.implicitHeight)
      PanelSectionHeader {
        id: header
        text: cr.icon + "  " + cr.label
        foreground: root.bar.foreground
        fontFamily: root.bar.fontFamily
        anchors.left: parent.left
        anchors.right: statusLabel.visible ? statusLabel.left : parent.right
        anchors.rightMargin: statusLabel.visible ? Style.space(8) : 0
        anchors.verticalCenter: parent.verticalCenter
        elide: Text.ElideRight
      }
      Text {
        id: statusLabel
        visible: !cr.available
        text: "UNAVAILABLE"
        textFormat: Text.PlainText
        color: Commons.Color.urgent
        font.family: root.bar.fontFamily
        font.pixelSize: Style.font.caption
        font.bold: true
        anchors.right: parent.right
        anchors.rightMargin: Style.space(6)
        anchors.verticalCenter: parent.verticalCenter
      }
    }
    Text {
      visible: cr.hint !== ""
      width: parent.width
      text: cr.hint
      textFormat: Text.PlainText
      color: Qt.darker(root.bar.foreground, 1.5)
      font.family: root.bar.fontFamily
      font.pixelSize: Style.font.caption
    }

    CursorSurface {
      width: parent.width
      implicitHeight: chips.implicitHeight + Style.spacing.controlGap
      hasCursor: root.cursorActive && root.cursorRow === cr.row
      foreground: root.bar.foreground
      outline: true
      HoverHandler { onHoveredChanged: if (hovered) { root.cursorActive = true; root.cursorRow = cr.row } }

      Flow {
        id: chips
        anchors.centerIn: parent
        width: parent.width - Style.space(12)
        spacing: Style.spacing.xs
        Repeater {
          model: cr.options
          Button {
            required property var modelData
            width: (chips.width - chips.spacing * (cr.columns - 1)) / cr.columns
            text: modelData.label
            fontSize: Style.font.caption
            foreground: root.bar.foreground
            fontFamily: root.bar.fontFamily
            verticalPadding: Style.spacing.controlPaddingY
            bordered: true
            active: cr.value === modelData.value
            enabled: cr.available
            opacity: cr.available ? 1 : 0.5
            hasCursor: root.cursorActive && root.cursorRow === cr.row
                       && cr.cursorValue === modelData.value && cr.cursorValue !== cr.value
            onClicked: if (cr.available) cr.picked(modelData.value)
          }
        }
      }
    }
  }
}
