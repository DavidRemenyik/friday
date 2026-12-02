import AppKit
import FridayUI

MCPCommandLine.runIfRequested()
let application = NSApplication.shared
application.setActivationPolicy(.accessory)

if let flag = CommandLine.arguments.firstIndex(of: "--steps-fixture") {
    MainActor.assumeIsolated { StepsFixture.run(secret: CommandLine.arguments[flag + 1]) }
} else if CommandLine.arguments.contains("--friday-onboarding") {
    application.setActivationPolicy(.regular)
    let stepArg = CommandLine.arguments.firstIndex(of: "--friday-step").flatMap { idx in
        idx + 1 < CommandLine.arguments.count ? FridayJumpStep(rawValue: CommandLine.arguments[idx + 1]) : nil
    }
    let variant = FridayOnboardingVariant.fromArguments(CommandLine.arguments)
    MainActor.assumeIsolated {
        FridayOnboardingCoordinator.shared.show(
            initialStep: stepArg,
            variant: variant,
            clean: CommandLine.arguments.contains("--friday-clean")
        )
    }
    application.run()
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
