import AppKit
import AVFoundation
import Combine
import FridayUI

struct OnboardingVoice {
    var replyLogged = false
    var live = false
    var greetingPrompt: String?
}

@MainActor
extension Agent {
    func startOnboardingVoice(prompt: String? = nil) {
        guard Provider.shared.canTalk else { return }
        if session != nil {
            if let prompt, session?.isReady == true {
                session?.sendText(prompt)
            }
            return
        }
        onboarding.greetingPrompt = prompt ?? "[App] Greet the user briefly for Friday's interactive onboarding tour."
        start()
    }

    func speakOnboardingPrompt(_ prompt: String) {
        if let session, session.isReady {
            session.sendText(prompt)
        } else {
            startOnboardingVoice(prompt: prompt)
        }
    }
}
