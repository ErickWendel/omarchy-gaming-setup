import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io
import qs.Commons
import qs.Ui

// Prompter screen: turns the Elgato Prompter (a DisplayLink USB monitor) off
// and on through omarchy-prompter-screen (components/prompter). Hidden while
// the Prompter is not plugged in. It asks for the state when monitors change,
// not on a timer.
BarWidget {
  id: root
  moduleName: "erickwendel.prompter"
  implicitWidth: visible ? button.implicitWidth : 0
  implicitHeight: button.implicitHeight
  visible: screenState !== "absent"

  // on, off or absent, as omarchy-prompter-screen status prints it.
  property string screenState: "absent"

  function refresh() { if (!statusProc.running) statusProc.running = true }

  Translations { id: strings; directory: Qt.resolvedUrl("i18n") }

  Process {
    id: statusProc
    command: ["omarchy-prompter-screen", "status"]
    stdout: StdioCollector {
      onStreamFinished: {
        var value = text.trim()
        root.screenState = (value === "on" || value === "off") ? value : "absent"
      }
    }
  }

  Process {
    id: toggleProc
    command: ["omarchy-prompter-screen", "toggle"]
    onExited: root.refresh()
  }

  // A plugged-in, removed, enabled or disabled output shows up as a monitor
  // event; a short delay lets Hyprland finish before asking.
  Timer { id: settle; interval: 500; onTriggered: root.refresh() }
  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event ? String(event.name) : ""
      if (name.indexOf("monitor") === 0 || name === "configreloaded") settle.restart()
    }
  }
  Component.onCompleted: refresh()

  WidgetButton {
    id: button
    anchors.fill: parent
    bar: root.bar
    // 󰍹 monitor, 󰶐 monitor off
    text: root.screenState === "off" ? "󰶐" : "󰍹"
    opacity: root.screenState === "off" ? 0.6 : 1
    tooltipText: root.screenState === "off" ? strings.t("tooltip.off") : strings.t("tooltip.on")
    onPressed: function(mouseButton) {
      if (!toggleProc.running) toggleProc.running = true
    }
  }
}
