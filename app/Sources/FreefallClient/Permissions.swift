import AVFoundation
import ApplicationServices
import CoreGraphics

/// The three macOS permissions OpenSkydive needs. The `...Granted` checks
/// never prompt; the `request...` calls show the system dialog the first time
/// and afterwards only report the current answer, because macOS asks once.
public enum Permissions {
    public static var microphoneStatus: AVAuthorizationStatus { AVCaptureDevice.authorizationStatus(for: .audio) }
    public static var microphoneGranted: Bool { microphoneStatus == .authorized }
    public static var screenRecordingGranted: Bool { CGPreflightScreenCaptureAccess() }
    public static var accessibilityGranted: Bool { AXIsProcessTrusted() }

    /// Returns at once when the user already answered.
    public static func requestMicrophoneAccess() async -> Bool {
        await AVCaptureDevice.requestAccess(for: .audio)
    }

    /// A new grant may only take effect after a relaunch.
    @discardableResult
    public static func requestScreenRecordingAccess() -> Bool { CGRequestScreenCaptureAccess() }

    /// Returns the current state; the user grants it later in System Settings.
    @discardableResult
    public static func requestAccessibilityAccess() -> Bool { AXPermission.check(prompt: true) }
}
