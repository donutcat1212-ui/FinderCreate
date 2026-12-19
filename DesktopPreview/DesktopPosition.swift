import Foundation
import CoreGraphics

enum DesktopPosition {
    // Finder owns icon layout. This request addresses only the file we just created.
    private static let script = """
    on run argv
        set {fileName, xText, yText} to argv
        set targetPoint to {xText as integer, yText as integer}
        tell application "Finder"
            with timeout of 4 seconds
                set layoutMode to arrangement of icon view options of window of desktop
                if layoutMode is not in {not arranged, snap to grid} then return
                set desktop position of item fileName of desktop to targetPoint
            end timeout
        end tell
    end run
    """

    static func place(_ file: URL, at point: CGPoint) {
        let name = file.lastPathComponent
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        process.arguments = ["-e", script, name, String(Int(point.x.rounded())), String(Int(point.y.rounded()))]
        process.standardOutput = FileHandle.nullDevice
        do {
            try process.run()
            process.waitUntilExit()
            if process.terminationStatus != 0 {
                fputs("File created. Check Automation permissions for Finder to position the icon.\n", stderr)
            }
        } catch {
            fputs("File created. Could not start the icon placement command.\n", stderr)
        }
    }
}
