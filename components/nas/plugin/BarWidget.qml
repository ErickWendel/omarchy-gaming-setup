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
      if (s === "mounted") return strings.t("state.mounted")
      if (s === "unreachable") return strings.t("state.unreachable")
      return strings.t("state.idle.client")
    }
    return strings.t("title.none")
  }
  readonly property string titleText: info.role === "server" ? strings.t("title.server")
    : info.role === "client" ? strings.t("title.client") : strings.t("title.none")

  // Detail rows shared by the tooltip and the popup card.
  readonly property var rows: {
    var r = []
    if (info.role === "server") {
      if ((info.clients || []).length) r.push(strings.t("row.clients").arg(plain(info.clients.join(", "))))
      r.push(strings.t("row.laptop").arg(plain(info.laptop)))
      r.push(strings.t("row.rate.server").arg(speed(info.rate)))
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
    // 󰣳 nas, 󰌙 lan disconnected
    text: (root.info.state === "unreachable" ? "󰌙" : "󰣳")
      + (Number(root.info.rate || 0) >= 102400 ? " " + root.speed(root.info.rate) : "")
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

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(300))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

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
