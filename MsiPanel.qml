// MSI MAG321UP OLED bar widget + popup: brightness, contrast, volume,
// sharpness, color preset (+ RGB gain in Custom), input source, power off.
// Structure follows lnhdb/omarchy-benq-rd270q and the built-in monitor panel.
import QtQuick
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs.Ui
import qs.Commons
import "Model.js" as Model

Panel {
  id: root
  moduleName: "jonathancostin.msi-mag321up"
  ipcTarget: "jonathancostin.msi-mag321up"

  // An explicit "bus" setting wins; otherwise `ddcutil detect` finds the monitor once.
  readonly property string busOverride: String(setting("bus", ""))
  property string detectedBus: ""
  readonly property string bus: busOverride !== "" ? busOverride : detectedBus

  // "detecting" until a bus is known, "missing" when no MSI display was found,
  // then "ready" or "silent" depending on whether the last read answered.
  property string status: busOverride !== "" ? "silent" : "detecting"
  readonly property bool ready: status === "ready"

  // Last known monitor values.
  property int brightness: 0
  property int contrast: 0
  property int volume: 0
  property int sharpness: 0
  property string preset: ""      // Model.PRESETS id, "" when the readback is unmapped
  property int red: 0
  property int green: 0
  property int blue: 0
  property int input: 0
  readonly property bool customPreset: preset === Model.PRESET_CUSTOM

  // Input switching blanks this screen, so the keyboard picks a chip first and
  // Enter commits. Power off takes two activations.
  property int inputCursor: 0
  property bool powerArmed: false

  // Coalescing writer: one slot per code, one ddcutil process at a time.
  property var pending: ({})
  property int inflightCode: -1
  // Writes after which the monitor may move other values, so re-read.
  readonly property var switchCodes: [Model.VCP.preset, Model.VCP.input]

  // Keyboard cursor: one entry per visible row.
  readonly property var rows: {
    var r = ["brightness", "contrast", "volume", "sharpness", "preset"]
    if (customPreset) r.push("red", "green", "blue")
    r.push("input", "power")
    return r
  }
  property string cursorRow: "brightness"
  property bool cursorActive: false
  onRowsChanged: if (rows.indexOf(cursorRow) < 0) cursorRow = rows[0]
  onCursorRowChanged: { powerArmed = false; if (cursorRow === "input") inputCursor = input }

  function write(code, value) {
    pending = Model.enqueue(pending, code, value)
    pump()
  }

  function pump() {
    if (writer.running || bus === "") return
    var next = Model.takeNext(pending)
    if (!next) {
      if (switchCodes.indexOf(inflightCode) >= 0) refresh()
      inflightCode = -1
      return
    }
    pending = next.rest
    inflightCode = next.code
    writer.command = ["ddcutil", "--bus", root.bus, "--noverify",
                      "setvcp", Model.hex(next.code), String(next.value)]
    writer.running = true
  }

  function busy(code) {
    return inflightCode === code || pending[code] !== undefined
  }

  function setBrightness(v) { brightness = Model.clamp(v, 0, 100); write(Model.VCP.brightness, brightness) }
  function setContrast(v)   { contrast = Model.clamp(v, 0, 100); write(Model.VCP.contrast, contrast) }
  function setVolume(v)     { volume = Model.clamp(v, 0, 100); write(Model.VCP.volume, volume) }
  function setSharpness(v)  { sharpness = Model.clamp(v, 0, 5); write(Model.VCP.sharpness, sharpness) }
  function setRed(v)        { red = Model.clamp(v, 0, 100); write(Model.VCP.red, red) }
  function setGreen(v)      { green = Model.clamp(v, 0, 100); write(Model.VCP.green, green) }
  function setBlue(v)       { blue = Model.clamp(v, 0, 100); write(Model.VCP.blue, blue) }
  // Always written, even when it matches: 0x14 only echoes DDC writes, so the
  // OSD may have moved since.
  function setPreset(id)    { var code = Model.presetWrite(id); if (code < 0) return; preset = id; write(Model.VCP.preset, code) }
  function setInput(v)      { inputCursor = v; if (v === input) return; input = v; write(Model.VCP.input, v) }
  function powerOff()       { powerArmed = false; write(Model.VCP.power, Model.POWER_OFF) }
  function pressPower()     { if (powerArmed) powerOff(); else powerArmed = true }

  function refresh() {
    if (bus === "") detect()
    else if (!reader.running) reader.running = true
  }

  function detect() {
    if (detector.running) return
    status = "detecting"
    detector.running = true
  }

  function applyDetect(displays) {
    detectedBus = Model.pickBus(displays)
    if (bus === "") { status = "missing"; return }
    status = "silent"
    refresh()
  }

  function applyRead(s) {
    var V = Model.VCP
    // Skip codes with a write queued or in flight so the UI never bounces back.
    function take(code) { return s[code] !== undefined && !busy(code) }
    if (take(V.brightness)) brightness = s[V.brightness]
    if (take(V.contrast)) contrast = s[V.contrast]
    if (take(V.volume)) volume = s[V.volume]
    if (take(V.sharpness)) sharpness = s[V.sharpness]
    if (take(V.preset)) preset = Model.presetFromRead(s[V.preset])
    if (take(V.red)) red = s[V.red]
    if (take(V.green)) green = s[V.green]
    if (take(V.blue)) blue = s[V.blue]
    if (take(V.input)) { input = s[V.input]; if (cursorRow !== "input") inputCursor = input }
    status = s[V.brightness] !== undefined ? "ready" : "silent"
  }

  // Keyboard: j/k move rows, h/l adjust, Enter activates.
  function moveCursor(d) {
    var i = rows.indexOf(cursorRow) + d
    cursorRow = rows[Math.max(0, Math.min(rows.length - 1, i))]
  }
  function adjust(d) {
    switch (cursorRow) {
      case "brightness": setBrightness(brightness + d * 5); break
      case "contrast": setContrast(contrast + d * 5); break
      case "volume": setVolume(volume + d * 5); break
      case "sharpness": setSharpness(sharpness + d); break
      case "red": setRed(red + d * 5); break
      case "green": setGreen(green + d * 5); break
      case "blue": setBlue(blue + d * 5); break
      case "preset": setPreset(Model.step(Model.PRESETS, preset, d)); break
      case "input": inputCursor = Model.step(Model.INPUTS, inputCursor, d); break
    }
  }
  function activate() {
    if (cursorRow === "input") setInput(inputCursor)
    else if (cursorRow === "power") pressPower()
  }

  property real wheelAccumulator: 0

  function stateJson() {
    return JSON.stringify({ brightness: brightness, contrast: contrast, volume: volume,
                            sharpness: sharpness, preset: Model.labelFor(Model.PRESETS, preset),
                            red: red, green: green, blue: blue,
                            input: Model.labelFor(Model.INPUTS, input), rows: rows,
                            status: status, bus: bus, queued: Object.keys(pending).length })
  }

  // Same entry points the popup uses, so scripts (and tests) drive the real path:
  //   quickshell -p $OMARCHY_PATH/shell ipc call jonathancostin.msi-mag321up.monitor set brightness 40
  function setIpc(name, value) {
    var n = parseInt(value, 10)
    switch (name) {
      case "brightness": setBrightness(n); break
      case "contrast": setContrast(n); break
      case "volume": setVolume(n); break
      case "sharpness": setSharpness(n); break
      case "red": setRed(n); break
      case "green": setGreen(n); break
      case "blue": setBlue(n); break
      case "preset":
        var p = Model.resolve(Model.PRESETS, value)
        if (p === null) return "unknown preset " + value
        setPreset(p); break
      case "input":
        var i = Model.resolve(Model.INPUTS, value)
        if (i === null) return "unknown input " + value
        setInput(i); break
      case "power":
        if (value !== "off") return "power accepts only off"
        powerOff(); break
      default: return "unknown " + name
    }
    return stateJson()
  }

  // The host owns the "jonathancostin.msi-mag321up" target (open/close/toggle);
  // state and set live on their own target.
  IpcHandler {
    target: "jonathancostin.msi-mag321up.monitor"
    function state(): string { return root.stateJson() }
    function refresh(): void { root.refresh() }
    function set(name: string, value: string): string { return root.setIpc(name, value) }
  }

  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  Component.onCompleted: refresh()
  onOpenedChanged: if (opened) {
    // A silent auto-detected bus may be stale (monitor moved ports), so look again.
    if (status === "silent" && busOverride === "") detectedBus = ""
    refresh(); cursorActive = false; cursorRow = "brightness"; inputCursor = input
  } else powerArmed = false

  Timer { interval: 5000; repeat: true; running: root.opened; onTriggered: root.refresh() }
  // Keep the bar's brightness scroll baseline roughly current. Detection is not
  // retried here; opening the popup retries it.
  Timer { interval: 60000; repeat: true; running: !root.opened && root.bus !== ""; onTriggered: root.refresh() }
  Timer { interval: 4000; running: root.powerArmed; onTriggered: root.powerArmed = false }

  Process {
    id: detector
    command: ["ddcutil", "detect", "--brief"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyDetect(Model.parseDetect(text))
    }
  }

  Process {
    id: reader
    command: ["ddcutil", "--bus", root.bus, "--brief", "getvcp"].concat(Model.readArgs())
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: root.applyRead(Model.parseBrief(text))
    }
  }

  Process {
    id: writer
    stdout: StdioCollector { waitForEnd: true }
    onRunningChanged: if (!running) root.pump()
  }

  BarIconButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: root.status === "missing" ? "󰶐" : "󰍹"
    onPressed: function(b) { root.toggle() }
    onWheelMoved: function(delta) {
      var wheel = Util.wheelSteps(root.wheelAccumulator, delta)
      root.wheelAccumulator = wheel.remainder
      if (wheel.steps !== 0) root.setBrightness(root.brightness + wheel.steps * 5)
    }
  }

  KeyboardPanel {
    id: panel
    anchorItem: button
    owner: root
    bar: root.bar
    open: root.opened
    focusTarget: keyCatcher
    contentWidth: panel.fittedContentWidth(Style.space(360))
    contentHeight: panel.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keyCatcher
      anchors.fill: parent
      onMoveRequested: function(dx, dy) {
        if (!root.cursorActive) { root.cursorActive = true; return }
        if (dy !== 0) root.moveCursor(dy)
        else if (dx !== 0) root.adjust(dx)
      }
      onActivateRequested: if (root.cursorActive) root.activate()
      onCloseRequested: root.close()
      onTabRequested: function(direction) { root.switchPanel(direction) }

      Column {
        id: column
        width: parent.width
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
              color: root.bar.foreground
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.title
              font.bold: true
            }
            Text {
              text: ({ detecting: "LOOKING FOR MONITOR",
                       missing: "NO MSI MONITOR FOUND",
                       silent: "MONITOR NOT RESPONDING ON BUS " + root.bus,
                       ready: "DDC/CI · BUS " + root.bus + " · " + Model.labelFor(Model.INPUTS, root.input) })[root.status]
              color: Qt.darker(root.bar.foreground, 1.4)
              font.family: root.bar.fontFamily
              font.pixelSize: Style.font.caption
              font.bold: true
              font.letterSpacing: 1.2
            }
          }
        }

        Column {
          visible: root.ready
          width: parent.width
          spacing: Style.space(12)

          PanelSeparator { foreground: root.bar.foreground }

          SliderRow {
            row: "brightness"; icon: "󰃠"; label: "BRIGHTNESS"
            value: root.brightness; suffix: "%"
            onPicked: function(v) { root.setBrightness(v) }
          }
          SliderRow {
            row: "contrast"; icon: "󰆗"; label: "CONTRAST"
            value: root.contrast
            onPicked: function(v) { root.setContrast(v) }
          }
          SliderRow {
            row: "volume"; icon: "󰕾"; label: "SPEAKER VOLUME"
            value: root.volume
            onPicked: function(v) { root.setVolume(v) }
          }
          SliderRow {
            row: "sharpness"; icon: "󰋱"; label: "SHARPNESS"
            maximum: 5; ticks: 6; value: root.sharpness
            onPicked: function(v) { root.setSharpness(v) }
          }

          PanelSeparator { foreground: root.bar.foreground }

          ChoiceRow {
            row: "preset"; icon: "󰏘"; label: "COLOR PRESET"
            options: Model.PRESETS; columns: 4
            value: root.preset; cursorValue: root.preset
            onPicked: function(v) { root.setPreset(v) }
          }
          SliderRow {
            visible: root.customPreset
            row: "red"; icon: "󰈊"; label: "RED GAIN"
            value: root.red
            onPicked: function(v) { root.setRed(v) }
          }
          SliderRow {
            visible: root.customPreset
            row: "green"; icon: "󰈊"; label: "GREEN GAIN"
            value: root.green
            onPicked: function(v) { root.setGreen(v) }
          }
          SliderRow {
            visible: root.customPreset
            row: "blue"; icon: "󰈊"; label: "BLUE GAIN"
            value: root.blue
            onPicked: function(v) { root.setBlue(v) }
          }

          PanelSeparator { foreground: root.bar.foreground }

          ChoiceRow {
            row: "input"; icon: "󰕩"; label: "INPUT SOURCE"
            options: Model.INPUTS; columns: 4
            value: root.input; cursorValue: root.inputCursor
            onPicked: function(v) { root.setInput(v) }
          }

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
              onClicked: root.pressPower()
            }
          }
        }

        Item { width: parent.width; height: Style.space(4) }
      }
    }
  }

  component SliderRow: Column {
    id: sr
    property string row
    property string icon
    property string label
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
      implicitHeight: header.implicitHeight
      PanelSectionHeader {
        id: header
        text: sr.icon + "  " + sr.label
        foreground: root.bar.foreground
        fontFamily: root.bar.fontFamily
        anchors.left: parent.left
        anchors.verticalCenter: parent.verticalCenter
      }
      Text {
        text: sr.valueText
        color: Qt.darker(root.bar.foreground, 1.4)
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
        minimum: sr.minimum
        maximum: sr.maximum
        step: 1
        integer: true
        tickCount: sr.ticks
        value: sr.value
        // Instant: every move is written; the queue drops superseded values.
        onMoved: function(v) { if (Math.round(v) !== sr.value) sr.picked(Math.round(v)) }
        onReleased: function(v) { if (Math.round(v) !== sr.value) sr.picked(Math.round(v)) }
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
    property var options: []
    property int columns: 4
    property var value
    property var cursorValue
    signal picked(var v)

    width: parent ? parent.width : 0
    spacing: Style.space(6)

    PanelSectionHeader {
      text: cr.icon + "  " + cr.label
      foreground: root.bar.foreground
      fontFamily: root.bar.fontFamily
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
            hasCursor: root.cursorActive && root.cursorRow === cr.row
                       && cr.cursorValue === modelData.value && cr.cursorValue !== cr.value
            onClicked: cr.picked(modelData.value)
          }
        }
      }
    }
  }
}
