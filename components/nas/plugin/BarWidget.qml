import QtQuick
import Quickshell
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Games share: the desktop's games disk shared with the laptop over NFS.
// Polls omarchy-nas-status (components/nas) every few seconds.
BarWidget {
  id: root
  moduleName: "erickwendel.games-share"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // Last report from omarchy-nas-status; see that script for the fields.
  property var info: ({ role: "none", state: "off" })
  property bool popupOpen: false
  property int pollMs: popupOpen ? 2000 : 4000

  function close() { popupOpen = false }

  // Tooltip text goes into an Omarchy component that may render rich text:
  // keep markup characters out of anything that came from the system.
  function plain(value) { return String(value === undefined ? "" : value).replace(/[<>&]/g, "") }

  function speed(bytes) {
    var b = Number(bytes || 0)
    if (b >= 1048576) return strings.t("unit.mbps").arg(Commons.I18n.formatNumber(b / 1048576, 1))
    if (b >= 1024) return strings.t("unit.kbps").arg(Commons.I18n.formatNumber(b / 1024, 0))
    return strings.t("unit.bps").arg(Commons.I18n.formatNumber(b, 0))
  }
  function gb(bytes) { return strings.t("unit.gb").arg(Commons.I18n.formatNumber(Number(bytes || 0) / 1073741824, 0)) }

  readonly property string stateText: {
    var s = info.state
    if (info.role === "server") return s === "serving" ? strings.t("state.serving") : strings.t("state.idle.server")
    if (info.role === "client") {
      if (s === "travel") return strings.t("state.travel")
      if (s === "mounted") return strings.t("state.mounted")
      if (s === "unreachable") return strings.t("state.unreachable")
      return strings.t("state.idle.client")
    }
    return strings.t("title.none")
  }
  readonly property string titleText: info.role === "server" ? strings.t("title.server")
    : info.role === "client" ? strings.t("title.client") : strings.t("title.none")

  // Games downloaded to the laptop (omarchy-nas-offline). On the desktop only
  // the names the laptop reported; the controls are on the laptop.
  readonly property var offline: info.offline || null
  readonly property bool manages: info.role === "client" && offline !== null
  // Everything but Travel mode and Cancel needs the desktop.
  readonly property bool atHome: manages && offline.reachable === true && offline.mode === "home"
  // Away from the desktop, only what can be played: the games on the laptop.
  readonly property var games: !manages ? []
    : (offline.games || []).filter(function(g) { return offline.mode !== "travel" || g.ready })
  readonly property var job: manages ? (offline.job || null) : null
  property string confirming: ""
  onPopupOpenChanged: { confirming = ""; search.text = "" }

  // The games whose name or console has every word typed in the search field.
  function folded(text) { return String(text || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase() }
  readonly property var shownGames: {
    var words = folded(search.text).split(/\s+/).filter(function(w) { return w !== "" })
    if (!words.length) return games
    return games.filter(function(g) {
      var text = folded(g.name + " " + (g.console || ""))
      return words.every(function(w) { return text.indexOf(w) >= 0 })
    })
  }

  // Downloads just clicked: shown as scheduled until the service says so itself.
  property var clicked: ({})
  function stateOf(game) {
    var fresh = Date.now() - (clicked[game.key] || 0) < 8000
    return fresh && (game.state === "remote" || game.state === "paused") ? "queued" : game.state
  }

  function act(args) {
    confirming = ""
    var next = Object.assign({}, clicked)
    if (args[0] === "download") next[args[1]] = Date.now()
    else delete next[args[1]]
    clicked = next
    Quickshell.execDetached(["omarchy-nas-offline"].concat(args))
  }
  function size(bytes) {
    var b = Number(bytes || 0)
    if (b >= 1073741824) return strings.t("unit.gb").arg(Commons.I18n.formatNumber(b / 1073741824, b < 10737418240 ? 1 : 0))
    return strings.t("unit.mb").arg(Commons.I18n.formatNumber(b / 1048576, b < 10485760 ? 1 : 0))
  }
  // What to show for the running copy: its speed and, once known, the time left.
  function pace(job) {
    if (job.eta === undefined || job.eta === null) return speed(job.rate)
    var minutes = Math.ceil(job.eta / 60)
    var left = job.eta < 60 ? strings.t("eta.soon")
      : minutes < 60 ? strings.t("eta.minutes").arg(minutes)
      : strings.t("eta.hours").arg(Math.floor(minutes / 60)).arg(minutes % 60)
    return speed(job.rate) + ", " + left
  }
  function when(seconds) { return seconds ? Qt.formatDateTime(new Date(seconds * 1000), "d MMM hh:mm") : "?" }

  // Detail rows shared by the tooltip and the popup card.
  readonly property var rows: {
    var r = []
    if (info.role === "server") {
      if ((info.clients || []).length) r.push(strings.t("row.clients").arg(plain(info.clients.join(", "))))
      r.push(strings.t("row.laptop").arg(plain(info.laptop)))
      r.push(strings.t("row.rate.server").arg(speed(info.rate)))
      var held = ((info.offline || {}).games || []).map(function(g) { return plain(g.name) })
      if (held.length) r.push(strings.t("row.laptop.games").arg(held.join(", ")))
      r.push(info.sleep_blocked ? strings.t("row.sleep.blocked") : strings.t("row.sleep.free"))
    } else if (info.role === "client") {
      if ((info.mounted || []).length) r.push(strings.t("row.mounted").arg(plain(info.mounted.join(", "))))
      r.push(strings.t("row.rate.client").arg(speed(info.rate)))
      if (info.game) {
        var g = info.game
        var mb = strings.t("unit.mb").arg(Commons.I18n.formatNumber(Number(g.read || 0) / 1048576, 0))
        if (g.loading) r.push(strings.t("row.game.loading").arg(plain(g.name)).arg(mb).arg(Commons.I18n.formatNumber(g.elapsed, 0)))
        else if (g.load_seconds === null || g.load_seconds === undefined) r.push(strings.t("row.game.running").arg(plain(g.name)).arg(mb))
        else r.push(strings.t("row.game.loaded").arg(plain(g.name)).arg(Commons.I18n.formatNumber(g.load_seconds, 0)).arg(mb))
      }
      if (info.cache && info.cache.total) r.push(strings.t("row.cache").arg(gb(info.cache.used)).arg(gb(info.cache.total)))
    }
    if (info.wifi_mbps) r.push(strings.t("row.wifi").arg(Commons.I18n.formatNumber(info.wifi_mbps, 0)))
    return r
  }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: statusProc
    command: ["omarchy-nas-status"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        try { root.info = JSON.parse(text) } catch (e) { root.info = { role: "none", state: "off" } }
      }
    }
  }

  Timer {
    interval: root.pollMs
    running: true
    repeat: true
    triggeredOnStart: true
    onTriggered: if (!statusProc.running) statusProc.running = true
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // 󰣳 nas, 󰌙 lan disconnected, 󰀝 airplane, 󰇚 download
    text: (root.info.state === "travel" ? "󰣳 󰀝" : root.info.state === "unreachable" ? "󰌙" : "󰣳")
      + (root.job ? " 󰇚" : "") + (Number(root.info.rate || 0) >= 102400 ? " " + root.speed(root.info.rate) : "")
    active: root.info.state === "unreachable"
    tooltipText: root.plain(root.titleText + ": " + root.stateText)
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        Quickshell.execDetached(["xdg-open", String(root.info.dashboard || "http://localhost:19999")])
      } else {
        root.popupOpen = !root.popupOpen
      }
    }
  }

  component Label: Text {
    textFormat: Text.PlainText
    color: Commons.Color.popups.text
    font.family: Style.font.family
    font.pixelSize: Style.font.body
    wrapMode: Text.Wrap
  }

  component GameRow: Column {
    id: row
    required property var modelData
    readonly property string key: modelData.key
    readonly property string shownState: root.stateOf(modelData)
    readonly property bool working: root.job !== null && root.job.key === key
    width: parent ? parent.width : 0
    spacing: Style.space(4)

    Item {
      width: parent.width
      height: Math.max(names.implicitHeight, actions.implicitHeight)

      Column {
        id: names
        anchors.left: parent.left
        anchors.right: actions.left
        anchors.rightMargin: Style.space(8)
        anchors.verticalCenter: parent.verticalCenter
        Label { width: parent.width; wrapMode: Text.NoWrap; elide: Text.ElideRight; text: row.modelData.name }
        Label {
          width: parent.width
          opacity: 0.7
          font.pixelSize: Style.font.bodySmall
          text: (row.modelData.console ? row.modelData.console + ", " : "")
            + strings.t("game." + row.shownState).arg(root.size(row.modelData.size))
        }
      }
      Row {
        id: actions
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        spacing: Style.space(6)
        Button {
          visible: root.atHome && (row.shownState === "remote" || row.shownState === "paused")
          bordered: true
          text: strings.t(row.shownState === "paused" ? "action.resume" : "action.download")
          onClicked: root.act(["download", row.key])
        }
        Button {
          visible: !row.modelData.ready && (row.working || row.shownState === "queued")
          bordered: true
          text: strings.t("action.cancel")
          onClicked: root.act(["cancel", row.key])
        }
        Button {
          visible: root.atHome && !row.working
            && ["synced", "paused", "error"].indexOf(row.shownState) >= 0
          bordered: true
          active: root.confirming === row.key
          text: strings.t(root.confirming === row.key ? "action.confirm" : "action.remove")
          onClicked: { if (root.confirming === row.key) root.act(["remove", row.key]); else root.confirming = row.key }
        }
        Button {
          visible: root.atHome && row.shownState === "laptop" && !row.working
          bordered: true
          text: strings.t("action.copy")
          onClicked: root.act(["copy-to-pc", row.key])
        }
      }
    }
    Label {
      width: parent.width
      visible: row.modelData.note !== ""
      opacity: 0.7
      font.pixelSize: Style.font.bodySmall
      text: row.modelData.note
    }
    Label {
      width: parent.width
      visible: row.modelData.saves !== null || row.modelData.conflict
      color: Commons.Color.urgent
      font.pixelSize: Style.font.bodySmall
      text: row.modelData.saves
        ? strings.t("ask.saves").arg(root.when(row.modelData.saves.pc)).arg(root.when(row.modelData.saves.laptop))
        : strings.t("ask.files")
    }
    Row {
      visible: root.atHome && (row.modelData.saves !== null || row.modelData.conflict)
      spacing: Style.space(6)
      Button { bordered: true; text: strings.t("action.pc"); onClicked: root.act(["resolve", row.key, "pc"]) }
      Button { bordered: true; text: strings.t("action.laptop"); onClicked: root.act(["resolve", row.key, "laptop"]) }
    }
    Label {
      width: parent.width
      visible: row.modelData.deleted > 0
      font.pixelSize: Style.font.bodySmall
      text: strings.t("ask.deleted").arg(row.modelData.deleted)
    }
    Row {
      visible: root.atHome && (row.modelData.deleted > 0)
      spacing: Style.space(6)
      Button { bordered: true; text: strings.t("action.delete"); onClicked: root.act(["deletions", row.key, "apply"]) }
      Button { bordered: true; text: strings.t("action.keep"); onClicked: root.act(["deletions", row.key, "keep"]) }
    }
  }

  // KeyboardPanel, not PopupCard: only this one can be typed in.
  KeyboardPanel {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    focusTarget: root.manages ? search : keys
    contentWidth: popup.fittedContentWidth(Style.space(root.manages ? 420 : 300))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    PanelKeyCatcher {
      id: keys
      anchors.fill: parent
      blocked: search.activeFocus
      onCloseRequested: root.close()

      Column {
        id: column
        width: parent.width
        spacing: Style.space(6)

        Text {
          textFormat: Text.PlainText
          text: root.titleText
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.subtitle
          font.bold: true
        }
        Text {
          textFormat: Text.PlainText
          text: root.stateText
          color: Commons.Color.popups.text
          font.family: Style.font.family
          font.pixelSize: Style.font.body
        }
        Item {
          width: parent.width
          height: travelSwitch.implicitHeight
          visible: root.manages
          Label {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            text: strings.t(root.manages && root.offline.switching === true ? "travel.switching" : "travel.label")
          }
          ToggleSwitch {
            id: travelSwitch
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            busy: root.manages && root.offline.switching === true
            checked: root.manages && root.offline.mode === "travel"
            onToggled: root.act(["travel", root.offline.mode === "travel" ? "off" : "on"])
          }
        }
        Label {
          width: parent.width
          visible: root.manages && root.offline.pc_off === true
          color: Commons.Color.urgent
          text: strings.t("travel.off.home")
        }
        Repeater {
          model: root.rows
          delegate: Text {
            required property string modelData
            width: column.width
            wrapMode: Text.Wrap
            textFormat: Text.PlainText
            text: modelData
            color: Commons.Color.popups.text
            opacity: 0.85
            font.family: Style.font.family
            font.pixelSize: Style.font.body
          }
        }
        Label {
          width: parent.width
          visible: root.job !== null
          text: root.job ? strings.t(root.job.download ? "job.download" : "job.sync").arg(root.job.name)
            .arg(root.size(root.job.done)).arg(root.size(root.job.total)).arg(root.pace(root.job)) : ""
        }
        Rectangle {
          width: parent.width
          height: Style.space(4)
          radius: height / 2
          visible: root.job !== null
          color: Qt.alpha(Commons.Color.popups.text, 0.2)
          Rectangle {
            height: parent.height
            radius: parent.radius
            width: root.job && root.job.total > 0 ? parent.width * Math.min(1, root.job.done / root.job.total) : 0
            color: Commons.Color.accent
          }
        }
        Label {
          visible: root.manages
          font.bold: true
          text: strings.t("games.title")
        }
        Label {
          visible: root.manages
          opacity: 0.7
          font.pixelSize: Style.font.bodySmall
          text: root.manages ? strings.t("games.space").arg(root.size(root.offline.available)) : ""
        }
        TextField {
          id: search
          width: parent.width
          visible: root.manages
          foreground: Commons.Color.popups.text
          placeholderText: strings.t("games.search")
          onTextChanged: root.confirming = ""
          Keys.onEscapePressed: { if (text !== "") text = ""; else root.close() }
        }
        Label {
          visible: root.games.length > 0 && root.shownGames.length === 0
          opacity: 0.7
          text: strings.t("games.none")
        }
        Flickable {
          width: parent.width
          height: Math.min(list.implicitHeight, Style.space(360))
          visible: root.shownGames.length > 0
          contentHeight: list.implicitHeight
          clip: true
          boundsBehavior: Flickable.StopAtBounds
          Column {
            id: list
            width: parent.width
            spacing: Style.space(10)
            Repeater { model: root.shownGames; delegate: GameRow {} }
          }
        }
        Text {
          textFormat: Text.PlainText
          text: strings.t("hint")
          color: Commons.Color.popups.text
          opacity: 0.6
          font.family: Style.font.family
          font.pixelSize: Style.font.caption
        }
      }
    }
  }
}
