import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Commons as Commons
import qs.Ui

// Stream Dock in the bar, like the macOS app's menu bar item. Left click shows
// or hides the Stream Dock window (hidden = in the special workspace
// "streamdock"), and starts the app if it is not running. Right click opens a
// menu. Everything goes through omarchy-stream-dock-ctl (components/stream-dock).
BarWidget {
  id: root
  moduleName: "erickwendel.stream-dock"
  implicitWidth: button.implicitWidth
  implicitHeight: button.implicitHeight

  // As omarchy-stream-dock-ctl status prints it.
  property var info: ({ running: false, hidden: false, connected: false })
  property bool popupOpen: false

  function close() { popupOpen = false }
  function refresh() { if (!statusProc.running) statusProc.running = true }
  function ctl(action) {
    Quickshell.execDetached(["omarchy-stream-dock-ctl", action])
    settle.restart()
  }

  readonly property string stateText: !info.running ? strings.t("state.stopped")
    : info.connected ? strings.t("state.connected") : strings.t("state.disconnected")

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: statusProc
    command: ["omarchy-stream-dock-ctl", "status"]
    stdout: StdioCollector {
      onStreamFinished: {
        try {
          var s = JSON.parse(text)
          root.info = { running: s.running === true, hidden: s.hidden === true, connected: s.connected === true }
        } catch (e) {
          root.info = { running: false, hidden: false, connected: false }
        }
      }
    }
  }

  // Window moves and opens show up as Hyprland events; USB plugging does not,
  // so a slow timer catches the dock coming and going.
  Timer { id: settle; interval: 400; onTriggered: root.refresh() }
  Timer { interval: 5000; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.refresh() }
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      if (name === "openwindow" || name === "closewindow" || name === "movewindowv2") settle.restart()
    }
  }

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // 󰕰 view-grid, 󱇙 view-grid-outline
    text: root.info.running && root.info.connected ? "󰕰" : "󱇙"
    opacity: root.info.running ? 1 : 0.6
    tooltipText: strings.t("tooltip").arg(root.stateText)
    onPressed: function(mouseButton) {
      if (mouseButton === Qt.RightButton) {
        root.popupOpen = !root.popupOpen
      } else {
        root.popupOpen = false
        root.ctl("toggle")
      }
    }
  }

  PopupCard {
    id: popup
    anchorItem: root
    bar: root.bar
    owner: root
    open: root.popupOpen
    contentWidth: popup.fittedContentWidth(Style.space(240))
    contentHeight: popup.fittedContentHeight(column.implicitHeight)

    Column {
      id: column
      width: parent.width
      spacing: Style.space(4)

      Text {
        textFormat: Text.PlainText
        text: strings.t("title")
        color: Commons.Color.popups.text
        font.family: Style.font.family
        font.pixelSize: Style.font.subtitle
        font.bold: true
      }
      Text {
        textFormat: Text.PlainText
        text: root.stateText
        color: Commons.Color.popups.text
        opacity: 0.8
        font.family: Style.font.family
        font.pixelSize: Style.font.body
        bottomPadding: Style.space(4)
      }
      PopupMenuRow {
        width: column.width
        text: !root.info.running ? strings.t("menu.start")
          : root.info.hidden ? strings.t("menu.show") : strings.t("menu.hide")
        onTriggered: { root.close(); root.ctl(root.info.running && !root.info.hidden ? "hide" : "show") }
      }
      PopupMenuRow {
        width: column.width
        visible: root.info.running
        text: strings.t("menu.quit")
        onTriggered: { root.close(); root.ctl("quit") }
      }
    }
  }
}
