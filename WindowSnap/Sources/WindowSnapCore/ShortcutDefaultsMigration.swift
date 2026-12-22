import Foundation

package struct ShortcutDefaultsMigration {
    package static let legacy: [String: String] = [
        "leftHalf": "cmd+shift+left", "rightHalf": "cmd+shift+right",
        "topHalf": "cmd+shift+up", "bottomHalf": "cmd+shift+down",
        "topLeft": "cmd+option+1", "topRight": "cmd+option+2",
        "bottomLeft": "cmd+option+3", "bottomRight": "cmd+option+4",
        "leftThird": "cmd+option+left", "rightThird": "cmd+option+right",
        "leftTwoThirds": "cmd+option+up", "rightTwoThirds": "cmd+option+down",
        "maximize": "cmd+shift+m", "center": "cmd+shift+c"
    ]

    package static let rectangleStyle: [String: String] = [
        "leftHalf": "ctrl+option+left", "rightHalf": "ctrl+option+right",
        "topHalf": "ctrl+option+up", "bottomHalf": "ctrl+option+down",
        "topLeft": "ctrl+option+u", "topRight": "ctrl+option+i",
        "bottomLeft": "ctrl+option+j", "bottomRight": "ctrl+option+k",
        "leftThird": "ctrl+option+d", "rightThird": "ctrl+option+g",
        "leftTwoThirds": "ctrl+option+e", "rightTwoThirds": "ctrl+option+t",
        "maximize": "ctrl+option+return", "center": "ctrl+option+c"
    ]

    package static func migrate(_ stored: [String: String]?, explicitlyKeptLegacy: Bool = false) -> [String: String] {
        guard !explicitlyKeptLegacy else { return stored ?? legacy }
        guard let stored else { return rectangleStyle }
        return stored == legacy ? rectangleStyle : stored
    }
}
