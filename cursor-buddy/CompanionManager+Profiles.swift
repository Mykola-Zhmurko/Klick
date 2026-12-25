//
//  CompanionManager+Profiles.swift
//  cursor-buddy
//
//  Live application of a settings profile. Unlike KlickProfileCatalog.apply
//  (which only writes UserDefaults), this routes through the existing
//  CompanionManager setters so the running app reacts immediately — each setter
//  persists its own key AND updates @Published / runtime state (wake word,
//  dictation provider, TTS client, etc.).
//
//  Step 2 of design-notes/settings-profiles-spec.md.
//

import Foundation

extension CompanionManager {
    /// Applies a profile to the live app: STT provider, response model, TTS
    /// provider, and activation mode, plus optional TTS voice / agent model.
    /// Unknown enum raw values fall back to the current selection rather than
    /// forcing an invalid state.
    func applyProfile(_ profile: KlickProfile) {
        UserDefaults.standard.set(profile.id, forKey: KlickProfileCatalog.activeProfileDefaultsKey)

        setVoiceTranscriptionProvider(profile.sttProvider)
        setSelectedModel(profile.responseModelID)

        if let ttsProvider = KlickTTSProvider(rawValue: profile.ttsProvider) {
            setTTSProvider(ttsProvider)
        }
        setVoiceActivationMode(KlickVoiceActivationMode.resolved(rawValue: profile.activationMode))

        if let agentModelID = profile.agentModelID {
            UserDefaults.standard.set(agentModelID, forKey: "clickyCodexModel")
        }
        // ttsVoiceID is left to KlickProfileCatalog.apply / future voice
        // wiring; built-in profiles carry nil so there is nothing to set here.
    }

    /// The profile whose id was last applied (default when none recorded yet).
    var activeProfile: KlickProfile {
        KlickProfileCatalog.activeProfile()
    }
}
