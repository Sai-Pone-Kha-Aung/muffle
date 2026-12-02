import Foundation

enum DriverInstallError: LocalizedError {
    case bundledDriverNotFound
    case authorizationCanceled
    case installFailed(String)

    var errorDescription: String? {
        switch self {
        case .bundledDriverNotFound:
            return "Embedded Muffle.driver not found inside Muffle.app bundle."
        case .authorizationCanceled:
            return "Driver installation was canceled."
        case let .installFailed(detail):
            return "Driver installation failed: \(detail)"
        }
    }
}

/// Installs or updates `/Library/Audio/Plug-Ins/HAL/Muffle.driver` from the
/// copy embedded in `Muffle.app/Contents/Resources/Muffle.driver` using macOS
/// native admin authorization (no Terminal required).
enum DriverInstaller {
    static let expectedDriverVersion: UInt32 = 400 // v0.4.0

    static func bundledDriverURL() -> URL? {
        if let resURL = Bundle.main.resourceURL?.appendingPathComponent("Muffle.driver"),
           FileManager.default.fileExists(atPath: resURL.path) {
            return resURL
        }
        return nil
    }

    static func installEmbeddedDriver() async throws {
        guard let srcURL = bundledDriverURL() else {
            throw DriverInstallError.bundledDriverNotFound
        }

        let escapedSrc = srcURL.path.replacingOccurrences(of: "'", with: "'\\''")
        let dst = "/Library/Audio/Plug-Ins/HAL/Muffle.driver"
        let shellCmd = """
        rm -rf '\(dst)' && cp -R '\(escapedSrc)' '\(dst)' && chown -R root:wheel '\(dst)' && chmod -R 755 '\(dst)' && (launchctl kickstart -kp system/com.apple.audio.coreaudiod || killall -9 coreaudiod)
        """
        let appleScript = "do shell script \"\(shellCmd.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\" with administrator privileges"

        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            DispatchQueue.global(qos: .userInitiated).async {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                proc.arguments = ["-e", appleScript]

                let errPipe = Pipe()
                proc.standardError = errPipe
                proc.standardOutput = Pipe()

                do {
                    try proc.run()
                    proc.waitUntilExit()
                    if proc.terminationStatus == 0 {
                        continuation.resume()
                    } else {
                        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
                        let errStr = String(data: errData, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Unknown error"
                        if errStr.contains("-128") || errStr.localizedCaseInsensitiveContains("cancel") {
                            continuation.resume(throwing: DriverInstallError.authorizationCanceled)
                        } else {
                            continuation.resume(throwing: DriverInstallError.installFailed(errStr))
                        }
                    }
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }
}
