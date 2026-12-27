import QtQuick
import Quickshell
import Quickshell.Io

Scope {
    id: root
    required property var extension

    readonly property string installerPath: root.extension.resolve("scripts/install-music-downloader.py")

    Component.onCompleted: autoloadProc.running = true

    // Only re-applies hooks when the user has already clicked "Install into ii Music"
    // (creating ~/.local/share/ii/music-downloader/enabled) and an ii update reset them.
    Process {
        id: autoloadProc
        command: ["python3", root.installerPath, "--autoload"]
        stdout: StdioCollector { id: autoloadOut }
        stderr: StdioCollector { id: autoloadErr }
        onExited: exitCode => {
            if (exitCode !== 0) {
                const detail = (autoloadErr.text || autoloadOut.text).trim();
                console.warn("[MusicDownloader] Autoload exited with code " + exitCode + (detail ? ": " + detail : ""));
            }
        }
    }
}
