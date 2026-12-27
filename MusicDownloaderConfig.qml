import Quickshell.Io

JsonAdapter {
    property bool configured: false
    property string path: ""
    property string mediaType: "audio" // "audio" | "video"
    property string audioFormat: "mp3" // "mp3" | "m4a" | "opus" | "ogg" | "flac" | "best"
    property int audioBitrate: 320 // 0 (best/auto) | 320 | 192 | 128
    property int videoResolution: 720 // 480 | 720 | 1080 | 1440 | 2160 | 0 (best)
    property string organization: "subfolder" // "subfolder" | "flat"
    property bool writeM3u: false
    property bool embedMetadata: true
    property bool embedCoverArt: true
}
