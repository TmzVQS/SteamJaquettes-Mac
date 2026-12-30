import AppKit
import Darwin

/// Steam est-il ouvert ? Et : le fermer proprement, le relancer.
enum SteamProcess {
    #if DEBUG
    /// Pendant un essai sur une copie, le vrai Steam est ignoré.
    private static var isolated: Bool { ProcessInfo.processInfo.environment["JAQUETTES_STEAM"] != nil }
    private static var pretendRunning: Bool { ProcessInfo.processInfo.environment["JAQUETTES_OUVERT"] != nil }
    #endif

    private static func pids() -> [pid_t] {
        var list = [pid_t](repeating: 0, count: Int(proc_listallpids(nil, 0)) + 64)
        let n = Int(proc_listallpids(&list, Int32(list.count * MemoryLayout<pid_t>.size)))
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return list.prefix(max(0, n)).filter { pid in
            pid > 0 && proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0
                && String(cString: buffer).hasSuffix("/steam_osx")
        }
    }

    /// Presque gratuit, mais peut se tromper au moment où Steam s'ouvre ou se
    /// ferme : `isRunning` fait foi avant d'écrire.
    static var seemsRunning: Bool {
        #if DEBUG
        if isolated { return pretendRunning }
        #endif
        return !NSRunningApplication.runningApplications(withBundleIdentifier: "com.valvesoftware.steam").isEmpty
    }

    static var isRunning: Bool {
        #if DEBUG
        if isolated { return pretendRunning }
        #endif
        return !pids().isEmpty
    }

    /// Demande à Steam de quitter (comme ⌘Q) et attend qu'il soit fermé.
    static func quit() async throws {
        #if DEBUG
        if isolated { return }
        #endif
        guard isRunning else { return }
        for pid in pids() { NSRunningApplication(processIdentifier: pid)?.terminate() }
        let deadline = Date().addingTimeInterval(90)
        while isRunning {
            if Date() > deadline {
                throw Steam.Failure("Steam ne s'est pas fermé. Un jeu est peut-être encore ouvert : quitte Steam toi-même, l'appli fera le reste.")
            }
            try await Task.sleep(for: .milliseconds(500))
        }
        // Steam finit d'écrire ses fichiers juste avant de disparaître.
        try await Task.sleep(for: .seconds(1))
    }

    @MainActor
    static func open() async throws {
        #if DEBUG
        if isolated { return }
        #endif
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.valvesoftware.steam") else {
            throw Steam.Failure("L'application Steam est introuvable.")
        }
        _ = try await NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
