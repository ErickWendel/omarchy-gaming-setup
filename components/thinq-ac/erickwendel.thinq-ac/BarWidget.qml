import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// LG air conditioner: shows the mode and target temperature in the bar and
// opens a card to turn it on or off and set temperature, mode and fan. All
// talking to LG goes through omarchy-thinq (components/thinq-ac), which uses
// LG's ThinQ Connect cloud API. The state is read once every two minutes,
// when the card opens, and a few seconds after each change.
BarWidget {
  id: root
  moduleName: "erickwendel.thinq-ac"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // What omarchy-thinq status last reported.
  property bool configured: true
  property bool reachable: false
  property bool loaded: false
  property string errorText: ""
  property string acName: ""
  property bool powerOn: false
  property string acMode: ""
  property var modes: []
  property string fanSpeed: ""
  property var fanSpeeds: []
  property real roomTemp: NaN
  property real targetTemp: NaN
  property real minTemp: NaN
  property real maxTemp: NaN
  property real tempStep: 1
  property string unit: "C"
  // true/false, or null when this AC has no such switch.
  property var ecoOn: null
  property var swingOn: null
  // Jet comes from LG's private API (omarchy-thinq private-login); null when
  // that is not set up or not answering, and it only applies in Cool.
  property var jetOn: null

  property bool popupOpen: false
  // Commands wait here while another one runs; a temperature waits for the
  // clicks to stop so several presses of + send one request.
  property var queue: []
  property real pendingTarget: NaN

  readonly property bool busy: controlProc.running || queue.length > 0 || !isNaN(pendingTarget)
  readonly property bool canControl: configured && reachable && powerOn
  readonly property var modeIcons: ({
    "COOL": "󰜗", "HEAT": "󰈸", "AUTO": "󰁪", "AIR_DRY": "󰖎", "FAN": "󰈐",
    "ENERGY_SAVING": "󰌪", "AIR_CLEAN": "󰖝"
  })
  readonly property var fanIcons: ({
    "LOW": "󱑲", "SLOW": "󱑲", "SLOW_LOW": "󱑲", "LOW_MID": "󱑲",
    "MID": "󱑳", "MID_HIGH": "󱑳",
    "HIGH": "󱑴", "HIGH_POWER": "󱑴", "POWER": "󱑴", "AUTO": "󱜝", "NATURE": "󰖝"
  })

  function close() { popupOpen = false }
  // Text from LG (the AC's name, error codes) reaches tooltips that may read
  // markup, so markup characters are dropped and the length is capped.
  function plain(value, limit) { return String(value || "").replace(/[<>&"']/g, "").slice(0, limit || 40) }
  function refresh() { if (!statusProc.running) statusProc.running = true }

  function formatTemp(value) {
    if (isNaN(value)) return "–"
    var decimals = Math.round(value) === value ? 0 : 1
    return strings.t("temp").arg(Commons.I18n.formatNumber(value, decimals))
  }
  function modeLabel(value) {
    var key = "mode." + value
    var label = strings.t(key)
    return label === key ? value : label
  }
  function fanLabel(value) {
    var key = "fan." + value
    var label = strings.t(key)
    return label === key ? value : label
  }

  function applyStatus(text) {
    var data
    try { data = JSON.parse(text) } catch (e) { data = null }
    if (!data || typeof data !== "object") {
      reachable = false
      errorText = strings.t("error.helper")
      return
    }
    configured = data.configured !== false
    reachable = data.ok === true
    loaded = true
    if (!reachable) {
      errorText = configured ? strings.t("error.api").arg(plain(data.error, 32)) : ""
      return
    }
    errorText = ""
    acName = plain(data.name, 40)
    powerOn = data.power === true
    acMode = String(data.mode || "")
    modes = Array.isArray(data.modes) ? data.modes : []
    fanSpeed = String(data.fan || "")
    fanSpeeds = Array.isArray(data.fans) ? data.fans : []
    roomTemp = typeof data.current === "number" ? data.current : NaN
    if (isNaN(pendingTarget)) targetTemp = typeof data.target === "number" ? data.target : NaN
    minTemp = typeof data.min === "number" ? data.min : NaN
    maxTemp = typeof data.max === "number" ? data.max : NaN
    tempStep = typeof data.step === "number" && data.step > 0 ? data.step : 1
    unit = data.unit === "F" ? "F" : "C"
    ecoOn = typeof data.eco === "boolean" ? data.eco : null
    swingOn = typeof data.swing === "boolean" ? data.swing : null
    jetOn = typeof data.jet === "boolean" ? data.jet : null
  }

  // Each command is [what, value]; only values the card offers are sent, and
  // the helper checks them again against the AC's profile.
  function send(what, value) {
    queue = queue.concat([[what, String(value)]])
    runNext()
  }
  function runNext() {
    if (controlProc.running || queue.length === 0) return
    var next = queue[0]
    queue = queue.slice(1)
    controlProc.command = ["omarchy-thinq", next[0], next[1]]
    controlProc.running = true
  }

  function setPower(on) {
    powerOn = on
    send("power", on ? "on" : "off")
  }
  function setMode(value) {
    acMode = value
    send("mode", value)
  }
  function setFan(value) {
    fanSpeed = value
    send("fan", value)
  }
  function setSwitch(what, on) {
    if (what === "eco") ecoOn = on
    else if (what === "jet") jetOn = on
    else swingOn = on
    send(what, on ? "on" : "off")
  }
  function nudgeTemp(direction) {
    var base = !isNaN(pendingTarget) ? pendingTarget : targetTemp
    if (isNaN(base)) return
    var next = base + direction * tempStep
    if (!isNaN(minTemp)) next = Math.max(minTemp, next)
    if (!isNaN(maxTemp)) next = Math.min(maxTemp, next)
    pendingTarget = next
    targetTemp = next
    tempDebounce.restart()
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: statusProc
    command: ["omarchy-thinq", "status"]
    stdout: StdioCollector { onStreamFinished: root.applyStatus(text) }
  }

  Process {
    id: controlProc
    stdout: StdioCollector {
      onStreamFinished: {
        var data
        try { data = JSON.parse(text) } catch (e) { data = null }
        if (!data || data.ok !== true)
          root.errorText = strings.t("error.control").arg(root.plain(data && data.error ? data.error : "", 32))
      }
    }
    onExited: {
      if (root.queue.length > 0) root.runNext()
      else settle.restart()
    }
  }

  Timer {
    id: tempDebounce
    interval: 700
    onTriggered: {
      if (isNaN(root.pendingTarget)) return
      var value = root.pendingTarget
      root.pendingTarget = NaN
      root.send("temp", value)
    }
  }
  // The AC reports a change a moment after it takes it.
  Timer { id: settle; interval: 3000; onTriggered: root.refresh() }
  Timer {
    interval: 120000
    running: root.configured
    repeat: true
    onTriggered: root.refresh()
  }
  Component.onCompleted: refresh()
  onPopupOpenChanged: if (popupOpen) refresh()

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    text: {
      if (!root.configured || !root.reachable || !root.powerOn) return "󰀛"
      var icon = root.modeIcons[root.acMode] || "󰀛"
      return isNaN(root.targetTemp) ? icon : icon + " " + root.formatTemp(root.targetTemp)
    }
    opacity: root.configured && root.reachable && root.powerOn ? 1 : 0.6
    tooltipText: {
      if (!root.configured) return strings.t("tooltip.setup")
      if (!root.loaded) return strings.t("tooltip.loading")
      if (!root.reachable) return root.errorText
      if (!root.powerOn) return strings.t("tooltip.off").arg(root.acName).arg(root.formatTemp(root.roomTemp))
      return strings.t("tooltip.on").arg(root.acName).arg(root.modeLabel(root.acMode))
        .arg(root.formatTemp(root.targetTemp)).arg(root.formatTemp(root.roomTemp))
    }
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton && root.configured && root.reachable) root.setPower(!root.powerOn)
      else root.popupOpen = !root.popupOpen
    }
  }

  // A labelled on/off row for the card, hidden when the AC lacks the switch.
  component SwitchRow: Item {
    id: switchRow
    property string icon: ""
    property string label: ""
    property var value: null
    signal flipped()
    width: parent ? parent.width : 0
    height: Math.max(rowLabel.implicitHeight, rowSwitch.implicitHeight)
    visible: root.reachable && value !== null
    opacity: root.canControl ? 1 : 0.5

    Text {
      id: rowLabel
      anchors.left: parent.left
      anchors.right: rowSwitch.left
      anchors.rightMargin: Style.space(8)
      anchors.verticalCenter: parent.verticalCenter
      textFormat: Text.PlainText
      color: Commons.Color.popups.text
      font.family: Style.font.family
      font.pixelSize: Style.font.body
      elide: Text.ElideRight
      text: switchRow.icon + "  " + switchRow.label
    }
    ToggleSwitch {
      id: rowSwitch
      anchors.right: parent.right
      anchors.verticalCenter: parent.verticalCenter
      interactive: root.canControl
      checked: switchRow.value === true
      busy: controlProc.running
      onToggled: switchRow.flipped()
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    elide: Text.ElideRight
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(360))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(10)

      Item {
        width: parent.width
        height: Math.max(titleColumn.implicitHeight, powerSwitch.implicitHeight)

        Column {
          id: titleColumn
          anchors.left: parent.left
          anchors.right: powerSwitch.left
          anchors.rightMargin: Style.space(8)
          anchors.verticalCenter: parent.verticalCenter
          spacing: Style.space(2)

          Label {
            width: parent.width
            text: root.acName || strings.t("title")
            font.pixelSize: Style.font.title
            font.bold: true
          }
          Label {
            width: parent.width
            visible: root.reachable
            opacity: 0.7
            font.pixelSize: Style.font.bodySmall
            text: strings.t("room").arg(root.formatTemp(root.roomTemp))
          }
        }

        ToggleSwitch {
          id: powerSwitch
          anchors.right: parent.right
          anchors.verticalCenter: parent.verticalCenter
          visible: root.configured && root.reachable
          checked: root.powerOn
          busy: controlProc.running
          onToggled: root.setPower(!root.powerOn)
        }
      }

      Label {
        width: parent.width
        visible: !root.configured
        wrapMode: Text.WordWrap
        text: strings.t("setup.body")
      }
      Button {
        visible: !root.configured
        bordered: true
        iconText: "󰢻"
        text: strings.t("setup.button")
        onClicked: {
          root.close()
          root.bar.run("omarchy-launch-floating-terminal-with-presentation omarchy-thinq setup")
        }
      }

      Label {
        width: parent.width
        visible: root.errorText !== ""
        wrapMode: Text.WordWrap
        color: Commons.Color.urgent
        text: root.errorText
      }

      Item {
        width: parent.width
        height: tempRow.implicitHeight
        visible: root.reachable
        opacity: root.canControl ? 1 : 0.5

        Row {
          id: tempRow
          anchors.horizontalCenter: parent.horizontalCenter
          spacing: Style.space(16)

          Button {
            anchors.verticalCenter: parent.verticalCenter
            bordered: true
            iconText: "󰍴"
            enabled: root.canControl && (isNaN(root.minTemp) || root.targetTemp > root.minTemp)
            tooltipText: strings.t("temp.down")
            onClicked: root.nudgeTemp(-1)
          }
          Label {
            anchors.verticalCenter: parent.verticalCenter
            font.pixelSize: Style.font.displayLarge
            font.bold: true
            text: root.formatTemp(root.targetTemp)
          }
          Button {
            anchors.verticalCenter: parent.verticalCenter
            bordered: true
            iconText: "󰐕"
            enabled: root.canControl && (isNaN(root.maxTemp) || root.targetTemp < root.maxTemp)
            tooltipText: strings.t("temp.up")
            onClicked: root.nudgeTemp(1)
          }
        }
      }

      Label {
        visible: root.reachable && root.modes.length > 0
        opacity: 0.7
        font.pixelSize: Style.font.bodySmall
        text: strings.t("section.mode")
      }
      // One row of equal-width chips that fills the card, so it never wraps.
      Row {
        id: modesRow
        width: parent.width
        spacing: Style.space(6)
        visible: root.reachable && root.modes.length > 0
        opacity: root.canControl ? 1 : 0.5

        Repeater {
          model: root.modes
          delegate: Button {
            required property var modelData
            width: (modesRow.width - modesRow.spacing * (root.modes.length - 1)) / Math.max(1, root.modes.length)
            horizontalPadding: Style.space(6)
            bordered: true
            enabled: root.canControl
            selected: modelData === root.acMode
            iconText: root.modeIcons[modelData] || ""
            text: root.modeLabel(modelData)
            onClicked: if (modelData !== root.acMode) root.setMode(modelData)
          }
        }
      }

      Label {
        visible: root.reachable && root.fanSpeeds.length > 0
        opacity: 0.7
        font.pixelSize: Style.font.bodySmall
        text: strings.t("section.fan")
      }
      // One row of equal-width chips that fills the card, so it never wraps.
      Row {
        id: fanSpeedsRow
        width: parent.width
        spacing: Style.space(6)
        visible: root.reachable && root.fanSpeeds.length > 0
        opacity: root.canControl ? 1 : 0.5

        Repeater {
          model: root.fanSpeeds
          delegate: Button {
            required property var modelData
            width: (fanSpeedsRow.width - fanSpeedsRow.spacing * (root.fanSpeeds.length - 1)) / Math.max(1, root.fanSpeeds.length)
            horizontalPadding: Style.space(6)
            bordered: true
            enabled: root.canControl
            selected: modelData === root.fanSpeed
            iconText: root.fanIcons[modelData] || ""
            text: root.fanLabel(modelData)
            onClicked: if (modelData !== root.fanSpeed) root.setFan(modelData)
          }
        }
      }

      SwitchRow {
        icon: "󰖝"
        label: strings.t("switch.jet")
        value: root.acMode === "COOL" ? root.jetOn : null
        onFlipped: root.setSwitch("jet", !root.jetOn)
      }
      SwitchRow {
        icon: "󰌪"
        label: strings.t("switch.eco")
        value: root.ecoOn
        onFlipped: root.setSwitch("eco", !root.ecoOn)
      }
      SwitchRow {
        icon: "󰹹"
        label: strings.t("switch.swing")
        value: root.swingOn
        onFlipped: root.setSwitch("swing", !root.swingOn)
      }
    }
  }
}
