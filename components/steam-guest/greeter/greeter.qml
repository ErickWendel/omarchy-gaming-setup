import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd

// Managed by omarchy-gaming-setup (components/steam-guest). Installed beside
// links to the other files of Omarchy's default/splash/ui (Splash, Password,
// Layouts, SplashColors), which QML finds in its own folder.
//
// Omarchy's login screen (default/splash/ui/greeter.qml) signs in the one user
// greetd's configuration names. This copy can also sign in the Steam guest
// (OMARCHY_GREETER_GUEST): Esc on an empty field switches between the two, and
// the line under the field says who Enter signs in. Splash.qml handles every
// key and gives the shell only Esc (dismiss), so that is the switch. The guest
// has no password: PAM lets steam-only members in without asking.
ShellRoot {
  id: root

  readonly property string owner: Quickshell.env("OMARCHY_GREETER_USER") ?? ""
  readonly property string guest: Quickshell.env("OMARCHY_GREETER_GUEST") ?? ""
  property string user: owner
  readonly property bool guestSelected: guest !== "" && user === guest
  // Splash.qml shows it under the field.
  readonly property string message: guest === "" ? ""
    : guestSelected ? "Steam guest · Enter to sign in · Esc for " + owner
    : "Esc for the Steam guest"
  // default/splash/login-session, which autologin starts too.
  readonly property var session: ["/usr/share/omarchy/default/splash/login-session"]

  // password: the field. progress: while greetd checks it and starts the
  // session.
  property string phase: "password"
  readonly property Password password: Password {
    editable: root.phase === "password"
  }
  property real progress: 0
  property string pending: ""

  // The layouts default/splash/greeter exported, which Hyprland switches
  // between on a click or Shift+Tab (Splash.qml).
  readonly property Layouts layouts: Layouts {
    layout: Quickshell.env("OMARCHY_SPLASH_XKBLAYOUT") ?? ""
    variant: Quickshell.env("OMARCHY_SPLASH_XKBVARIANT") ?? ""
    onIndexChanged: {
      switchLayout.command = ["hyprctl", "switchxkblayout", "all", String(index)]
      switchLayout.running = true
    }
  }

  Process {
    id: switchLayout
  }

  readonly property var colors: theme.colors

  // Esc clears a typed password, as in Omarchy's; on an empty field it
  // switches between the owner and the guest.
  function dismiss() {
    if (password.text === "" && guest !== "") {
      user = guestSelected ? owner : guest
      password.failed = false
    } else {
      password.clear()
    }
  }

  function submit() {
    if (phase !== "password") return
    pending = password.take()
    phase = "progress"
    fakeProgress.restart()
    Greetd.createSession(user)
  }

  function showPointer() {
    pointerOn.running = true
  }

  Process {
    id: pointerOn
    command: ["hyprctl", "eval", "hl.config({ cursor = { invisible = false } })"]
  }

  function refuse() {
    pending = ""
    password.failed = true
    phase = "password"
    fakeProgress.stop()
    progress = 0
  }

  Connections {
    target: Greetd

    function onAuthMessage(message, error, responseRequired, echoResponse) {
      if (!responseRequired) return
      // PAM asks for the password once. Anything it asks after that (a new
      // password for an expired one, say) has no answer here.
      if (root.pending === "") {
        Greetd.cancelSession()
        root.refuse()
        return
      }
      Greetd.respond(root.pending)
      root.pending = ""
    }

    function onReadyToLaunch() {
      Greetd.launch(root.session, [], true)
    }

    function onAuthFailure(message) {
      root.refuse()
    }

    function onError(error) {
      console.warn("greetd:", error)
      root.refuse()
    }
  }

  SplashColors {
    id: theme
    path: "/var/lib/omarchy/login/colors"
  }

  NumberAnimation {
    id: fakeProgress
    target: root
    property: "progress"
    from: 0
    to: 0.7
    duration: 15000
    easing.type: Easing.OutQuad
  }

  Variants {
    model: Quickshell.screens

    Splash {
      required property var modelData
      screen: modelData
      shell: root
    }
  }
}
