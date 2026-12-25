import Foundation
import Testing
@testable import OpenClicky

struct KlickProfileTests {
    private func freshDefaults(_ name: String) -> UserDefaults {
        let suite = "OpenClickyProfileTests.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return defaults
    }

    @Test func catalogExposesThreeProfiles() {
        let ids = KlickProfileCatalog.all.map(\.id)
        #expect(ids == ["local", "realtime", "quality"])
        #expect(KlickProfileCatalog.defaultProfileID == "local")
    }

    @Test func taskCompletionVoiceDefaultsOn() {
        let key = AppBundleConfiguration.userAgentCompletionVoiceEnabledDefaultsKey
        let oldValue = UserDefaults.standard.object(forKey: key)
        defer {
            if let oldValue {
                UserDefaults.standard.set(oldValue, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }

        UserDefaults.standard.removeObject(forKey: key)
        #expect(AppBundleConfiguration.agentCompletionVoiceEnabled())
    }

    @Test func profileLookupFallsBackToDefaultForUnknownID() {
        #expect(KlickProfileCatalog.profile(withID: "realtime").id == "realtime")
        #expect(KlickProfileCatalog.profile(withID: nil).id == "local")
        #expect(KlickProfileCatalog.profile(withID: "nope").id == "local")
    }

    @Test func applyingLocalProfileWritesExpectedKeys() {
        let defaults = freshDefaults("local")
        KlickProfileCatalog.apply(.init(
            id: KlickProfileCatalog.local.id,
            displayName: KlickProfileCatalog.local.displayName,
            sttProvider: KlickProfileCatalog.local.sttProvider,
            responseModelID: KlickProfileCatalog.local.responseModelID,
            ttsProvider: KlickProfileCatalog.local.ttsProvider,
            activationMode: KlickProfileCatalog.local.activationMode,
            ttsVoiceID: KlickProfileCatalog.local.ttsVoiceID,
            agentModelID: KlickProfileCatalog.local.agentModelID
        ), defaults: defaults)

        #expect(defaults.string(forKey: KlickProfileCatalog.activeProfileDefaultsKey) == "local")
        #expect(defaults.string(forKey: AppBundleConfiguration.userVoiceTranscriptionProviderDefaultsKey) == "local_mlx_audio")
        #expect(defaults.string(forKey: KlickProfileCatalog.voiceResponseModelDefaultsKey) == "fable-5")
        #expect(defaults.string(forKey: AppBundleConfiguration.userTTSProviderDefaultsKey) == "local_mlx_audio")
        #expect(defaults.string(forKey: AppBundleConfiguration.userVoiceActivationModeDefaultsKey) == "push_to_talk")
    }

    @Test func applyingRealtimeProfileSelectsSpeechToSpeechStack() {
        let defaults = freshDefaults("realtime")
        KlickProfileCatalog.apply(KlickProfileCatalog.realtime, defaults: defaults)

        #expect(defaults.string(forKey: AppBundleConfiguration.userVoiceTranscriptionProviderDefaultsKey) == "openai")
        #expect(defaults.string(forKey: KlickProfileCatalog.voiceResponseModelDefaultsKey) == KlickModelCatalog.defaultSpeechModelID)
        #expect(defaults.string(forKey: AppBundleConfiguration.userTTSProviderDefaultsKey) == "openai_realtime")
    }

    @Test func applyingQualityProfileSelectsCloudStack() {
        let defaults = freshDefaults("quality")
        KlickProfileCatalog.apply(KlickProfileCatalog.quality, defaults: defaults)

        #expect(defaults.string(forKey: AppBundleConfiguration.userVoiceTranscriptionProviderDefaultsKey) == "deepgram")
        #expect(defaults.string(forKey: AppBundleConfiguration.userTTSProviderDefaultsKey) == "elevenlabs")
        #expect(KlickProfileCatalog.activeProfile(defaults: defaults).id == "quality")
    }

    @Test func optionalFieldsDoNotClobberUnrelatedKeysWhenNil() {
        let defaults = freshDefaults("optional")
        defaults.set("existing-codex-model", forKey: "clickyCodexModel")
        defaults.set("existing-eleven-voice", forKey: AppBundleConfiguration.userElevenLabsVoiceIDDefaultsKey)

        // Built-in profiles carry nil agentModelID / ttsVoiceID, so applying
        // them must leave those unrelated keys intact.
        KlickProfileCatalog.apply(KlickProfileCatalog.local, defaults: defaults)

        #expect(defaults.string(forKey: "clickyCodexModel") == "existing-codex-model")
        #expect(defaults.string(forKey: AppBundleConfiguration.userElevenLabsVoiceIDDefaultsKey) == "existing-eleven-voice")
    }
}
