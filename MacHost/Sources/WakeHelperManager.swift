import Foundation
import Darwin

/// Installs a tiny launchd agent that can launch Kyi Mal even when the app
/// itself is not running. The listener is bound to loopback and accepts only
/// a one-line token command, so it cannot drive arbitrary actions on the Mac.
@available(macOS 13.0, *)
final class WakeHelperManager {
    static let shared = WakeHelperManager()

    struct Info {
        let installed: Bool
        let port: Int
        let token: String?
    }

    private var bundleSuffix: String {
        Bundle.main.bundleIdentifier == "com.kyimal.app.debug" ? ".debug" : ""
    }

    private var label: String {
        "com.kyimal.wake\(bundleSuffix)"
    }

    private var supportDirectoryName: String {
        bundleSuffix.isEmpty ? "KyiMal" : "KyiMalDebug"
    }

    private var wakePort: Int {
        bundleSuffix.isEmpty ? 54_322 : 54_323
    }

    private var home: URL {
        URL(fileURLWithPath: NSHomeDirectory())
    }

    private var supportDirectory: URL {
        home.appendingPathComponent("Library/Application Support/\(supportDirectoryName)", isDirectory: true)
    }

    private var tokenURL: URL {
        supportDirectory.appendingPathComponent("wake-token", isDirectory: false)
    }

    private var scriptURL: URL {
        supportDirectory.appendingPathComponent("wake-helper.pl", isDirectory: false)
    }

    private var logURL: URL {
        supportDirectory.appendingPathComponent("wake-helper.log", isDirectory: false)
    }

    private var plistURL: URL {
        home.appendingPathComponent("Library/LaunchAgents/\(label).plist", isDirectory: false)
    }

    private var uid: uid_t { getuid() }

    /// Perl single-quoted literal. macOS always ships /usr/bin/perl, and a
    /// real socket listener reads the wake line reliably through adb reverse —
    /// `nc -l | head` returned an empty line on that path.
    private func perlLiteral(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "'", with: "\\'")
        return "'\(escaped)'"
    }

    /// Called by the headless rescue preset. Safe to call repeatedly.
    func install() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: supportDirectory, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: supportDirectory.path)

        let token = try loadOrCreateToken()
        let appPath = Bundle.main.bundleURL.path

        // No adb calls here. The app installs the wake-port reverse rule once
        // at launch (it survives app quit), and a listener that spawns adb on
        // every loop contended with the app's own status probes.
        let script = """
        use strict;
        use warnings;
        use IO::Socket::INET;

        my $token = \(perlLiteral(token));
        my $app = \(perlLiteral(appPath));
        my $port = \(wakePort);
        my $expected = "KYML1 $token";

        while (1) {
          my $server = IO::Socket::INET->new(
            LocalAddr => '127.0.0.1',
            LocalPort => $port,
            Listen => 1,
            ReuseAddr => 1
          );
          if (!$server) { sleep 1; next; }

          my $client = $server->accept();
          if ($client) {
            my $line = <$client>;
            chomp $line if defined $line;
            system('/usr/bin/open', '-a', $app) if defined $line && $line eq $expected;
            close $client;
          }
          close $server;
        }
        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)

        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0">
        <dict>
            <key>Label</key>
            <string>\(label)</string>
            <key>ProgramArguments</key>
            <array>
                <string>/usr/bin/perl</string>
                <string>\(scriptURL.path)</string>
            </array>
            <key>RunAtLoad</key>
            <true/>
            <key>KeepAlive</key>
            <true/>
            <key>StandardErrorPath</key>
            <string>\(logURL.path)</string>
        </dict>
        </plist>
        """
        try plist.write(to: plistURL, atomically: true, encoding: .utf8)

        // The pre-1.2.2 launch agent had a different label but listened on the
        // same loopback port. Unload it once or the new helper cannot bind.
        removeLegacyWakeHelper()

        // Ignore bootout errors: the agent may not be loaded yet.
        _ = launchctl(["bootout", "gui/\(uid)/\(label)"])
        guard launchctl(["bootstrap", "gui/\(uid)", plistURL.path]) else {
            throw NSError(domain: "WakeHelperManager", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "Could not register the wake helper"])
        }
    }

    func info() -> Info {
        Info(installed: isLoaded(), port: wakePort, token: token())
    }

    private func loadOrCreateToken() throws -> String {
        if let existing = token(), existing.count == 64 { return existing }
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255) }
        let token = bytes.map { String(format: "%02x", $0) }.joined()
        try token.write(to: tokenURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: tokenURL.path)
        return token
    }

    private func token() -> String? {
        try? String(contentsOf: tokenURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func removeLegacyWakeHelper() {
        let legacy = "com.sidescreen.kyimal.wake\(bundleSuffix)"
        _ = launchctl(["bootout", "gui/\(uid)/\(legacy)"])
        let legacyPlist = home.appendingPathComponent(
            "Library/LaunchAgents/\(legacy).plist", isDirectory: false
        )
        try? FileManager.default.removeItem(at: legacyPlist)
    }

    private func isLoaded() -> Bool {
        launchctl(["list", label])
    }

    @discardableResult
    private func launchctl(_ arguments: [String]) -> Bool {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        task.arguments = arguments
        task.standardOutput = Pipe()
        task.standardError = Pipe()
        do {
            try task.run()
            task.waitUntilExit()
            return task.terminationStatus == 0
        } catch {
            return false
        }
    }
}
