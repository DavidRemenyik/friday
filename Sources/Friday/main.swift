import AppKit

MCPCommandLine.runIfRequested()
if let flag = CommandLine.arguments.firstIndex(of: "--set-google-client") {
    exit(MainActor.assumeIsolated { GoogleCalendar.setClient(Array(CommandLine.arguments[(flag + 1)...])) })
}
let application = NSApplication.shared
application.setActivationPolicy(.accessory)

if let flag = CommandLine.arguments.firstIndex(of: "--steps-fixture") {
    MainActor.assumeIsolated { StepsFixture.run(secret: CommandLine.arguments[flag + 1]) }
} else if let flag = CommandLine.arguments.firstIndex(of: "--selftest") {
    let arguments = Array(CommandLine.arguments[(flag + 1)...])
    Task { @MainActor in
        exit(await Selftest.run(arguments))
    }
    application.run()
} else {
    let delegate = MainActor.assumeIsolated { AppDelegate() }
    application.delegate = delegate
    application.run()
}
